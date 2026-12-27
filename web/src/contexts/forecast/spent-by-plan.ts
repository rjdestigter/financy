import { Match } from "effect"
import { Money } from "../../shared-kernel/index.ts"
import { type DayToDay, monthOf, type SpendingPart, type SpendingWeek } from "../budgeting/index.ts"
import type { Charge, ForecastItem } from "./item.ts"

/* Everyday spending as the budget plans it, a week at a time, in place of the estimates it stands in for. */

const nameOf = (part: SpendingPart): Pick<Charge, "category" | "name"> => Match.value(part).pipe(Match.discriminatorsExhaustive("kind")({
  plan: ({ category, name }) => ({ name, category }),
  notPlanned: () => ({ name: "Not planned yet" }),
  pace: () => ({ name: "More, at the pace you're spending" })
}))

const whatItIs = ({ hasGap, isThisMonth }: SpendingWeek): string =>
  `${isThisMonth ? `What's left of your budget${hasGap ? " and estimate" : ""} this month` : `Your budget's plan${hasGap ? " and the rest of your estimate" : ""}`}, spread over the weeks`

const itemOf = (week: SpendingWeek, { account }: DayToDay): ForecastItem => ({
  id: `budget|${week.week}`, day: week.day, nominal: week.week, name: "Budget: day to day", detail: whatItIs(week), account,
  amount: Money.negate(Money.sum(week.parts.map((p) => p.amount))), source: { kind: "budget" }, isEstimate: true, isTransfer: false, isLate: false,
  charges: week.parts.map(({ amount, of }) => ({ ...nameOf(of), amount }))
})

/** What's expected, with the budget's weeks. An estimate it stands in for stays in a month that has no plan of its own. */
export const spentByPlan = (expected: ReadonlyArray<ForecastItem>, plan: DayToDay): ReadonlyArray<ForecastItem> => [
  ...expected.filter(({ day, source }) => source.kind !== "scheduled" || !plan.replaced.has(source.item) || plan.keepsEstimates.has(monthOf(day))),
  ...plan.weeks.map((w) => itemOf(w, plan))
]
