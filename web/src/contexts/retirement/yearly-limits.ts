import { type Day, Days } from "../../shared-kernel/index.ts"
import type { Registration } from "../ledger/index.ts"

/* What has to come out of a RRIF or a LIF in a year, and the most that may. Both are a share of its value on January 1, by its holder's age that day. */

const from71 = [
  0.0528, 0.054, 0.0553, 0.0567, 0.0582, 0.0598, 0.0617, 0.0636, 0.0658, 0.0682, 0.0708, 0.0738, 0.0771, 0.0808, 0.0851, 0.0899, 0.0955, 0.1021, 0.1099, 0.1192,
  0.1306, 0.1449, 0.1634, 0.1879
]
/** To 70, what lasts to 90 in equal parts; from 71 the CRA's own table. */
export const yearlyMinimum = (age: number): number => (age <= 70 ? 1 / (90 - age) : from71[age - 71] ?? 0.2)

/** What a payment for each year to 90 would be at 6%. All of it once that's a year away. */
export const yearlyMaximum = (age: number): number => {
  const years = 90 - age, year = 1 / 1.06
  return years <= 1 ? 1 : (1 - year) / (1 - Math.pow(year, years))
}

/**
 * The first year a minimum has to come out: a RRIF's or a LIF's next year, since this year's may be taken already, and an RRSP's when its
 * holder turns 72, as it has to be a RRIF by then. Nothing else has one.
 */
export const firstMinimumYear = (registration: Registration | undefined, birth: Day, today: Day): number | undefined => {
  const next = Days.civil(today).year + 1
  return registration === "rrif" || registration === "lif" ? next : registration === "rrsp" ? Math.max(Days.civil(birth).year + 72, next) : undefined
}
