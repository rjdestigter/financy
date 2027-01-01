import { type AccountId, type CategoryId, type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BudgetMonth } from "./month-budget.ts"
import { daysIn, lastDayOf, monthKey, monthOf, monthsBetween, nextMonth } from "./month.ts"
import type { Budget } from "./budget.ts"
import { pace } from "./pace.ts"
import { planRows } from "./rows.ts"

/*
 * The budget as a forecast's spending plan. Once there are day-to-day plans, what's left of them takes the place of the spending estimates
 * that are scheduled. It never makes the forecast look better than the estimates did, or than how the month is going.
 */

/** A spending estimate that repeats and is running now: everyday spending somebody guessed at. */
export interface Estimate {
  readonly item: ScheduledItemId
  readonly account: AccountId
  readonly category: CategoryId | undefined
  /** What it comes to a month as of today. */
  readonly now: Cents
  /** What it comes to in a later month, grown as it's set to. Nothing once it's over. */
  readonly inMonth: (month: Day) => Cents
}

/** The words for what isn't under a plan. */
export type SpendingPart = { readonly kind: "plan"; readonly category: CategoryId; readonly name: string } | { readonly kind: "notPlanned" } | { readonly kind: "pace" }

/** A week of day-to-day spending, dated so that it's counted before it happens. */
export interface SpendingWeek {
  readonly day: Day
  /** Its first day, which it's known by. */
  readonly week: Day
  readonly parts: ReadonlyArray<{ readonly of: SpendingPart; readonly amount: Cents }>
  readonly isThisMonth: boolean
  /** Some of it is what the plans don't cover of the estimate. */
  readonly hasGap: boolean
}

/** How a forecast spends day to day when it follows the budget. */
export interface DayToDay {
  readonly weeks: ReadonlyArray<SpendingWeek>
  /** Months with no plan of their own, which spend the estimates as they are. */
  readonly keepsEstimates: ReadonlySet<Day>
  readonly account: AccountId
  /** The estimates the plans stand in for. */
  readonly replaced: ReadonlySet<ScheduledItemId>
  /** What those came to a month. */
  readonly estimate: Cents
  /** This month's plans, and what's left of each, never below nothing. */
  readonly planned: Cents
  readonly leftOfPlans: Cents
  /** What the plans don't cover of the estimate a month, and what's still to be spent of that this month. */
  readonly notPlanned: Cents
  readonly notPlannedNow: Cents
  /** What today's pace adds by the end of the month. */
  readonly paceExtra: Cents
  readonly firstMonthWithoutPlans: Day | undefined
}

export interface DayToDayInput {
  readonly budget: Budget
  readonly today: Day
  readonly through: Day
  /** Each month's budget, with the estimates left out: one filed under Groceries would count against its plan twice. */
  readonly budgetOf: (month: Day) => BudgetMonth
  readonly estimates: ReadonlyArray<Estimate>
  /** Where the spending leaves from, going by the estimates it replaces. */
  readonly accountFor: (replaced: ReadonlyArray<Estimate>) => { readonly account: AccountId; readonly knownOn: Day } | undefined
  readonly inflation: number
}

/** Before a week of the month has gone by, its pace says too little. */
const paceAfter = 7

/** A month planned at nothing for itself alone is planned: it spends nothing. */
const isSetOnPurpose = ({ plans }: Budget, b: BudgetMonth): boolean => {
  const key = monthKey(b.month), own = new Set(plans.filter((p) => p.only?.[key] !== undefined).map((p) => p.category))
  return b.nodes.some((n) => n.section === "dayToDay" && own.has(n.category.id))
}

type Parts = SpendingWeek["parts"]
const atLeastNothing = (n: number): Cents => Money.cents(Math.max(n, 0))

/** The estimates the plans of a month stand in for: those under no category, or a day-to-day one. */
export const replacedBy = (b: BudgetMonth, estimates: ReadonlyArray<Estimate>): ReadonlyArray<Estimate> => {
  const daily = new Set(b.nodes.filter((n) => n.section === "dayToDay").map((n) => n.category.id))
  return estimates.filter((e) => e.category === undefined || daily.has(e.category))
}

