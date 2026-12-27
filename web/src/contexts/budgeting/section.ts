import { Match } from "effect"
import type { CategoryId, Cents, Day } from "../../shared-kernel/index.ts"
import { type Category, lineage } from "../ledger/index.ts"
import type { CategoryPlan } from "./budget.ts"
import { monthKey } from "./month.ts"
import { standingPlan } from "./plans.ts"

/** Where a category's money shows. Every spending category is in one of these each month. */
export type Section = NonNullable<CategoryPlan["placement"]>
/** What plans a category instead of the person. */
export type SetBy = "pay" | "mortgage" | "bills"

export const sectionName = (s: Section): string => Match.value(s).pipe(
  Match.when("fixed", () => "Bills and fixed"), Match.when("dayToDay", () => "Day to day"), Match.when("setAside", () => "Set aside"), Match.exhaustive
)

/** What others know that says where a category belongs. */
export interface BudgetFacts {
  readonly categories: ReadonlyArray<Category>
  readonly setBy: ReadonlyMap<CategoryId, SetBy>
  /** What the regular payments under each category come to in a typical month, at that month's amounts. */
  readonly regularIn: (month: Day) => ReadonlyMap<CategoryId, Cents>
}

/** Income isn't budgeted, and what comes once or twice a year is saved for. The top of a category says which. */
export const topsOf = (categories: ReadonlyArray<Category>) => {
  const up = lineage(categories), tops = new Map(categories.map((c) => [c.id, up(c.id).at(-1)]))
  const top = (id: CategoryId) => {
    const found = tops.get(id)
    return found?.kind === "top" ? found : undefined
  }
  return { isIncome: (id: CategoryId): boolean => top(id)?.isIncome === true, isIrregular: (id: CategoryId): boolean => top(id)?.isIrregular === true }
}

/**
 * The section of a category. With a month, by the plan that stood then, so a past month keeps its place when the plan changes
 * later. Without one, by the plan from now on. Regular payments that are most of a plan make it a fixed cost.
 */
export const sectionIn = (
  plan: CategoryPlan, { isIrregular, isSet, regular }: { readonly isIrregular: boolean; readonly isSet: boolean; readonly regular: Cents }, month?: Day
): Section => {
  const key = month === undefined ? undefined : monthKey(month)
  if (plan.placement !== undefined && (key === undefined || key >= (plan.placementSince ?? ""))) return plan.placement
  if (isIrregular) return "setAside"
  if (isSet) return "fixed"
  const planned = key === undefined ? plan.monthly : standingPlan(plan, key)
  return regular > 0 && (planned === 0 || regular * 4 >= planned * 3) ? "fixed" : "dayToDay"
}
