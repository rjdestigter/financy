import type { Household } from "../contexts/household/index.ts"
import { type Day, Days } from "../shared-kernel/index.ts"

/* How a household looks ahead: how far, and at what prices. */

/** Prices go up this much a year unless the household's plan says otherwise. */
const usualInflation = 0.021

/** How much prices go up a year, as far as this household takes it. */
export const inflationOf = (h: Household): number => h.retirement?.inflation ?? usualInflation

const aYear = 366
/** Where the household's own forecast ends, for what's told of the time ahead as a whole: a year, or as far as it looks. */
export const usualEnd = ({ preferences }: Household, today: Day): Day =>
  Days.latest(Days.addDays(today, aYear), Days.addMonths(today, preferences.projectionMonths))
/** The last day any screen looks ahead to: twenty years on, or as far as the household looks. */
export const lastDayAhead = ({ preferences }: Household, today: Day): Day => Days.addMonths(today, Math.max(240, preferences.projectionMonths))
