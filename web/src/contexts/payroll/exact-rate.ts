import type { Cents } from "../../shared-kernel/index.ts"
import { inDollars, toCents } from "./income-tax.ts"
import { mostGross } from "./job.ts"

/* A sum is only shown when it's true as it's shown, so a rate gets as many places as that takes. */

const toPlaces = (x: number, places: number): number => Math.round(x * 10 ** places) / 10 ** places
const between = (least: number, most: number): ReadonlyArray<number> => Array.from({ length: most - least + 1 }, (_, i) => least + i)

/** A rate as it's written in a percentage, such as 5.95, that gives this amount on what it's of. Undefined when none does. */
export const exactPercentage = (rate: number, of: Cents, gives: Cents): number | undefined =>
  between(0, 8).map((places) => toPlaces(rate * 100, places)).find((percentage) => toCents(inDollars(of) * percentage / 100) === gives)

/** The factor of a raise, such as 1.025, that gives this gross when it's come `times` times. */
export const exactFactor = (raise: number, times: number, of: Cents, gives: Cents): number | undefined => {
  const most = inDollars(gives > mostGross ? gives : mostGross)
  return between(3, 10).map((places) => toPlaces(Math.max(1 + raise, 0), places)).find((factor) => {
    const raised = inDollars(of) * factor ** times
    return raised <= most && toCents(raised) === gives
  })
}
