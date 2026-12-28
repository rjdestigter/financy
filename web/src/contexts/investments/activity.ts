import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { AccountHistory, HeldAccount } from "./link.ts"
import { reportYear } from "./returns.ts"

/*
 * What an account paid and was charged. A row is known by the words the sync files it under: with others, it doesn't
 * count.
 */

export type PaidOrCharged =
  | { readonly kind: "dividend"; readonly fund?: string }
  | { readonly kind: "interest" | "stockLending" | "managementFee" | "otherFee" | "nonResidentTax" }
  | { readonly kind: "reimbursement"; readonly of?: string }

const alone = { interest: "Interest", stockLending: "Stock lending earnings", managementFee: "Management fee", otherFee: "Fee", nonResidentTax: "Non-resident tax" } as const
/** What a reimbursement is of, when moving an account here is paid back. */
export const transferFee = "account transfer fee"
/** The words it's filed under. */
export const wordsOf = (a: PaidOrCharged): string =>
  a.kind === "dividend" ? `Dividend${a.fund === undefined ? "" : `: ${a.fund}`}` : a.kind === "reimbursement" ? `Reimbursement${a.of === undefined ? "" : `: ${a.of}`}` : alone[a.kind]

const after = (words: string, start: string): string | undefined => (words.startsWith(start) ? words.slice(start.length) : undefined)
export const readWords = (words: string): PaidOrCharged | undefined => {
  if (words.startsWith("Dividend")) { const fund = after(words, "Dividend: "); return { kind: "dividend", ...(fund === undefined ? {} : { fund }) } }
  if (words.startsWith("Reimbursement")) { const of = after(words, "Reimbursement: "); return { kind: "reimbursement", ...(of === undefined ? {} : { of }) } }
  if (words.startsWith(alone.managementFee)) return { kind: "managementFee" }
  const kind = (["interest", "stockLending", "otherFee", "nonResidentTax"] as const).find((k) => alone[k] === words)
  return kind && { kind }
}

/** A row the sync brought in. */
export interface ActivityRow { readonly day: Day; readonly amount: Cents; readonly words: string }

/** The funds that paid a dividend over the last year: all that's known of what a managed portfolio holds. */
export const fundsPaying = (rows: ReadonlyArray<ActivityRow>, today: Day): ReadonlyArray<string> => [...new Set(rows.flatMap(({ day, words }) => {
  const was = day > Days.addDays(today, -reportYear) ? readWords(words) : undefined
  return was?.kind === "dividend" && was.fund !== undefined ? [was.fund] : []
}))].toSorted()

export interface YearsIncome {
  /** January first. */
  readonly dividends: ReadonlyArray<Cents>
  readonly interest: ReadonlyArray<Cents>
  readonly allDividends: Cents
  readonly allInterest: Cents
  /** Below zero, as they came off the account. */
  readonly fees: Cents
  readonly rebates: Cents
  /** What was charged and not paid back. */
  readonly netFees: Cents
  readonly foreignTax: Cents
}

export const yearsIncome = (rows: ReadonlyArray<ActivityRow>, year: number): YearsIncome => {
  const its = rows.flatMap(({ amount, day, words }) => { const on = Days.civil(day), was = readWords(words); return on.year === year && was ? [{ amount, month: on.month, ...was }] : [] })
  const sum = (kinds: ReadonlyArray<PaidOrCharged["kind"]>, month?: number) => Money.sum(its.filter((r) => kinds.includes(r.kind) && (month === undefined || r.month === month)).map((r) => r.amount))
  const byMonth = (kinds: ReadonlyArray<PaidOrCharged["kind"]>) => Array.from({ length: 12 }, (_, i) => sum(kinds, i + 1))
  const fees = sum(["managementFee", "otherFee"]), rebates = Money.sum(its.filter((r) => r.kind === "reimbursement" && r.amount > 0).map((r) => r.amount))
  return {
    dividends: byMonth(["dividend"]), interest: byMonth(["interest", "stockLending"]), allDividends: sum(["dividend"]), allInterest: sum(["interest", "stockLending"]),
    fees, rebates, netFees: Money.negate(Money.add(fees, rebates)), foreignTax: sum(["nonResidentTax"])
  }
}

/** With fewer days of an account's activity than this, a fee that comes once a month or a quarter may not have shown up yet. */
const daysToTell = 100
/**
 * Management fees less what was paid back of them over the last year, against what the account was worth on average: a yearly
 * rate, also for one that hasn't been open that long, or whose activity is only known from a later day. Other fees don't
 * count. Zero when it was charged none. Missing when there's too little activity to tell.
 */
export const yearlyFeeRate = (account: HeldAccount, history: AccountHistory | undefined, rows: ReadonlyArray<ActivityRow>, today: Day, activityFrom?: Day): number | undefined => {
  const yearAgo = Days.addDays(today, -reportYear), points = history?.points ?? []
  const opened = [...points.map((p) => p.date), ...rows.map((r) => r.day)].reduce<Day | undefined>((so, d) => (so === undefined ? d : Days.earliest(so, d)), undefined) ?? yearAgo
  // It was open before its activity is known: the fees from then aren't here, so neither do those weeks count.
  const isCutShort = activityFrom !== undefined && activityFrom > Days.latest(opened, yearAgo), start = isCutShort ? activityFrom : opened
  const isTooSoon = Days.daysBetween(start, today) < daysToTell
  if (rows.length === 0 || (isCutShort && isTooSoon)) return undefined
  const after = isCutShort ? Days.addDays(start, -1) : yearAgo, lately = points.filter((p) => p.date > after)
  const counts = ({ amount, words }: ActivityRow): boolean => { const was = readWords(words); return was?.kind === "managementFee" || (was?.kind === "reimbursement" && was.of !== transferFee && amount > 0) }
  const net = Money.sum(rows.filter((r) => r.day > after && r.day <= today && counts(r)).map((r) => r.amount))
  const average = lately.length === 0 ? account.value ?? 0 : Money.sum(lately.map((p) => p.value)) / lately.length
  if (net >= 0) return isTooSoon ? undefined : 0
  return average <= 0 ? undefined : (-net / average) * (reportYear / Math.max(1, Math.min(reportYear, Days.daysBetween(start, today))))
}