/** Spread over the weeks from a day to the end of its month. Each part adds up to the cent by itself. */
const weeksOf = (start: Day, parts: Parts, { hasGap, isThisMonth, knownOn, through, today }: { readonly hasGap: boolean; readonly isThisMonth: boolean; readonly knownOn: Day; readonly through: Day; readonly today: Day }): ReadonlyArray<SpendingWeek> => {
  const end = lastDayOf(start), days = end - start + 1
  const upTo = (amount: Cents, covered: number): number => (covered >= days ? amount : Math.trunc(amount * covered / days))
  return Array.from({ length: Math.ceil(days / 7) }, (_, i) => {
    const week = Days.addDays(start, i * 7)
    // A known balance doesn't have what's still spent on its day. On the last day of the month that's tomorrow.
    return {
      week, day: Days.latest(week, Days.addDays(knownOn, 1)), isThisMonth, hasGap,
      parts: parts.map(({ amount, of }) => ({ of, amount: Money.cents(upTo(amount, (i + 1) * 7) - upTo(amount, i * 7)) })).filter((p) => p.amount > 0)
    }
  }).filter((w) => w.parts.length > 0 && w.day <= Days.latest(end, Days.addDays(today, 1)) && w.day <= through)
}

/** Undefined while nothing is planned day to day this month: the estimates are spent as they are. */
export const dayToDay = ({ accountFor, budget, budgetOf, estimates, inflation, through, today }: DayToDayInput): DayToDay | undefined => {
  const now = monthOf(today), b = budgetOf(now)
  if (b.planned <= 0 && !isSetOnPurpose(budget, b)) return undefined
  const replaced = replacedBy(b, estimates), from = accountFor(replaced)
  if (!from) return undefined

  const rows = planRows(b).filter((r) => r.planned > 0)
  const plans: Parts = rows.map((r) => ({ of: { kind: "plan", category: r.node.category.id, name: r.node.category.name }, amount: atLeastNothing(r.left) }))
  const leftOfPlans = Money.sum(plans.map((p) => p.amount)), estimate = Money.sum(replaced.map((e) => e.now))
  const notPlanned = b.planned > 0 ? atLeastNothing(estimate - b.planned) : Money.zero
  // Spending outside the plans uses up what isn't planned first, so the month comes to the estimate and not more. A refund is the plan's own.
  const inPlans = Money.sum(rows.map((r) => Money.cents(Math.min(r.spent + r.scheduled, r.planned))))
  const notPlannedNow = atLeastNothing(notPlanned - Math.max(b.spent + b.scheduled - inPlans, 0))
  const { daysGone, status } = pace(b, today), daysToGo = daysIn(now) - daysGone
  const paceExtra = (status.kind === "fast" || (status.kind === "over" || status.kind === "unclear")) && daysGone >= paceAfter && daysToGo > 0
    ? atLeastNothing(Math.trunc(b.spent * daysToGo / daysGone) - leftOfPlans - notPlannedNow - b.scheduled) : Money.zero
  const spread = { knownOn: from.knownOn, through, today }
  const thisMonth = weeksOf(today, [...plans, { of: { kind: "notPlanned" }, amount: notPlannedNow }, { of: { kind: "pace" }, amount: paceExtra }],
    { ...spread, isThisMonth: true, hasGap: notPlannedNow > 0 })

  /** A later month by its own plans and sections, as its own budget will show them. Undefined when it has none. */
  const later = (month: Day): ReadonlyArray<SpendingWeek> | undefined => {
    const then = budgetOf(month), own = planRows(then).filter((r) => r.planned > 0)
    if (own.length === 0) return isSetOnPurpose(budget, then) ? [] : undefined
    const rise = Math.pow(1 + inflation, Math.trunc(monthsBetween(now, month) / 12))
    const risen = own.map((r) => ({ ...r, planned: Money.rounded(r.planned * rise) }))
    const covered = Money.sum(risen.map((r) => Money.cents(Math.min(r.scheduled, r.planned)))), all = Money.sum(risen.map((r) => r.planned))
    const short = atLeastNothing(Money.sum(replaced.map((e) => e.inMonth(month))) - all), gap = atLeastNothing(short - Math.max(then.scheduled - covered, 0))
    return weeksOf(month, [
      ...risen.map((r) => ({ of: { kind: "plan" as const, category: r.node.category.id, name: r.node.category.name }, amount: atLeastNothing(r.planned - r.scheduled) })),
      { of: { kind: "notPlanned" as const }, amount: gap }
    ], { ...spread, isThisMonth: false, hasGap: gap > 0 })
  }
  const months = Array.from({ length: Math.max(monthsBetween(now, through), 0) }, (_, i) => nextMonth(now, i + 1)).map((month) => ({ month, weeks: later(month) }))
  const without = months.filter((m) => m.weeks === undefined).map((m) => m.month)
  return {
    weeks: [...thisMonth, ...months.flatMap((m) => m.weeks ?? [])], keepsEstimates: new Set(without), account: from.account,
    replaced: new Set(replaced.map((e) => e.item)), estimate, planned: b.planned, leftOfPlans, notPlanned, notPlannedNow, paceExtra, firstMonthWithoutPlans: without[0]
  }
}
