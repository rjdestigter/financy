import { businessCalendar } from "../contexts/calendar/index.ts"
import { forecast, type Forecast, type SizeOf } from "../contexts/forecast/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { type RateScenario, register } from "../contexts/ledger/index.ts"
import { type Day, Days, type ScheduledItemId } from "../shared-kernel/index.ts"

/** Prices go up this much a year unless the household's plan says otherwise. */
const usualInflation = 0.021

/** The scheduled items a job pays into. */
const paidByJobs = (h: Household): ReadonlySet<ScheduledItemId> =>
  new Set([h.payroll.main, ...(h.payroll.others ?? [])].flatMap((job) => (job?.ruleID ? [job.ruleID] : [])))

/**
 * What a job pays comes from working out its pay, which isn't built yet. Until it is, each pay is taken to be the same as
 * the last one that came in.
 */
const likeLastPay = (h: Household, today: Day): SizeOf => {
  const jobs = paidByJobs(h)
  const last = new Map(
    register(h.ledger)
      .filter((r) => r.amount > 0 && r.day <= today && r.posting.settles !== undefined && jobs.has(r.posting.settles.item))
      .toSorted((a, b) => a.day - b.day)
      .map((r) => [r.posting.settles?.item, r.amount])
  )
  return (item) => {
    const amount = last.get(item.id)
    return amount === undefined ? undefined : { amount, detail: "Taken to be the same as your last pay" }
  }
}

/** What this household has that the forecast doesn't count yet, in words to finish "Not counted yet: …". */
export const notCounted = (h: Household): ReadonlyArray<string> => [
  ...(h.scheduling.items.some((i) => i.isActive && i.sizing === "asNeeded") ? ["transfers made as needed"] : []),
  ...(h.budget.plans.some((p) => p.monthly > 0) ? ["your budget's plan for day-to-day spending"] : []),
  ...(h.retirement ? ["your retirement plan"] : [])
]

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
    inflation: h.retirement?.inflation ?? usualInflation,
    scenario: scenario ?? h.preferences.rateScenario ?? "expected",
    sizeOf: likeLastPay(h, today)
  })
