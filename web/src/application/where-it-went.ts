import {
  type Change, comparedWith, type Against, daysFrom, isWithin, largestFirst, lastDays, lengthOf, monthWith, type Period, periodMoved, type PeriodRow, rowsByCategory, type Side, sideOf, type Trend, trendTo, yearToDate, yearWith
} from "../contexts/budgeting/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { bankWords, byRules, plain } from "../contexts/importing/index.ts"
import { type Account, isImported, type RegisterRow } from "../contexts/ledger/index.ts"
import { nameOf, withoutCodes } from "../contexts/regularity/index.ts"
import { type AccountId, type CategoryId, type Cents, type Day, Days, Money, remembered, type RowId } from "../shared-kernel/index.ts"
import { type CountedRow, countedRows, pastSpendingOf } from "./budget/counting.ts"

/* Where it went: what came in and went out over a period, against another. Only what's recorded, counted as the budget counts it. */

// ── Who it went to ──────────────────────────────────────────────────────────────────────────────────────────────────

const noPayee = "No payee"
const hasLetters = (text: string): boolean => /\p{L}/u.test(text)
const named = (name: string, otherwise = ""): string => {
  const [text, other] = [name.trim(), otherwise.trim()]
  return hasLetters(text) ? text : other || text || noPayee
}

/** Who a row counts under: the name it was given, else the one a rule gives its bank words now, else those words without their codes. */
const payeeOf = ({ importing: { payeeRules } }: Household, r: RegisterRow): string => {
  if (!isImported(r.posting)) return named(r.payee)
  const words = bankWords(payeeRules, r)
  // It may be a name it was given, so only a joined code comes off.
  if (words === undefined) return named(withoutCodes(r.payee), r.payee)
  if (plain(words) !== plain(r.payee)) return named(r.payee)
  const { name } = byRules(payeeRules, words, r.account)
  return name === undefined ? named(nameOf(r.payee), r.payee) : named(name)
}
const payees = remembered((h: Household) => new Map(countedRows(h).filter((c) => c.parts.length > 0).map(({ row }) => [row.row, payeeOf(h, row)])))
const keyOf = plain

// ── The figures ─────────────────────────────────────────────────────────────────────────────────────────────────────

export interface Total {
  readonly now: Cents
  readonly before: Cents | undefined
}

export interface WhereItWent {
  readonly period: Period
  readonly against: Period | undefined
  readonly account: AccountId | undefined
  readonly cameIn: Total
  readonly wentOut: Total
  readonly out: ReadonlyArray<PeriodRow>
  readonly in: ReadonlyArray<PeriodRow>
}

const countedIn = (h: Household, period: Period, account?: AccountId): ReadonlyArray<CountedRow> =>
  countedRows(h).filter(({ parts, row }) => parts.length > 0 && isWithin(period, row.day) && (account === undefined || row.account === account))

const totalOf = (rows: ReadonlyArray<PeriodRow>, against: Period | undefined): Total =>
  ({ now: Money.sum(rows.map((r) => r.amount)), before: against && Money.sum(rows.map((r) => r.before ?? Money.zero)) })

export const whereItWent = (h: Household, period: Period, against: Period | undefined, account?: AccountId): WhereItWent => {
  const parts = (p: Period) => countedIn(h, p, account).flatMap((c) => c.parts.map(({ amount, category }) => ({ amount, category })))
  const now = parts(period), before = against && parts(against), side = (s: Side) => rowsByCategory(h.ledger.categories, s, now, before), out = side("out"), into = side("in")
  return { period, against, account, out, in: into, cameIn: totalOf(into, against), wentOut: totalOf(out, against) }
}

/** The same money out by who it went to. The newest spelling names a row. */
export const outByPayee = (h: Household, { account, against, period }: Pick<WhereItWent, "account" | "against" | "period">): ReadonlyArray<PeriodRow> => {
  const names = payees(h), side = sideOf(h.ledger.categories)
  const spent = (p: Period) => countedIn(h, p, account).flatMap(({ parts, row }) => {
    const out = parts.filter((x) => x.amount !== 0 && side(x) === "out"), name = names.get(row.row) ?? noPayee
    return out.length === 0 ? [] : [{ key: keyOf(name), name, day: row.day, amount: Money.negate(Money.sum(out.map((x) => x.amount))) }]
  })
  const now = spent(period), before = against && spent(against)
  return [...Map.groupBy([...now.map((s) => ({ ...s, isNow: true })), ...(before ?? []).map((s) => ({ ...s, isNow: false }))], (s) => s.key)].map(([key, some]): PeriodRow => {
    const total = (isNow: boolean): Cents => Money.sum(some.filter((s) => s.isNow === isNow).map((s) => s.amount))
    return { id: `payee ${key}`, name: some.reduce((so, s) => (s.day > so.day ? s : so)).name, of: { kind: "payee", key }, amount: total(true), before: before && total(false), inside: [] }
  }).toSorted(largestFirst)
}

