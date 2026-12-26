import { Result } from "effect"
import { type BillFile, billFrom, BillRefusal, type FiledBill, totalOfBill } from "../contexts/billing/index.ts"
import { change, type Household, type HouseholdCommand, schedulingFacts } from "../contexts/household/index.ts"
import { type BillSplit, findAccount, isImported, register, type RegisterRow } from "../contexts/ledger/index.ts"
import { dueOn, recognisedFrom, recognisedThrough, type ScheduledItem } from "../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, type EntryId, Money } from "../shared-kernel/index.ts"
import type { Dealt, Fresh } from "./dealing.ts"
import { asLines, chargedOn, paymentOfBill } from "./expected-bills.ts"
import { whatItSettles } from "./statement-entries.ts"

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

/** Whether a payment has these lines already, whatever their ids. */
const hasLines = (r: RegisterRow, lines: NonNullable<BillSplit["lines"]>): boolean => {
  const facts = (amount: Cents, category: unknown, line: (typeof lines)[number]["line"]) => [amount, category ?? null, line.name, line.quantity ?? null, line.unit ?? null, line.billLine ?? null]
  return JSON.stringify(r.parts.map((p) => p.line && facts(Money.negate(p.amount), p.line.followsPayment ? undefined : p.category, p.line)))
    === JSON.stringify(lines.map((l) => facts(l.amount, l.category, l.line)))
}

/** What becomes of a payment that's here already, or undefined when there's none or nothing changes. */
const paidAlready = (h: Household, item: ScheduledItem, nominal: Day, fresh: Fresh): Paid | undefined => {
  const bill = chargedOn(h, item.id, nominal)
  if (!bill) return undefined
  const settled = register(h.ledger).find((r) => !r.isMove && r.posting.settles?.item === item.id && r.posting.settles.nominal === nominal)
  const r = settled ?? unmatched(h, item, nominal)
  if (!r) return undefined
  const paid = Money.negate(r.amount), lines = asLines(bill.charges, fresh.id), money = Money.formatMoney
  const which = `the ${Days.mediumDate(r.day)} payment from ${findAccount(h.ledger, r.account)?.name ?? "the account"}`
  const into = `split ${settled ? which : "it"} into the bill's ${count(lines.length, "line")}`
  if (!settled) {
    const split: BillSplit = { row: r.row, settles: { item: item.id, nominal }, category: item.category }
    return paid === bill.amount ? { split: { ...split, lines }, says: `Also matched ${which} to this bill and ${into}.` }
      : { split, says: `Also matched ${which} to this bill. It was ${money(paid)}, not the bill's ${money(bill.amount)}, so it's left as it is.` }
  }
  if (paid === bill.amount) return hasLines(r, lines) ? undefined : { split: { row: r.row, lines }, says: `Also ${into}.` }
  // Only what the app wrote down from an estimate was never what was paid.
  return !isImported(r.posting) && item.recordedByApp?.includes(nominal) && bill.amount > 0
    ? { split: { row: r.row, amount: bill.amount, lines }, says: `Also corrected ${which}, which was recorded from the estimate: ${money(paid)} → ${money(bill.amount)}, split into the bill's lines.` }
    : { split: undefined, says: `T${which.slice(1)} was ${money(paid)}, not the bill's ${money(bill.amount)}, so it's left as it is.` }
}

const words = (file: string, { bill, isReplaced, of, unlinked }: FiledBill, renewed: Day | undefined, paid: Paid | undefined): string => [
  `${file}: ${of.name} bill of ${Money.formatMoney(totalOfBill(bill))} dated ${Days.mediumDate(bill.date)}${isReplaced ? ", replacing the copy with that date" : ""}.`,
  ...(renewed === undefined ? [] : [`It's due on ${Days.mediumDate(renewed)} now, when its term starts, and the ones after it keep to that.`]),
  ...(paid ? [paid.says] : []), ...(unlinked.length === 0 ? [] : [`Not on the template: ${unlinked.join(", ")}.`])
].join(" ")

/** Files a bill with the scheduled item it's from. One with the same day on it takes its earlier copy's place. */
export const fileBill = (h: Household, file: BillFile, fileName: string, today: Day, fresh: Fresh): Result.Result<Dealt, BillRefusal> => Result.gen(function*() {
  const billers = new Map(h.billing.map((b) => [b.item, b]))
  const filed = yield* billFrom(file, h.scheduling.items.map(({ id, name }) => ({ item: id, name, biller: billers.get(id) })), fresh.id)
  const { bill, of: { item: id } } = filed, itemIn = (h: Household) => h.scheduling.items.find((i) => i.id === id)!
  const refused = Result.mapError(({ message }: { readonly message: string }) => new BillRefusal({ message }))
  const keep: HouseholdCommand = { domain: "billing", command: { kind: "keepBill", item: id, bill, today } }, now = yield* refused(change(h, keep))
  const item = itemIn(now), nominal = paymentOfBill(now, id, bill.id), paid = nominal === undefined ? undefined : paidAlready(now, item, nominal, fresh)
  const pay: HouseholdCommand | undefined = paid?.split && { domain: "ledger", command: { kind: "billRow", ...paid.split, adjustments: [fresh.id() as EntryId, fresh.id() as EntryId] } }
  if (pay) yield* refused(change(now, pay))
  return {
    command: pay ? { domain: "together", commands: [keep, pay] } : keep,
    says: words(fileName, filed, item.schedule === itemIn(h).schedule ? undefined : bill.from, paid)
  }
})
