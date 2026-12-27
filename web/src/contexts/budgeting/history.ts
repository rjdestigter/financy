import { type CategoryId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { Category } from "../ledger/index.ts"
import type { BudgetMonth, BudgetNode } from "./month-budget.ts"
import { monthOf, nextMonth } from "./month.ts"

/** What was spent in the months that are behind. */
export interface PastSpending {
  /** The day of the first thing recorded at all. */
  readonly firstDay: Day | undefined
  readonly spentIn: (month: Day) => ReadonlyMap<CategoryId, Cents>
}

export interface MonthSpent {
  readonly month: Day
  readonly spent: Cents
}

/** The first month that can't be planned from: today's isn't over, so a later one plans from the months before it. */
const historyEnd = (month: Day, today: Day): Day => Days.earliest(monthOf(month), monthOf(today))

/** Records that begin part way through a month don't make it a full one, once the next is over as well. */
export const firstFullMonth = (firstDay: Day, end: Day): Day => {
  const first = monthOf(firstDay), next = nextMonth(firstDay)
  return firstDay !== first && next < end ? next : first
}

/** What was spent under some categories in up to a year of full months before one, oldest first. */
export const historyBefore = ({ firstDay, spentIn }: PastSpending, categories: ReadonlyArray<CategoryId>, month: Day, today: Day, months = 12): ReadonlyArray<MonthSpent> => {
  const end = historyEnd(month, today)
  if (firstDay === undefined) return []
  const start = Days.latest(nextMonth(end, -months), firstFullMonth(firstDay, end))
  return Array.from({ length: months }, (_, i) => nextMonth(end, i - months)).filter((m) => m >= start).map((m) => {
    const spent = spentIn(m)
    return { month: m, spent: Money.sum(categories.map((c) => spent.get(c) ?? Money.zero)) }
  })
}

/** A category's months up to one: those that are over, and today's as it goes. */
export interface Trend {
  /** Oldest first, up to twelve. One with nothing is there too. */
  readonly months: ReadonlyArray<MonthSpent & { /** Today's, which isn't in the average. */ readonly isGoingOn: boolean }>
  readonly average: Cents | undefined
  /** The same month as the last one, a year before. */
  readonly yearBefore: MonthSpent | undefined
}

const trendMonths = 12
export const trendTo = (past: PastSpending, categories: ReadonlyArray<CategoryId>, month: Day, today: Day): Trend => {
  const now = monthOf(today), last = Days.earliest(monthOf(month), now), isGoingOn = last === now && past.firstDay !== undefined && past.firstDay <= today
  // One more than is shown, for the same month a year before.
  const over = historyBefore(past, categories, nextMonth(last), today, trendMonths + 1), spent = past.spentIn(last)
  const months = [
    ...over.map((m) => ({ ...m, isGoingOn: false })), ...(isGoingOn ? [{ month: last, spent: Money.sum(categories.map((c) => spent.get(c) ?? Money.zero)), isGoingOn }] : [])
  ].slice(-trendMonths), done = months.filter((m) => !m.isGoingOn)
  return {
    months, average: done.length === 0 ? undefined : Money.cents(Math.trunc(Money.sum(done.map((m) => m.spent)) / done.length)),
    yearBefore: over.find((m) => m.month === nextMonth(last, -trendMonths))
  }
}

const inOrder = (months: ReadonlyArray<MonthSpent>): ReadonlyArray<Cents> => months.map((m) => m.spent).toSorted((a, b) => a - b)

export const lastThreeAverage = (months: ReadonlyArray<MonthSpent>): Cents | undefined => {
  const last = months.slice(-3)
  return last.length === 0 ? undefined : Money.cents(Math.trunc(Money.sum(last.map((m) => m.spent)) / last.length))
}

/** The middle month, or the two in the middle averaged. */
export const typicalMonth = (months: ReadonlyArray<MonthSpent>): Cents | undefined => {
  const all = inOrder(months), half = Math.floor(all.length / 2)
  return all.length === 0 ? undefined : all.length % 2 === 1 ? all[half] : Money.cents(Math.trunc((all[half - 1]! + all[half]!) / 2))
}

const ten = 1000
/** To a whole ten dollars, how someone would plan it. Never below nothing. */
export const upToTen = (amount: Cents): Cents => Money.cents(Math.max(Math.ceil(amount / ten) * ten, 0))

/** A plan offered from what was spent: for a category, and the day-to-day ones inside it that share it. */
export interface Suggestion {
  readonly category: Category
  readonly amount: Cents
  readonly covers: ReadonlyArray<CategoryId>
}

/** Day to day, and planned by a person: what bills plan stays theirs, wherever it's shown. */
const isTheirsToPlan = ({ section, setBy }: BudgetNode): boolean => section === "dayToDay" && setBy === undefined
/** Down to those only: what's under a bill or a pot isn't planned here. */
const reachedFrom = (n: BudgetNode): ReadonlyArray<CategoryId> => [n.category.id, ...n.inside.filter(isTheirsToPlan).flatMap(reachedFrom)]
const highest = (n: BudgetNode): ReadonlyArray<BudgetNode> =>
  n.category.archived ? [] : isTheirsToPlan(n) ? [n, ...n.inside.filter((c) => !isTheirsToPlan(c)).flatMap(highest)] : n.inside.flatMap(highest)

const cushionName = "cushion"
/** The category for what nobody saw coming, however its name is written: no other group can have that name. */
export const cushionOf = (categories: ReadonlyArray<Category>): Category | undefined => categories.find((c) => c.kind === "top" && c.name.trim().toLowerCase() === cushionName)

/** The middle of the last three months for each, the larger of two. */
export const suggestionsFor = (b: BudgetMonth, past: PastSpending, today: Day): ReadonlyArray<Suggestion> =>
  b.tops.flatMap(highest).map((n) => {
    const covers = reachedFrom(n), spent = inOrder(historyBefore(past, covers, b.month, today, 3))
    return { category: n.category, covers, amount: upToTen(spent[Math.floor(spent.length / 2)] ?? Money.zero) }
  })

/** A tenth of what's planned, as far as there is money for it. */
export const cushionFor = ({ yoursToSpend }: BudgetMonth, planned: Cents): Cents =>
  Money.cents(Math.floor(Math.max(Math.min(yoursToSpend - planned, Math.trunc(planned / 10)), 0) / ten) * ten)
