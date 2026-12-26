import { businessCalendar } from "../contexts/calendar/index.ts"
import { forecast, type Forecast, type SizeOf } from "../contexts/forecast/index.ts"
import { type Household, jobsOf, paidByJobs } from "../contexts/household/index.ts"
import { type RateScenario, register } from "../contexts/ledger/index.ts"
import { type Day, Days, type ScheduledItemId, type Cents } from "../shared-kernel/index.ts"
import { followedBy } from "./budget/following.ts"
import { sizeOfBill } from "./expected-bills.ts"
import { inflationOf, lastDayAhead } from "./looking-ahead.ts"

/** What each job last paid on a payday, by its scheduled item. A bonus is for no payday, so it says nothing of the next pay. */
const lastPays = (h: Household, today: Day): ReadonlyMap<ScheduledItemId, Cents> => {
  const jobs = paidByJobs(h)
  return new Map(
    register(h.ledger)
      .toSorted((a, b) => a.day - b.day)
      .flatMap((r) => {
        const { item, nominal } = r.posting.settles ?? {}
        return item !== undefined && nominal !== undefined && jobs.has(item) && r.amount > 0 && r.day <= today ? [[item, r.amount] as const] : []
      })
  )
}

/** Jobs whose pay is expected, with no amount to go by. */
const unpaidJobs = (h: Household, today: Day): ReadonlyArray<ScheduledItemId> => {
  const known = lastPays(h, today), jobs = paidByJobs(h)
  return h.scheduling.items
    .filter((i) => i.isActive && jobs.has(i.id) && !known.has(i.id) && i.amount.kind === "fixed" && i.amount.amount === 0)
    .map((i) => i.id)
}

/**
 * What a job pays comes from working out its pay, which isn't built yet. Until it is, each pay is taken to be the same as
 * the last one that came in.
 */
const sizeOfPay = (h: Household, today: Day): SizeOf => {
  const last = lastPays(h, today)
  return (item) => {
    const amount = last.get(item.id)
    return amount === undefined ? undefined : { amount, detail: "Taken to be the same as your last pay" }
  }
}

/** What each payment comes to where the item itself doesn't say: a job's pay, or a utility's bill. */
export const sizeOf = (h: Household, today: Day): SizeOf => {
  const pay = sizeOfPay(h, today), bill = sizeOfBill(h, inflationOf(h))
  return (item, nominal) => pay(item, nominal) ?? bill(item, nominal)
}

/** What this household has that the forecast doesn't count yet, in words to finish "Not counted yet: …". */
export const notCounted = (h: Household, today: Day): ReadonlyArray<string> => [
  ...(h.scheduling.items.some((i) => i.isActive && i.sizing === "asNeeded") ? ["transfers made as needed"] : []),
  ...(unpaidJobs(h, today).length > 0 ? ["pay from a job that has none recorded yet"] : []),
  ...(jobsOf(h).some((j) => j.rrspRate + j.employerRRSPRate > 0) ? ["RRSP contributions taken from your pay"] : []),
  ...(h.retirement ? ["your retirement plan"] : [])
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
  const through = end ?? Days.addMonths(today, h.preferences.projectionMonths), inflation = inflationOf(h), follow = followedBy(h, today, through, inflation)
  return forecast({
    today,
    through,
    ledger: h.ledger,
    items: h.scheduling.items,
    mortgage: h.mortgage,
    calendar: businessCalendar(h.daysOff),
    inflation,
    scenario: scenario ?? h.preferences.rateScenario ?? "expected",
    sizeOf: sizeOf(h, today),
    dayToDay: (expected) => {
      const spending = follow(expected)
      return spending && withoutThisMonthsPlans ? { ...spending, weeks: spending.weeks.filter((w) => !w.isThisMonth) } : spending
    }
  })
}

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
