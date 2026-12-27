import { budgetsOf, type DayToDay, dayToDay, type Estimate, monthOf, replacedBy } from "../../contexts/budgeting/index.ts"
import type { ForecastItem } from "../../contexts/forecast/index.ts"
import { budgetFacts, type Household, schedulingFacts } from "../../contexts/household/index.ts"
import { canSpendFrom } from "../../contexts/ledger/index.ts"
import { amountOn, isRunning, riseFactor, type ScheduledItem, timesAYear, typicalAmount } from "../../contexts/scheduling/index.ts"
import { type Cents, type Day, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { riseOf, typicalOf } from "../bills/expected-bills.ts"
import { recordedIn, scheduledIn } from "./counting.ts"
import { setIn } from "./set-elsewhere.ts"

/* The budget as the forecast's spending plan: what it stands in for, and what it spends instead. */

/** Spending that goes on: as an estimate, day-to-day plans can take its place. One on a few set dates is always counted as it is. */
export const canBePlanned = ({ flow, schedule }: ScheduledItem): boolean => flow.kind === "expense" && timesAYear(schedule) !== undefined

/** What an item comes to a month as of a day, before it rises. One with seasons comes to what a year of them does. */
export const aMonthOf = (h: Household, item: ScheduledItem, day: Day): Cents => {
  const each = typicalOf(h, item, day) ?? (item.amount.kind === "seasonal" ? typicalAmount(item.amount) : amountOn(item.amount, day))
  return Money.cents(Math.trunc(each * (timesAYear(item.schedule) ?? 0) / 12))
}

/** Everyday spending somebody guessed at that's going on today, but for what they chose to count on top of the budget. */
export const estimatesOf = (h: Household, today: Day, inflation: number): ReadonlyArray<Estimate> => {
  const { calendar } = schedulingFacts(h)
  return h.scheduling.items.flatMap((item): ReadonlyArray<Estimate> => {
    const { category, flow, id, isEstimate, keptWithBudget } = item, rises = riseOf(h, item)
    if (!isEstimate || keptWithBudget || flow.kind !== "expense" || !canBePlanned(item) || !isRunning(item, today, calendar)) return []
    const on = (day: Day): Cents => Money.rounded(aMonthOf(h, item, day) * (rises ? riseFactor(rises, day, inflation) : 1))
    return [{ item: id, account: flow.account, category, now: on(today), inMonth: (month) => (isRunning(item, month, calendar) ? on(month) : Money.zero) }]
  })
}

/** Where day-to-day spending leaves from: the account that was chosen while it can be spent from, the largest estimate's, or the first for it. */
export const spendingAccount = (h: Household, replaced: ReadonlyArray<Estimate>) => {
  const { accounts } = h.ledger, chosen = accounts.find((a) => a.id === h.preferences.budgetAccount)
  if (chosen && canSpendFrom(chosen)) return chosen
  const largest = replaced.reduce<Estimate | undefined>((so, e) => (so === undefined || e.now > so.now ? e : so), undefined)
  return (largest && accounts.find((a) => a.id === largest.account)) ?? accounts.find((a) => a.kind === "chequing")
}

/** How a forecast spends day to day, given what's scheduled in it. Undefined when nothing is planned: the estimates are spent. */
export const followedBy = (h: Household, today: Day, through: Day, inflation: number) => (expected: ReadonlyArray<ForecastItem>): DayToDay | undefined => {
  // Covering or closing a month can plan a category that has no plan of its own.
  if (h.budget.plans.length === 0 && h.budget.book === undefined) return undefined
  const estimates = estimatesOf(h, today, inflation), without = (gone: ReadonlySet<ScheduledItemId>) => expected.filter((i) => i.source.kind !== "scheduled" || !gone.has(i.source.item))
  const about = { budget: h.budget, facts: budgetFacts(h), today, recordedIn: recordedIn(h), setIn: setIn(h, today) }
  // Without them, or one that's filed under a plan would count against it twice.
  const now = budgetsOf({ ...about, scheduledIn: scheduledIn(h, without(new Set(estimates.map((e) => e.item)))) })(today)
  const later = budgetsOf({ ...about, scheduledIn: scheduledIn(h, without(new Set(replacedBy(now, estimates).map((e) => e.item)))), onlyDayToDay: true })
  return dayToDay({
    budget: h.budget, today, through, estimates, inflation, budgetOf: (month) => (month === monthOf(today) ? now : later(month)),
    accountFor: (replaced) => {
      const account = spendingAccount(h, replaced)
      return account && { account: account.id, knownOn: account.known.day }
    }
  })
}
