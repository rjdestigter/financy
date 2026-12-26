import { businessCalendar } from "../contexts/calendar/index.ts"
import { forecast, type Forecast, type SizeOf } from "../contexts/forecast/index.ts"
import { type Household, jobsOf, paidByJobs } from "../contexts/household/index.ts"
import { type RateScenario, register } from "../contexts/ledger/index.ts"
import { type Day, Days, type ScheduledItemId, type Cents } from "../shared-kernel/index.ts"
import { sizeOfBill } from "./expected-bills.ts"

/** Prices go up this much a year unless the household's plan says otherwise. */
const usualInflation = 0.021

/** How much prices go up a year, as far as this household takes it. */
export const inflationOf = (h: Household): number => h.retirement?.inflation ?? usualInflation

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
  ...(h.budget.plans.some((p) => p.monthly > 0) ? ["your budget's plan for day-to-day spending"] : []),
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
}

/** A household's forecast: the one place its parts are brought together for it. */
export const householdForecast = (h: Household, today: Day, { scenario, through }: ForecastOptions = {}): Forecast =>
  forecast({
    today,
    through: through ?? Days.addMonths(today, h.preferences.projectionMonths),
    ledger: h.ledger,
    items: h.scheduling.items,
    mortgage: h.mortgage,
    calendar: businessCalendar(h.daysOff),
    inflation: inflationOf(h),
    scenario: scenario ?? h.preferences.rateScenario ?? "expected",
    sizeOf: sizeOf(h, today)
  })

const aYear = 366
/** Where the household's own forecast ends, for what's told of the time ahead as a whole: a year, or as far as it looks. */
export const usualEnd = ({ preferences }: Household, today: Day): Day =>
  Days.latest(Days.addDays(today, aYear), Days.addMonths(today, preferences.projectionMonths))
/** The last day any screen looks ahead to: twenty years on, or as far as the household looks. */
export const lastDayAhead = ({ preferences }: Household, today: Day): Day => Days.addMonths(today, Math.max(240, preferences.projectionMonths))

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
