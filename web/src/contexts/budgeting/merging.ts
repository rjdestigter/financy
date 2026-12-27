import { type CategoryId, type Cents, Money } from "../../shared-kernel/index.ts"
import { bookOf, withBook } from "./book.ts"
import type { AdjustmentTarget, Budget, CategoryPlan } from "./budget.ts"
import { basePlan, fromTheStart, planOf, standingPlan } from "./plans.ts"

/* What two categories were planned at, when one is merged into the other. */

const isPlanned = ({ history, monthly, only, potOpening }: CategoryPlan): boolean => monthly !== 0 || [history, only, potOpening].some((x) => x !== undefined)

/** One plan on top of the other's, month by month: each month plans what the two did then, so a past one stays as it was. */
const added = (from: CategoryPlan, to: CategoryPlan): CategoryPlan => {
  const { history: _, only: __, potOpening: ___, since: ____, ...rest } = to, sum = (of: (plan: CategoryPlan) => Cents): Cents => Money.add(of(from), of(to))
  const only = Object.fromEntries([...new Set([from, to].flatMap((p) => Object.keys(p.only ?? {})))].map((key) => [key, sum((p) => basePlan(p, key))]))
  // The plan changes in every month that either one's did.
  const began = [...new Set([fromTheStart, ...[from, to].flatMap((p) => [...(p.since === undefined ? [] : [p.since]), ...Object.keys(p.history ?? {})])])].toSorted()
  const steps = began.reduce<ReadonlyArray<readonly [string, Cents]>>((so, key) => {
    const plan = sum((p) => standingPlan(p, key))
    return so.at(-1)?.[1] === plan ? so : [...so, [key, plan]]
  }, [])
  const last = steps.at(-1)!, potStart = to.potStart ?? from.potStart
  return {
    ...rest, monthly: sum((p) => p.monthly),
    ...(steps.length > 1 ? { since: last[0], history: Object.fromEntries(steps.slice(0, -1)) } : {}),
    ...(Object.keys(only).length > 0 ? { only } : {}),
    ...(potStart === undefined ? {} : { potStart }),
    ...([from, to].every((p) => p.potOpening === undefined) ? {} : { potOpening: sum((p) => p.potOpening ?? Money.zero) })
  }
}

/** The budget after a category went into another: its plans on top of that one's, and what was covered or closed into it or out of it. */
export const mergedPlans = (budget: Budget, category: CategoryId, into: CategoryId): Budget => {
  const from = planOf(budget, category), book = bookOf(budget), others = budget.plans.filter((p) => p.category !== category)
  const now = (target: AdjustmentTarget): AdjustmentTarget => (target.kind !== "room" && target.category === category ? { ...target, category: into } : target)
  const plans = isPlanned(from) ? [...others.filter((p) => p.category !== into), added(from, planOf(budget, into))] : others
  return withBook({ ...budget, plans }, { ...book, adjustments: book.adjustments.map((a) => ({ ...a, target: now(a.target) })) })
}

/** Whether covering or closing a month moved money to or from a category. */
export const movesMoneyOf = (budget: Budget, category: CategoryId): boolean => bookOf(budget).adjustments.some(({ target }) => target.kind !== "room" && target.category === category)
export const withoutPlanOf = (budget: Budget, category: CategoryId): Budget => ({ ...budget, plans: budget.plans.filter((p) => p.category !== category) })
