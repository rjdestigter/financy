import { businessCalendar } from "../contexts/calendar/index.ts"
import { forecast, type Forecast, type ForecastItem, notInYet, type SizeOf } from "../contexts/forecast/index.ts"
import { type Household, jobsOf } from "../contexts/household/index.ts"
import { type RateScenario } from "../contexts/ledger/index.ts"
import { everydayAccountOf } from "../contexts/retirement/index.ts"
import { type AccountId, type Day, Days } from "../shared-kernel/index.ts"
import { followedBy } from "./budget/following.ts"
import { sizeOfBill } from "./bills/expected-bills.ts"
import { inflationOf, lastDayAhead } from "./looking-ahead.ts"
import { depositOf, sizeOfPay } from "./pay/job-pays.ts"
import { planAhead } from "./retirement/plan-ahead.ts"

/** Jobs whose pay is expected, with neither a gross to work it out from nor an amount of their own. */
const unknownPay = (h: Household): boolean => jobsOf(h).some((job) => {
  const item = job.salary.length > 0 ? undefined : depositOf(h, job)
  return item?.isActive === true && item.amount.kind === "fixed" && item.amount.amount === 0
})

/** What each payment through a day comes to where the item itself doesn't say: a job's pay, or a utility's bill. */
export const sizeOf = (h: Household, through: Day): SizeOf => {
  const pay = sizeOfPay(h, through), bill = sizeOfBill(h, inflationOf(h))
  return (item, payment) => pay(item, payment) ?? bill(item, payment)
}

/** An as-needed transfer that never moves anything: they keep the everyday account of a retirement plan topped up, or take what's extra out of it. */
const hasIdleTransfer = (h: Household): boolean => {
  const everyday = h.retirement && everydayAccountOf(h.retirement, h.ledger.accounts)?.id
  return h.scheduling.items.some(({ flow, isActive, sizing }) =>
    isActive && sizing === "asNeeded" && flow.kind === "transfer" && (everyday === undefined || (flow.from !== everyday && flow.to !== everyday)))
}

/** What this household has that the forecast doesn't count yet, in words to finish "Not counted yet: …". */
export const notCounted = (h: Household): ReadonlyArray<string> => [
  ...(hasIdleTransfer(h) ? [h.retirement ? "as-needed transfers that don't touch your everyday account" : "as-needed transfers, which need a retirement plan"] : []),
  ...(unknownPay(h) ? ["pay from a job that has no gross pay yet"] : []),
  ...(jobsOf(h).some((j) => j.rrspRate + j.employerRRSPRate > 0 && j.rrspAccountID === undefined) ? ["RRSP contributions taken from your pay"] : [])
]

/** How far ahead an account is looked at. */
export const daysAhead = 60

export interface ForecastOptions {
  /** The household's own look ahead when missing. */
  readonly through?: Day
  readonly scenario?: RateScenario
  /** With nothing more spent day to day this month, to see what the budget itself does to a balance. */
  readonly withoutThisMonthsPlans?: boolean
}

/** A household's forecast: the one place its parts are brought together for it. */
export const householdForecast = (h: Household, today: Day, { scenario, through: end, withoutThisMonthsPlans = false }: ForecastOptions = {}): Forecast => {
  const through = end ?? Days.addMonths(today, h.preferences.projectionMonths), inflation = inflationOf(h), retirement = planAhead(h, today)
  // GIS goes by all of next year's pay, wherever the forecast ends.
  const known = retirement ? Days.latest(through, Days.day(Days.civil(today).year + 1, 12, 31)) : through, follow = followedBy(h, today, through, inflation)
  return forecast({
    today,
    through,
    ledger: h.ledger,
    items: h.scheduling.items,
    mortgage: h.mortgage,
    calendar: businessCalendar(h.daysOff),
    inflation,
    scenario: scenario ?? h.preferences.rateScenario ?? "expected",
    sizeOf: sizeOf(h, known),
    retirement,
    dayToDay: (expected) => {
      const spending = follow(expected)
      return spending && withoutThisMonthsPlans ? { ...spending, weeks: spending.weeks.filter((w) => !w.isThisMonth) } : spending
    }
  })
}

/** Payments from before what a forecast still expects, that each account's statements don't reach: whether they were made isn't known. */
export const paymentsNotInYet = (h: Household, today: Day, statementsThrough: ReadonlyMap<AccountId, Day>): ReadonlyArray<ForecastItem> => notInYet({
  today, through: today, ledger: h.ledger, items: h.scheduling.items, mortgage: h.mortgage, calendar: businessCalendar(h.daysOff), inflation: inflationOf(h),
  scenario: "expected", sizeOf: sizeOf(h, today)
}, statementsThrough)

const looked = new WeakMap<Household, { readonly today: Day; readonly forecast: Forecast }>()

/**
 * The one forecast every screen's figures come from, and every payment is looked up in. How far it goes can change where a
 * moved card payment fits, so another length could show another balance for the same day.
 */
export const outlook = (h: Household, today: Day): Forecast => {
  const known = looked.get(h)
  if (known?.today === today) return known.forecast
  const forecast = householdForecast(h, today, { through: lastDayAhead(h, today) })
  looked.set(h, { today, forecast })
  return forecast
}
