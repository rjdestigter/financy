import { Result } from "effect"
import { type Bill, type BillFile, billFrom, BillRefusal, type FiledBill, totalOfBill } from "../../contexts/billing/index.ts"
import { change, type Household, type HouseholdCommand, type HouseholdRefusal, schedulingFacts } from "../../contexts/household/index.ts"
import { taxKept } from "../../contexts/forecast/index.ts"
import { afterBill, type BillSplit, findAccount, isImported, paysInFull, register, type RegisterRow } from "../../contexts/ledger/index.ts"
import { dueOn, recognisedFrom, recognisedThrough, type ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type Day, Days, type EntryId, type LineId, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { Dealt, Fresh } from "../dealing.ts"
import { asLines, chargedOn, paymentOfBill } from "./expected-bills.ts"
import { whatItSettles } from "../statement-entries.ts"

/*
 * Filing a bill: the forecast goes by it, the estimates after it are worked out again, and a payment of it that's here already is said to be
 * what the bill charged. Money that moved stays as it was.
 */

const count = (n: number, one: string): string => `${n} ${n === 1 ? one : `${one}s`}`

/** How far from its day a payment is looked for: further than an import ever looks, so none that it would match is left out. */
const lookedWithin = recognisedFrom + recognisedThrough + 1

/** A payment from a statement that nothing said what it was, near the day this one is due, that is it now that the bill says what it comes to. */
const unmatched = (h: Household, item: ScheduledItem, nominal: Day): RegisterRow | undefined => {
  if (item.flow.kind !== "expense") return undefined
  const { account } = item.flow, days = dueOn(item, nominal, schedulingFacts(h).calendar), away = (r: RegisterRow) => Math.min(...days.map((d) => Math.abs(d - r.day)))
  return register(h.ledger)
    .filter((r) => r.account === account && !r.isMove && isImported(r.posting) && !r.posting.settles && !r.parts.some((p) => p.line) && away(r) <= lookedWithin)
    .toSorted((a, b) => away(a) - away(b))
    .find((r) => {
      const settles = whatItSettles(h, r)
      return settles?.item === item.id && settles.nominal === nominal
    })
}

interface Paid {
  readonly split: BillSplit | undefined
  readonly says: string
}

/** What becomes of a payment that's here already, or undefined when there's none or nothing changes. */
const paidAlready = (h: Household, item: ScheduledItem, nominal: Day, fresh: Fresh): Paid | undefined => {
  const bill = chargedOn(h, item.id, nominal)
  if (!bill) return undefined
  const known = register(h.ledger).find((r) => !r.isMove && r.posting.settles?.item === item.id && r.posting.settles.nominal === nominal)
  const isEstimate = known !== undefined && !isImported(known.posting) && known.posting.isEstimated === true
  // What the bank has is looked for as if the estimate had never been written down.
  const found = known === undefined ? unmatched(h, item, nominal)
    : isEstimate ? unmatched({ ...h, ledger: { ...h.ledger, entries: h.ledger.entries.filter((e) => e.id !== known.entry) } }, item, nominal) : undefined
  const lines = asLines(bill.charges, fresh.id), money = Money.formatMoney
  // Paid from an account like an RRSP, more left it than the bill: the bank keeps tax from it.
  const keeps = known && taxKept(h.ledger, { account: known.account }, bill.amount)
  const tax = keeps === undefined ? undefined : { amount: keeps, line: fresh.id() as LineId, category: h.ledger.categories.find((c) => c.role === "incomeTax")?.id }
  const after = afterBill({ amount: bill.amount, lines, tax }, { known, isEstimate, found }, { settles: { item: item.id, nominal }, category: item.category })
  if (!after || after.kind === "same") return undefined
  const { row } = after, paid = money(Money.negate(row.amount)), which = `the ${Days.mediumDate(row.day)} payment from ${findAccount(h.ledger, row.account)?.name ?? "the account"}`
  const into = `into the bill's ${count(lines.length, "line")}`, other = `${paid}, not the bill's ${money(bill.amount)}, so it's left as it is.`
  const says = ((): string => {
    switch (after.kind) {
      case "kept": return known ? `What you wrote for ${which} is left as it is.` : `Also matched ${which} to this bill. What you wrote for it is left as it is.`
      case "other": return `T${which.slice(1)} was ${other}`
      case "split": return known ? `Also split ${which} ${into}.` : `Also matched ${which} to this bill and split it ${into}.`
      case "matched": return `Also matched ${which} to this bill. It was ${other}`
      case "corrected": return `Also corrected ${which}, which was recorded from the estimate: ${paid} → ${money(Money.add(after.split.amount ?? bill.amount, after.split.tax?.amount ?? Money.zero))}${after.split.tax?.amount ? " with the tax kept from it" : ""}, split into the bill's lines.`
      case "replaced": return `Also matched ${which} to this bill${after.split.lines ? ` and split it ${into}` : paysInFull(row.amount, bill.amount) ? ". What you wrote for it is left as it is" : `. It was ${other.replace(/\.$/, "")}`}. It takes the place of the ${money(Money.negate(after.estimate.amount))} recorded from the estimate.`
    }
  })()
  return { split: after.kind === "other" ? undefined : after.split, says }
}

const words = (file: string, { bill, isReplaced, of, unlinked }: FiledBill, renewed: Day | undefined, paid: string | undefined): string => [
  `${file}: ${of.name} bill of ${Money.formatMoney(totalOfBill(bill))} dated ${Days.mediumDate(bill.date)}${isReplaced ? ", replacing the copy with that date" : ""}.`,
  ...(renewed === undefined ? [] : [`It's due on ${Days.mediumDate(renewed)} now, when its term starts, and the ones after it keep to that.`]),
  ...(paid === undefined ? [] : [paid]), ...(unlinked.length === 0 ? [] : [`Not on the template: ${unlinked.join(", ")}.`])
].join(" ")

/** Keeps a bill, and says what became of its payment when that's here already. As of `movesPayments` the payments keep to a term it starts. */
export const keepingBill = (h: Household, id: ScheduledItemId, bill: Bill, movesPayments: Day | undefined, fresh: Fresh): Result.Result<{
  readonly command: HouseholdCommand; readonly isMoved: boolean; readonly paid: string | undefined
}, HouseholdRefusal> => Result.gen(function*() {
  const itemIn = (h: Household) => h.scheduling.items.find((i) => i.id === id)!
  const keep: HouseholdCommand = { domain: "billing", command: { kind: "keepBill", item: id, bill, ...(movesPayments === undefined ? {} : { movesPayments }) } }, now = yield* change(h, keep)
  const item = itemIn(now), nominal = paymentOfBill(now, id, bill.id), paid = nominal === undefined ? undefined : paidAlready(now, item, nominal, fresh)
  const pay: HouseholdCommand | undefined = paid?.split && { domain: "ledger", command: { kind: "billRow", ...paid.split, adjustments: [1, 2, 3].map(() => fresh.id() as EntryId) } }
  if (pay) yield* change(now, pay)
  return { command: pay ? { domain: "together", commands: [keep, pay] } : keep, isMoved: item.schedule !== itemIn(h).schedule, paid: paid?.says }
})

/** Files a bill with the scheduled item it's from. One with the same day on it takes its earlier copy's place. */
export const fileBill = (h: Household, file: BillFile, fileName: string, today: Day, fresh: Fresh): Result.Result<Dealt, BillRefusal> => Result.gen(function*() {
  const billers = new Map(h.billing.map((b) => [b.item, b]))
  const filed = yield* billFrom(file, h.scheduling.items.map(({ id, name }) => ({ item: id, name, biller: billers.get(id) })), fresh.id)
  const { command, isMoved, paid } = yield* Result.mapError(keepingBill(h, filed.of.item, filed.bill, today, fresh), ({ message }) => new BillRefusal({ message }))
  return { command, says: words(fileName, filed, isMoved ? filed.bill.from : undefined, paid) }
})
