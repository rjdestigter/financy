import type { Household } from "../../contexts/household/index.ts"
import { findAccount } from "../../contexts/ledger/index.ts"
import { lastDayOf, monthOf } from "../../contexts/budgeting/index.ts"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { outlook } from "../household-forecast.ts"
import { replacedNow } from "./budget.ts"

/* Where the forecast gets everyday spending from, in words. */

export interface SpendingLine {
  readonly text: string
  readonly isWarning: boolean
  readonly opens?: { readonly screen: "budget" | "scheduled"; readonly name: string }
}

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })

/** What everyday spending comes to a month by the estimates on Scheduled. */
export const estimatedAMonth = (h: Household, today: Day): Cents => Money.sum(replacedNow(h, today).map((e) => e.now))

/** The same in a month: those running then, each grown as it's set to. */
export const estimatedIn = (h: Household, month: Day, today: Day): Cents =>
  month <= today ? estimatedAMonth(h, today) : Money.sum(replacedNow(h, today).map((e) => e.inMonth(monthOf(month))))

export const spendingLines = (h: Household, today: Day): ReadonlyArray<SpendingLine> => {
  const { dayToDay: s } = outlook(h, today), line = (text: string, more: Partial<SpendingLine> = {}): SpendingLine => ({ text, isWarning: false, ...more })
  if (!s) {
    const estimate = estimatedAMonth(h, today)
    return estimate === 0 ? [] : [line(`Day-to-day spending is your estimate, about ${whole(estimate)} a month. Plan it on the Budget and Cash flow follows your plan.`, { opens: { screen: "budget", name: "Plan it" } })]
  }
  const from = findAccount(h.ledger, s.account)?.name ?? "an account", { firstMonthWithoutPlans: without } = s
  return [
    line(`Day-to-day spending follows your budget: the ${whole(s.leftOfPlans)} left of ${Days.monthName(today)}'s ${whole(s.planned)} plan, then each month's plan, from ${from}.`, { opens: { screen: "budget", name: "Open the Budget" } }),
    ...(s.notPlanned > 0 ? [line(`Your plans cover ${whole(s.planned)} of your ${whole(s.estimate)}-a-month estimate, so the other ${whole(s.notPlanned)} is still counted. Plan more on the Budget, or lower the estimate on Scheduled.`,
      { isWarning: true, opens: { screen: "scheduled", name: "Open Scheduled" } })] : []),
    ...(without === undefined ? [] : [line(s.replaced.size > 0
      ? `${Days.monthName(without)} has no day-to-day plan yet, so it spends your estimate, as does any later month with none.`
      : `${Days.monthName(without)} has no day-to-day plan yet, so nothing is counted for it, nor for any later month with none.`)]),
    ...(s.paceExtra > 0 ? [line(`You're spending faster than planned, so this counts ${whole(s.paceExtra)} more by ${Days.monthDay(lastDayOf(today))}, at your pace so far.`, { isWarning: true })] : [])
  ]
}
