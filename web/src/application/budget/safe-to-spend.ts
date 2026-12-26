import { lastDayOf, monthOf } from "../../contexts/budgeting/index.ts"
import { firstDayBelow, lowPoint } from "../../contexts/forecast/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { mainAccount } from "../account-view.ts"
import type { Screen } from "../arrangement.ts"
import type { AccountFreshness } from "../freshness.ts"
import { outlook } from "../household-forecast.ts"
import { relativeDayInline } from "../relative-day.ts"
import { reviewList } from "../review.ts"
import { budgetFor } from "./budget.ts"
import { nextPay, untilPayday } from "./payday.ts"

/* The one figure that matters between pays, for the menu bar. It's the Budget's own, so the two always say the same. */

export interface SafeLine {
  readonly text: string
  readonly isWarning: boolean
  /** The screen it comes from. */
  readonly opens: Screen
}

export interface SafeToSpend {
  readonly amount: Cents
  /** The month is spent and scheduled past its plan. */
  readonly isOver: boolean
  /** "$533", or "$80 over" */
  readonly title: string
  readonly heading: string
  readonly spending: ReadonlyArray<SafeLine>
  readonly lowest: SafeLine | undefined
  readonly statements: ReadonlyArray<SafeLine>
  readonly toReview: SafeLine | undefined
}

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })

const lowestLine = (h: Household, today: Day): SafeLine | undefined => {
  const main = mainAccount(h), f = outlook(h, today), days = h.preferences.lookAheadDays, low = main && lowPoint(f, main.id, days, main.lowBalanceAlert)
  if (!low) return undefined
  const below = firstDayBelow(f, main.id, Money.zero)
  return below !== undefined && below <= today + days
    ? { text: `${main.name} goes below $0 ${relativeDayInline(below, today)}`, isWarning: true, opens: "overview" }
    : { text: `Lowest in ${main.name}: ${whole(low.balance)} ${relativeDayInline(low.day, today)}`, isWarning: low.isBelowAlert, opens: "overview" }
}

export const safeToSpend = (h: Household, freshness: ReadonlyArray<AccountFreshness>, today: Day): SafeToSpend => {
  const { left } = budgetFor(h, today)(monthOf(today)), until = untilPayday(h, today), next = nextPay(h, today), isOver = left < 0
  const month = Days.monthName(today), over = whole(Money.cents(Math.abs(left))), days = until && `${until.days} ${until.days === 1 ? "day" : "days"}`, noPay = `No pay before ${Days.shortDate(lastDayOf(today))}.`
  const figure = until
    ? `${whole(until.toSpend)} for ${days}${isOver ? `. ${month} is over by ${over}.` : `, about ${whole(until.perDay)} a day`}`
    : isOver ? `${over} over for ${month}. ${noPay}` : `${whole(left)} left. ${noPay}`
  const { left: waiting } = reviewList(h)
  return {
    amount: until?.toSpend ?? left, isOver,
    title: until ? whole(until.toSpend) : isOver ? `${over} over` : whole(left),
    heading: until ? `Yours to spend until payday, ${Days.shortDate(until.pay.day)}` : `Yours to spend in ${month}`,
    spending: [
      { text: figure, isWarning: isOver, opens: "budget" },
      { text: next ? `Next pay: ${whole(next.amount)} on ${Days.shortDate(next.day)}` : "Next pay: none scheduled", isWarning: false, opens: "budget" }
    ],
    lowest: lowestLine(h, today),
    statements: freshness.map((f) => ({ text: `${f.name}: ${f.says}${f.isLate ? ". Time for a new statement." : ""}`, isWarning: f.isLate, opens: "import" })),
    toReview: waiting === 0 ? undefined : { text: `${waiting} to review`, isWarning: false, opens: "import" }
  }
}
