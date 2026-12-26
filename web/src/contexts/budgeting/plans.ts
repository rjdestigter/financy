import { type CategoryId, type Cents, type Day, Money } from "../../shared-kernel/index.ts"
import { movedInto } from "./book.ts"
import type { Budget, CategoryPlan } from "./budget.ts"
import { monthKey } from "./month.ts"

/** The key of a plan that has been there from the start. */
export const fromTheStart = "0000-00"

export const planOf = ({ plans }: Budget, category: CategoryId): CategoryPlan => plans.find((p) => p.category === category) ?? { category, monthly: Money.zero }

/** The plan in place in a month, without one set for that month alone: that says nothing of where a category belongs. */
export const standingPlan = ({ history = {}, monthly, since }: CategoryPlan, key: string): Cents => {
  const began = Object.keys(history).toSorted()
  if (since === undefined || key >= since || began.length === 0) return monthly
  return history[began.findLast((k) => k <= key) ?? began[0]!] ?? monthly
}

/** Whether a month has a plan of its own, beside the one for every month. */
export const isPlannedAlone = (budget: Budget, category: CategoryId, month: Day): boolean => planOf(budget, category).only?.[monthKey(month)] !== undefined

/** What was planned for a month, before covering moved anything. */
export const basePlan = (plan: CategoryPlan, key: string): Cents => plan.only?.[key] ?? standingPlan(plan, key)

/** What a category is planned at in a month, with what the budget book moved into it or out of it. */
export const plannedIn = (budget: Budget, category: CategoryId, month: Day): Cents =>
  Money.add(basePlan(planOf(budget, category), monthKey(month)), movedInto(budget, { kind: "plan", category }, month))