/** The accounts with anything that counts in these periods, of those given. */
export const accountsIn = (h: Household, periods: ReadonlyArray<Period>, accounts: ReadonlyArray<Account>): ReadonlyArray<Account> => {
  const ids = new Set(periods.flatMap((p) => countedIn(h, p).filter((c) => c.parts.some((x) => x.amount !== 0)).map((c) => c.row.account)))
  return accounts.filter((a) => ids.has(a.id))
}

/** A payment in a row, or one line of it. */
export interface PeriodEntry {
  readonly key: string
  readonly row: RowId
  readonly day: Day
  readonly payee: string
  readonly line: string | undefined
  readonly account: AccountId
  readonly amount: Cents
}

/** What a row adds up in a period, the newest first. */
export const entriesOf = (h: Household, { of }: Pick<PeriodRow, "of">, side: Side, period: Period, account?: AccountId): ReadonlyArray<PeriodEntry> => {
  const names = payees(h), on = sideOf(h.ledger.categories)
  const counts = (r: RegisterRow, category: CategoryId | undefined): boolean =>
    of.kind === "payee" ? keyOf(names.get(r.row) ?? noPayee) === of.key : of.kind === "notFiled" ? category === undefined : category !== undefined && of.covers.has(category)
  return countedIn(h, period, account).flatMap(({ parts, row }) => parts.flatMap((p, i): ReadonlyArray<PeriodEntry> => (
    p.amount !== 0 && on({ amount: p.amount, category: p.category }) === side && counts(row, p.category)
      ? [{ key: `${row.row} ${i}`, row: row.row, day: row.day, payee: row.payee || "No name", line: p.line?.name, account: row.account, amount: p.amount }] : []
  ))).toSorted((a, b) => b.day - a.day || (a.key < b.key ? 1 : -1))
}

/** A category row's months up to the end of a period. Nothing for any other row. */
export const trendOf = (h: Household, { of }: Pick<PeriodRow, "of">, period: Period, today: Day, account?: AccountId): Trend | undefined => {
  if (of.kind !== "category") return undefined
  const { categories } = h.ledger, under = (id: CategoryId): ReadonlyArray<CategoryId> => [id, ...categories.filter((c) => c.kind === "inside" && c.parent === id).flatMap((c) => under(c.id))]
  return trendTo(pastSpendingOf(h, account), of.isGeneral ? [of.category] : under(of.category), period.last, today)
}

// ── Which period ────────────────────────────────────────────────────────────────────────────────────────────────────

export const spans = [
  { id: "month", name: "Month" }, { id: "year", name: "Year" }, { id: "last30", name: "Last 30 days" }, { id: "last90", name: "Last 90 days" }, { id: "yearToDate", name: "Year to date" }, { id: "chosen", name: "Dates you choose" }
] as const
export type Span = (typeof spans)[number]["id"]

/** The period to show: a month or year so many back, or a run of days. */
export const periodOf = (span: Span, { back, from, to }: { readonly back: number; readonly from: Day; readonly to: Day }, today: Day): Period => {
  switch (span) {
    case "month": return periodMoved(monthWith(today), -back)
    case "year": return periodMoved(yearWith(today), -back)
    case "last30": return lastDays(30, today)
    case "last90": return lastDays(90, today)
    case "yearToDate": return yearToDate(today)
    case "chosen": return daysFrom(from, to)
  }
}
export { comparedWith, type Against }

// ── Words ───────────────────────────────────────────────────────────────────────────────────────────────────────────

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })
const yearOf = (day: Day): number => Days.civil(day).year

/** "December 2026", "2026", "Dec 4, 2026" or "Nov 25 – Dec 5, 2026" */
export const periodName = (p: Period): string => p.kind === "month" ? `${Days.monthName(p.first)} ${yearOf(p.first)}`
  : p.kind === "year" ? `${yearOf(p.first)}` : p.first === p.last ? Days.mediumDate(p.first)
  : `${yearOf(p.first) === yearOf(p.last) ? Days.monthDay(p.first) : Days.mediumDate(p.first)} – ${Days.mediumDate(p.last)}`
