import { businessCalendar } from "../../src/contexts/calendar/index.ts"
import { forecast, type ForecastInput } from "../../src/contexts/forecast/index.ts"
import type { Account, AccountKind, AccountPosting, Entry, Ledger } from "../../src/contexts/ledger/index.ts"
import type { Mortgage } from "../../src/contexts/mortgage/index.ts"
import type { Flow, MonthDay, Recurrence, Schedule, ScheduledItem } from "../../src/contexts/scheduling/index.ts"
import {
  type AccountId, type Cents, type Day, Days, type EntryId, Money, type PartId, type RowId, type ScheduledItemId
} from "../../src/shared-kernel/index.ts"

/* Small made-up households, said in as few words as the check needs. */

let next = 0
const id = <T extends string>() => `00000000-0000-4000-9000-${String(++next).padStart(12, "0")}` as T

export const d = (iso: string): Day => Days.fromIso(iso)!
/** Dollars. */
export const $ = (n: number): Cents => Money.cents(Math.round(n * 100))
export const alberta = businessCalendar({ province: "AB", holidayOverrides: {}, extraDaysOff: [] })

export const account = (
  name: string, dollars: number, asOf: string, more: Partial<Account> & { kind?: AccountKind } = {}
): Account => ({
  id: id<AccountId>(), name, kind: "chequing", includeInCash: true, known: { amount: $(dollars), day: d(asOf) }, ...more
})

export const on = (iso: string): Schedule => schedule({ kind: "once", on: d(iso) })
export const days = (...isos: ReadonlyArray<string>): Schedule => schedule({ kind: "dates", on: isos.map(d) })
export const monthly = (day: number | "last", more: Partial<Schedule> = {}): Schedule =>
  schedule({ kind: "monthly", on: monthDay(day) }, more)
export const twiceMonthly = (first: number | "last", second: number | "last"): Schedule =>
  schedule({ kind: "twiceMonthly", first: monthDay(first), second: monthDay(second) })
const monthDay = (day: number | "last"): MonthDay => (day === "last" ? { kind: "last" } : { kind: "day", day })
const schedule = (recurrence: Recurrence, more: Partial<Schedule> = {}): Schedule => ({
  recurrence, shift: "keep", calendar: "bank", start: d("2025-01-01"), end: { kind: "never" }, ...more
})

const item = (name: string, dollars: number, when: Schedule, flow: Flow, more: Partial<ScheduledItem>): ScheduledItem => ({
  id: id<ScheduledItemId>(), name, detail: "", note: "", flow, amount: { kind: "fixed", amount: $(dollars) }, schedule: when,
  matchText: [], isEstimate: false, isActive: true, ...more
})
type More = Partial<ScheduledItem>
export const bill = (name: string, dollars: number, when: Schedule, from: Account, more: More = {}): ScheduledItem =>
  item(name, dollars, when, { kind: "expense", account: from.id }, more)
export const income = (name: string, dollars: number, when: Schedule, into: Account, more: More = {}): ScheduledItem =>
  item(name, dollars, when, { kind: "income", account: into.id }, more)
export const transfer = (name: string, dollars: number, when: Schedule, from: Account, to: Account, more: More = {}): ScheduledItem =>
  item(name, dollars, when, { kind: "transfer", from: from.id, to: to.id }, more)

/** A row on an account. `more` is for its posting. */
export const row = (
  a: Account, dollars: number, day: string, settles?: { item: ScheduledItemId; nominal?: Day }, to?: Account,
  more: Partial<AccountPosting> = {}
): Entry => ({
  kind: "recorded", id: id<EntryId>(), day: d(day), payee: "Corner Store", memo: "", isMove: to !== undefined,
  postings: [
    { to: "account", account: a.id, amount: $(dollars), row: id<RowId>(), ...(settles ? { settles } : {}), ...more },
    to
      ? { to: "account", account: to.id, amount: $(-dollars), row: id<RowId>() }
      : { to: "unfiled", amount: $(-dollars) }
  ]
})
/** The nominal date an entry settles. */
export const settling = (i: { readonly id: ScheduledItemId }, nominal: string) => ({ item: i.id, nominal: d(nominal) })

/** The accounts as known on their day, with the entries: those up to it are already in what's known. */
export const ledger = (accounts: ReadonlyArray<Account>, entries: ReadonlyArray<Entry> = []): Ledger => {
  const total = (a: Account): number =>
    entries.flatMap((e) => (e.kind === "recorded" && e.day <= a.known.day ? e.postings : [])).reduce((n, p) => (p.to === "account" && p.account === a.id ? n + p.amount : n), 0)
  return {
    accounts,
    categories: [],
    entries: [
      ...accounts.map((a): Entry => ({
        kind: "opening", id: id<EntryId>(), day: d("2020-01-01"), account: a.id, amount: Money.cents(a.known.amount - total(a)), workedBackFrom: { day: a.known.day, ...(a.known.setAt === undefined ? {} : { setAt: a.known.setAt }) }
      })),
      ...entries
    ]
  }
}

export interface Made extends Partial<Omit<ForecastInput, "ledger" | "today" | "through">> {
  readonly today: string
  readonly months?: number
  readonly through?: string
  readonly accounts: ReadonlyArray<Account>
  readonly entries?: ReadonlyArray<Entry>
}
export const forecastOf = ({ accounts, entries, months = 3, through, today, ...more }: Made) =>
  forecast({
    today: d(today), through: through ? d(through) : Days.addMonths(d(today), months), ledger: ledger(accounts, entries),
    items: [], calendar: alberta, inflation: 0, scenario: "expected", ...more
  })

export const mortgageOf = (home: Account, payer: Account, more: Partial<Mortgage> = {}): Mortgage => ({
  accountID: home.id, payFromAccountID: payer.id, paymentRuleID: id<ScheduledItemId>(), balance: Money.negate(home.known.amount),
  balanceDate: home.known.day, annualRate: 0.05, compounding: "semiAnnual", daysPerYear: 365,
  payments: [{ id: id<PartId>(), from: d("2025-01-01"), amount: $(1500), taxPortion: $(200), note: "" }],
  paymentSchedule: monthly(1), originalAmount: $(250_000), termName: "5-year closed", extras: [], paymentMatchText: [], ...more
})
export const extra = (name: string, dollars: number, when: Schedule): Mortgage["extras"][number] => ({
  id: id<ScheduledItemId>(), name, amount: { kind: "fixed", amount: $(dollars) }, schedule: when, enabled: true, matchText: []
})
export const paymentTerms = (from: string, dollars: number, tax: number): Mortgage["payments"][number] => ({
  id: id<PartId>(), from: d(from), amount: $(dollars), taxPortion: $(tax), note: ""
})
