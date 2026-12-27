import { cardEndings, kindName } from "../../../contexts/importing/index.ts"
import type { Household } from "../../../contexts/household/index.ts"
import { jobsOf, schedulingFacts } from "../../../contexts/household/index.ts"
import type { Account } from "../../../contexts/ledger/index.ts"
import { provinceNames } from "../../../contexts/calendar/index.ts"
import { type Job, yearTables } from "../../../contexts/payroll/index.ts"
import { type CatalogueItem, itemHistories, type Receipt, type StoredReceipt, totalOf } from "../../../contexts/purchases/index.ts"
import { totalOfBill } from "../../../contexts/billing/index.ts"
import { itemOccurrences } from "../../../contexts/scheduling/index.ts"
import { type Day, Days, nameKey, type RowId } from "../../../shared-kernel/index.ts"
import { type BillerHere, billersHere, rateWords } from "../../bills/history.ts"
import { depositOf } from "../../pay/job-pays.ts"
import { receiptsHere } from "../../receipts.ts"
import { text } from "../arguments.ts"
import { transactionBy } from "../finding.ts"
import { howOften } from "../how-often.ts"
import { type Asked, dollars, nothing, shows, tool } from "../tool.ts"
import { extraInShort } from "./mortgage.ts"
import { accountName, iso, paidWith, pathOf, withoutNumbers } from "../words.ts"

/* The names a receipt, a bill or a statement goes by. None of it says what the household has. */

const byName = <T extends { readonly name: string }>(all: ReadonlyArray<T>): ReadonlyArray<T> => all.toSorted((a, b) => a.name.localeCompare(b.name, "en", { sensitivity: "base" }))

const receiptInShort = (r: Receipt) => ({ store: r.store, date: iso(r.date), time: r.time, total: dollars(totalOf(r)), ...paidWith(r) })
/** One that has its transaction. What the bank called that is the person's own, so it isn't told. */
const matched = (h: Household) => ({ row, stored }: { readonly row: RowId; readonly stored: StoredReceipt }) => {
  const at = transactionBy(h, row)
  return { ...receiptInShort(stored.receipt), transactionId: row, account: at._tag === "Success" ? accountName(h, at.success.row.account) : undefined }
}

const accountHere = (h: Household) => (a: Account) => {
  const link = h.importing.links.find((l) => l.account === a.id), endings = link ? [...cardEndings(link)].toSorted() : []
  return { name: a.name, kind: kindName[a.kind], cardNumbers: endings.length > 0 ? endings : undefined }
}

const province = (h: Household, today: Day) => {
  const { province: code } = h.daysOff, { taxedBy } = yearTables(Days.civil(today).year, code), isBuilt = taxedBy === code
  return {
    name: provinceNames[code], code, payAndTaxRulesBuilt: isBuilt, retirementPlanRulesBuilt: isBuilt,
    note: isBuilt ? undefined : `${provinceNames[code]}'s own income tax isn't built in yet, so pay and tax are worked out with ${provinceNames[taxedBy]}'s and will be off.`
  }
}

const billerInShort = (h: Household, today: Day) => ({ biller: { received = [], template }, item }: BillerHere) => {
  const last = received.toSorted((a, b) => b.date - a.date)[0], meters = template.meters.map((m) => ({ ...m, name: withoutNumbers(m.name) }))
  const next = item.isActive ? itemOccurrences(item, today, Days.addMonths(today, 24), schedulingFacts(h).calendar)[0] : undefined
  return {
    name: withoutNumbers(item.name), meters: meters.map((m) => ({ name: m.name, unit: m.unit })),
    lines: template.lines.map((l) => ({ name: withoutNumbers(l.name), charged: l.basis, rate: rateWords(l, template), meter: meters.find((m) => m.id === l.meterID)?.name, ends: l.ends === undefined ? undefined : iso(l.ends) })),
    lastBill: last && { date: iso(last.date), total: dollars(totalOfBill(last)) }, frequency: howOften(item.schedule), nextDue: next && iso(next.actual)
  }
}

