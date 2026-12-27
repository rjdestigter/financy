import type { Province } from "../calendar/index.ts"

/*
 * What the government adds for seniors with little income: GIS, and what a province pays beside it. A month, in dollars of
 * today, and none of it taxed. Each goes by the year before's income: what's taxed less OAS, and less part of any pay.
 */

/** Who of a household gets OAS: someone on their own, both of a couple, or one of them. */
export type Pensioners = "single" | "both" | "one"

/** From October to December 2026: a base that falls by half of the income, and a top-up that falls by a quarter past an income a year. */
const rates = {
  single: { base: 962.49, topUp: 176.41, from: 2_000, months: 12 },
  one: { base: 962.49, topUp: 176.41, from: 4_000, months: 24 },
  both: { base: 635.57, topUp: 49.99, from: 4_000, months: 24 }
} as const
/** A month of full OAS. Half of it comes off a couple's income when only one of them gets it. */
const fullOas = 762.5

/** The law's "monthly base income" for each of them, from a year's income together. */
const monthlyIncome = (income: number, who: Pensioners): number =>
  Math.max(0, Math.max(0, income) / rates[who].months - (who === "one" ? fullOas / 2 : 0))

/** GIS a month, for each who gets OAS. */
export const gis = (income: number, who: Pensioners): number => {
  const { base, from, months, topUp } = rates[who]
  return Math.max(0, base - monthlyIncome(income, who) / 2) + Math.max(0, topUp - Math.max(0, income - from) / months / 4)
}

/** The part of someone's pay in a year that isn't counted: the first $5,000, and half of the next $10,000. */
export const payLeftOut = (pay: number): number => Math.min(5_000, Math.max(0, pay)) + Math.min(5_000, Math.max(0, pay - 5_000) / 2)
/** Alberta leaves out less of it. */
export const payLeftOutInAlberta = (pay: number): number => Math.min(3_600, Math.max(0, pay))

export interface Supplement {
  readonly name: string
  readonly monthly: number
}
export interface SupplementFor {
  readonly province: Province
  readonly who: Pensioners
  readonly income: number
  /** With what Alberta leaves out of pay instead. */
  readonly incomeInAlberta: number
  readonly gis: number
}

/** Saskatchewan's falls in a straight line, from the most to nothing at an income. */
const saskatchewan = { single: { most: 360, none: 4_560 }, both: { most: 325, none: 7_440 }, one: { most: 360, none: 11_808 } } as const

/** What a province pays each of them. Undefined where none is known: most provinces', and Alberta's with a partner who has no OAS yet, whose rates aren't published. */
export const provincialSupplement = ({ gis, income, incomeInAlberta, province, who }: SupplementFor): Supplement | undefined => {
  switch (province) {
    case "AB": {
      const counted = Math.max(0, incomeInAlberta)
      return who === "one" ? undefined
        : { name: "Alberta Seniors Benefit", monthly: Math.max(0, who === "single" ? 3_946 - 0.1714 * counted : (5_918 - 0.1717 * counted) / 2) / 12 }
    }
    case "ON": return gis > 0 ? { name: "Ontario GAINS", monthly: Math.max(0, 92 - monthlyIncome(income, who) / 4) } : undefined
    case "SK": {
      const { most, none } = saskatchewan[who]
      return gis > 0 ? { name: "Saskatchewan Seniors Income Plan", monthly: most * Math.max(0, 1 - Math.max(0, income) / none) } : undefined
    }
    default: return undefined
  }
}
