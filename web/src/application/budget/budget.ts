import { type BudgetInput, type BudgetMonth, budgetsOf, type Estimate, replacedBy } from "../../contexts/budgeting/index.ts"
import type { Forecast } from "../../contexts/forecast/index.ts"
import { budgetFacts, type Household } from "../../contexts/household/index.ts"
import { type Cents, type Day, remembered } from "../../shared-kernel/index.ts"
import { inflationOf } from "../looking-ahead.ts"
import { recordedIn, scheduledIn } from "./counting.ts"
import { estimatesOf } from "./following.ts"
import { budgetItems } from "./not-in-yet.ts"
import { setIn } from "./set-elsewhere.ts"

/* A household's budget: worked out from its ledger and its forecast each time, and never saved. */

export type BudgetFor = (day: Day) => BudgetMonth

/** Each closed month passes the same on for as long as nothing in the household changes. */
const passedOn = remembered((_: Household) => new Map<Day, Cents>())

/** What a month's budget is worked out from, with a forecast's payments as what's still to come. */
export const budgetInput = (h: Household, { items, today }: Pick<Forecast, "items" | "today">): BudgetInput => ({
  budget: h.budget, facts: budgetFacts(h), today, recordedIn: recordedIn(h), scheduledIn: scheduledIn(h, items), setIn: setIn(h, today)
})

const looked = new WeakMap<Household, { readonly today: Day; readonly budget: BudgetFor }>()

/** The budget of any month, the same on every screen. */
export const budgetFor = (h: Household, today: Day): BudgetFor => {
  const known = looked.get(h)
  if (known?.today === today) return known.budget
  const budget = budgetsOf({ ...budgetInput(h, { items: budgetItems(h, today), today }), passedOn: passedOn(h) })
  looked.set(h, { today, budget })
  return budget
}

/** The spending estimates that this month's plans stand in for, or would. */
export const replacedNow = (h: Household, today: Day): ReadonlyArray<Estimate> => replacedBy(budgetFor(h, today)(today), estimatesOf(h, today, inflationOf(h)))
