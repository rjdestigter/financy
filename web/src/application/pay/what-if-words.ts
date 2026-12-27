import { type Effect, type TaxStep, yearOf, yearsTaxAt } from "../../contexts/payroll/index.ts"
import { inCents, wholeDollars } from "./figures.ts"
import type { PayStory } from "./story.ts"
import { isInQuebec } from "./story-words.ts"

/* What the slider under a pay's income tax says, and the steps above it. */

const size = (n: number): string => wholeDollars(Math.abs(n))

export const effectWords = (s: PayStory, e: Effect): string => {
  const aPay = `(about ${size(e.net / s.it.working.withholding.periods)} a pay)`
  if (e.change < 0) return `Put ${size(e.change)} more a year into your RRSP and you'd pay ${size(e.tax)} less income tax, so your deposits go down by only ${size(e.net)} ${aPay}.`
  if (e.change > 0) {
    const matched = e.matched >= 0.5 ? `, with ${size(e.matched)} more from your employer` : "", rrsp = e.rrsp >= 0.5 ? `, and ${size(e.rrsp)} more goes into your RRSP${matched}` : ""
    const contributions = e.contributions >= 0.5 ? ` and ${size(e.contributions)} to ${isInQuebec(s) ? "QPP and EI" : "CPP and EI"}` : ""
    return `With a ${size(e.change)} raise your deposits go up by ${size(e.net)} a year ${aPay}${rrsp}. ${size(e.tax)} goes to income tax${contributions}.`
  }
  return s.reach.rrsp === 0 ? `You've used your RRSP room for ${yearOf(s.it)}. Slide to see what a raise would do.` : "Slide to see what putting more into your RRSP, or a raise, would do."
}
/** What the slider says of where it is. */
export const slidTo = (change: number): string => (change === 0 ? "No change" : change < 0 ? `${size(change)} more RRSP a year` : `A ${size(change)} raise a year`)

/** Why the RRSP side goes as far as it does. The limit is only asked for this year's. */
export const roomWords = ({ it, reach, room }: PayStory, thisYear: number): string | undefined => {
  const year = yearOf(it)
  if (room === undefined) return year === thisYear ? "Enter your RRSP deduction limit below, in Tax for the year, and this stops at the room you have left." : undefined
  const left = Math.floor(room / 100)
  if (left < 0) return `You've put ${size(left)} more into your RRSP for ${year} than your room allows.`
  if (left > reach.rrsp) return `You have ${size(left)} of RRSP room left for ${year}; this goes as far as your taxable income.`
  return left > 0 ? `This goes as far as the ${size(left)} of RRSP room you have left for ${year}.` : undefined
}

/** The year's income tax with a change to it. */
export const yearsTaxWith = ({ it }: PayStory, e: Effect): number => yearsTaxAt(it, it.working.withholding.taxable) + e.tax

export const stepsReadOut = (s: PayStory, e: Effect): string => {
  const tax = wholeDollars(yearsTaxWith(s, e))
  // Some of a raise isn't taxed, so what's taxed with one isn't said.
  return e.change > 0 ? `With the raise: ${tax} income tax for the year` : `Your ${wholeDollars(s.it.working.withholding.taxable + e.change)} taxed: ${tax} income tax for the year`
}

/** One step, as far as the year's income goes. */
export const stepWords = ({ from, rate, to }: TaxStep, end: number): string => {
  const until = Math.min(to, end)
  return rate === 0 ? `Your first ${wholeDollars(until)}: no income tax` : `${wholeDollars(from)} to ${wholeDollars(until)}: ${inCents(rate)} on each dollar, ${wholeDollars((until - from) * rate)} tax`
}