const goesOn = (p: Period, today: Day): boolean => p.kind !== "days" && isWithin(p, today)
/** A month or a year that isn't over says so. */
export const nameSoFar = (p: Period, today: Day): string => `${periodName(p)}${goesOn(p, today) ? " so far" : ""}`

const during = (p: Period, today: Day): string => p.kind !== "days" ? `in ${nameSoFar(p, today)}` : p.first === p.last ? `on ${periodName(p)}` : `in ${periodName(p)} (${lengthOf(p)} days)`
const shortly = (p: Period): string => (p.kind === "month" ? Days.monthName(p.first) : periodName(p))

/** Over a column: "Dec 2026 so far". A run of days has its dates over its year. */
export const columnWords = (p: Period, today: Day): ReadonlyArray<string> => {
  if (p.kind !== "days") return [`${p.kind === "month" ? Days.monthYear(p.first) : yearOf(p.first)}${goesOn(p, today) ? " so far" : ""}`]
  const [a, b] = [yearOf(p.first), yearOf(p.last)]
  return [p.first === p.last ? Days.monthDay(p.first) : `${Days.monthDay(p.first)} – ${Days.monthDay(p.last)}`, a === b ? `${a}` : `${a}–${b}`]
}

export const againstName = (p: Period, against: Against): string => against === "nothing" ? "Against nothing"
  : p.kind === "month" ? `Against ${against === "before" ? "last month" : "the same month last year"}` : p.kind === "year" ? "Against last year"
  : against === "yearBefore" ? "Against the same dates last year" : lengthOf(p) === 1 ? "Against the day before" : `Against the ${lengthOf(p)} days before`

export const introWords = ({ against, period }: WhereItWent, account: string | undefined, today: Day): string =>
  `${account === undefined ? "What came in and what went out" : `What came into and went out of ${account}`} ${during(period, today)}, by category, from what's recorded.${against ? ` Set against ${nameSoFar(against, today)}.` : ""}`

export interface Figure {
  readonly label: string
  readonly value: string
  readonly note: string | undefined
}

/** Came in, went out, and what that leaves. */
export const totalsOf = ({ against, cameIn, wentOut }: WhereItWent): ReadonlyArray<Figure> => {
  const left = Money.subtract(cameIn.now, wentOut.now), before = cameIn.before === undefined || wentOut.before === undefined ? undefined : Money.subtract(cameIn.before, wentOut.before)
  const then = (c: Cents | undefined, side: Side): string | undefined => (c === undefined || !against ? undefined : `${amountWords(c, side)} in ${shortly(against)}`)
  return [
    { label: "Came in", value: whole(cameIn.now), note: then(cameIn.before, "in") }, { label: "Went out", value: amountWords(wentOut.now, "out"), note: then(wentOut.before, "out") },
    { label: left < 0 ? "More went out than came in" : "Left over", value: whole(Money.cents(Math.abs(left))), note: before === undefined || !against ? undefined : `${whole(Money.cents(Math.abs(before)))} ${before < 0 ? "short" : "left over"} in ${shortly(against)}` }
  ]
}

/** "$12 back" for spending that got more back than went. */
export const amountWords = (c: Cents, side: Side): string => (side === "out" && c < 0 ? `${whole(Money.negate(c))} back` : whole(c))
/** Says what's different, and never whether that's good. */
export const changeWords = (c: Change, side: Side): string =>
  c.kind === "new" ? (side === "in" ? "new" : "none before") : c.kind === "same" ? "about the same" : `${whole(c.by)} ${c.kind}`

const counted = (n: number, one: string): string => `${n} ${one}${n === 1 ? "" : "s"}`
/** "3 transactions in December 2026". One with two lines in the list counts once. */
export const countWords = (entries: ReadonlyArray<PeriodEntry>, p: Period): string => `${counted(new Set(entries.map((e) => e.row)).size, "transaction")} ${p.first === p.last ? "on" : "in"} ${periodName(p)}`

export const trendWords = ({ average, months, yearBefore }: Trend): string => {
  const last = months.at(-1), over = months.filter((m) => !m.isGoingOn).length
  return [
    ...(average === undefined ? [] : [`About ${whole(average)} a month on average, over the last ${counted(over, "full month")}.`]),
    ...(yearBefore ? [`${Days.monthName(yearBefore.month)} ${yearOf(yearBefore.month)}: ${whole(yearBefore.spent)}.`] : []),
    ...(last?.isGoingOn ? [`${Days.monthName(last.month)} isn't over yet, so it's left out of the average.`] : [])
  ].join(" ")
}
