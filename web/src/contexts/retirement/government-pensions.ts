/*
 * CPP and OAS, a year in dollars. Formulas run in dollars, as the government's do, and only become money at the end.
 */

const held = (n: number, least: number, most: number): number => Math.min(Math.max(n, least), most)

/** CPP started at an age from 60 to 70, given what it is at 65: 0.6% less for each month before, 0.7% more for each after. */
export const cppFrom = (at65: number, start: number): number => {
  const months = (held(start, 60, 70) - 65) * 12
  return at65 * (1 + (months < 0 ? 0.006 : 0.007) * months)
}

/** What a statement from Service Canada says, a year. */
export interface CppStatement {
  readonly at60: number
  readonly at65: number
  readonly at70: number
}
/** With all three of a statement's figures, what lies between them is on a straight line. */
export const cppByStatement = ({ at60, at65, at70 }: CppStatement, start: number): number => {
  const age = held(start, 60, 70)
  return age <= 65 ? at60 + (at65 - at60) * (age - 60) / 5 : at65 + (at70 - at65) * (age - 65) / 5
}

/** Years of pay that make for all of CPP: 47, less the 17% with the lowest pay. */
const yearsForAll = 39

export interface CppEstimate {
  /** How much of the most that counts someone's pay came to over a career, at most 1. */
  readonly payShare: number
  /** Years paid in, of the ones that count. */
  readonly years: number
  readonly at65: number
}
/** CPP at 65 worked out from today's pay, when no statement says. */
export const cppEstimate = ({ careerPayShare, careerStart, gross, most, mostPensionable, start, stopWorking }: {
  /** A year. */
  readonly gross: number
  /** The most pay that counts in a year. */
  readonly mostPensionable: number
  /** The most CPP there is at 65. */
  readonly most: number
  readonly careerStart: number
  readonly careerPayShare: number
  readonly stopWorking: number
  readonly start: number
}): CppEstimate => {
  const payShare = Math.min(gross * careerPayShare / mostPensionable, 1), years = Math.min(Math.max(0, Math.min(stopWorking, start, 65) - careerStart), yearsForAll)
  return { payShare, years, at65: most * payShare * (years / yearsForAll) }
}

/** OAS at an age, started from 65 to 70: a 40th for each year in Canada, 0.6% more for each month after 65, and 10% more from 75. */
export const oasAt = (age: number, { full, start, yearsInCanada }: { readonly full: number; readonly start: number; readonly yearsInCanada: number }): number => {
  const from = held(start, 65, 70)
  return age < from ? 0 : full * held(yearsInCanada, 0, 40) / 40 * (1 + 0.006 * (from - 65) * 12) * (age >= 75 ? 1.1 : 1)
}
/** What's paid back of a year's OAS: 15% of income above the threshold, and never more than all of it. */
export const oasPaidBack = (income: number, oas: number, threshold: number): number => Math.min(oas, Math.max(0, income - threshold) * 0.15)
