import { type Day, Days } from "../../shared-kernel/index.ts"
import { ageOn, endDay, type RetirementPlan } from "../retirement/index.ts"
import type { Forecast } from "./forecast.ts"

/* Whether the money lasts, counting every account. */

export interface Lasting {
  /** The first day everything together can't cover what goes out. Missing: it lasts to the plan's end. */
  readonly runsOut?: Day
  /** The age it's back for good, or at least for three months: the home is sold, or a pension starts. */
  readonly backAt?: number
}

/** A few good days after money lands, with the next bill sinking it again, aren't back. */
const daysWithoutShort = 90

export const lasting = ({ shortDays, through, today }: Forecast, plan: RetirementPlan): Lasting => {
  const end = endDay(plan, today), stop = Days.earliest(end, through), short = shortDays.filter((d) => d < end).toSorted((a, b) => a - b), [runsOut] = short
  if (runsOut === undefined) return {}
  const last = short.find((d, i) => i === short.length - 1 || Days.daysBetween(d, short[i + 1]!) > daysWithoutShort)!
  return Days.addDays(last, daysWithoutShort) < stop ? { runsOut, backAt: ageOn(plan.birth, Days.addDays(last, 1)) } : { runsOut }
}