const lastOf = ({ statements }: Job): string | undefined => (statements.length === 0 ? undefined : iso(statements.map((s) => s.payDate).reduce(Days.latest)))
const pay = (h: Household) => {
  const [main, ...others] = jobsOf(h)
  return main ? {
    employer: main.employer, statements: main.statements.length, lastStatement: lastOf(main),
    otherJobs: others.length === 0 ? undefined : others.map((j) => ({ employer: j.employer, statements: j.statements.length, depositedBy: depositOf(h, j)?.name }))
  } : {}
}

/** The latest matched ones that are told, here and in the list of receipts. */
const matchedHere = 10, matchedListed = 20

const context = ({ household: h, today }: Asked) => {
  const { categories } = h.ledger, receipts = receiptsHere(h, matchedHere)
  return shows({
    today: iso(today), province: province(h, today), categories: categories.filter((c) => !c.archived).map((c) => pathOf(h, c.id)).toSorted(),
    items: byName(h.purchases.catalogue ?? []).map((i) => ({ name: i.name, unit: i.unit, category: i.categoryID && (pathOf(h, i.categoryID) || undefined), writtenAs: i.aliases.length > 0 ? i.aliases : undefined })),
    billers: billersHere(h).map(billerInShort(h, today)), accounts: h.ledger.accounts.map(accountHere(h)),
    receiptsWaitingForStatements: (receipts?.waiting ?? []).map(({ stored, why }) => ({ ...receiptInShort(stored.receipt), waitingBecause: why })),
    receiptsMatchedLately: (receipts?.matched ?? []).map(matched(h)), pay: pay(h),
    mortgage: h.mortgage && { extraPayments: h.mortgage.extras.map(extraInShort(h, today)) }
  })
}

const receipts = ({ household: h }: Asked) => {
  const { matched: done = [], waiting = [] } = receiptsHere(h, matchedListed) ?? {}
  return shows({
    waiting: waiting.map(({ stored: { receipt }, why }) => ({ ...receiptInShort(receipt), lines: receipt.lines.length, status: "waiting", waitingBecause: why })),
    matched: done.map((m) => ({ ...matched(h)(m), lines: m.stored.receipt.lines.length, status: "matched" }))
  })
}

const items = ({ query }: { readonly query: string | undefined }, { household: h }: Asked) => {
  const all = h.purchases.catalogue ?? [], key = nameKey(query ?? ""), uses = new Map(itemHistories(h.ledger, all).map((i) => [i.item.id, i.all.length]))
  const fits = ({ aliases, name }: CatalogueItem): boolean => key === "" || [name, ...aliases].some((n) => nameKey(n).includes(key))
  return shows({
    items: byName(all.filter(fits)).map((i) => ({ name: i.name, writtenAs: i.aliases, uses: uses.get(i.id) ?? 0, category: i.categoryID && (pathOf(h, i.categoryID) || undefined), unit: i.unit }))
  })
}

export const looking = {
  get_finance_context: tool("What the Financy app knows that a receipt, bill or pay statement should use: today's date, the province the household is in (and whether pay and tax are worked out with its own rules yet), categories, catalogue items (names, units, how they're written on receipts), billers with their bill templates (meters and lines), how often each is paid (frequency) and when next (nextDue), and last bill, accounts by name and kind with the last four digits of their cards (a receipt's card is matched by these), receipts waiting for their statement (with payment last4 and why, when it's their card), the latest receipts matched, each with its transaction's id, account and payment last4, and the mortgage's extra payments by name (one-time or how often, when, whether on), which update_mortgage changes by name. No balances or amounts of transactions. Call this before the other tools.", nothing, (_, asked) => context(asked)),
  list_receipts: tool("Receipts in the app: those waiting for their statement (with why, when it's their card), and the latest ones matched to a transaction. Each gives the payment method and last four digits; a matched one gives its transaction's id and account, for get_transaction or update_transaction.", nothing, (_, asked) => receipts(asked)),
  list_items: tool("The item catalogue: each item's name, category, unit, how it's written on receipts (writtenAs), and how many transaction lines use it (uses). No amounts. `query` narrows it to items whose name or writtenAs contains the text.", {
  query: text()
}, items)
}
