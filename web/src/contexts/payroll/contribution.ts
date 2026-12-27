import { type Cents, type Day, Money } from "../../shared-kernel/index.ts"
import { inDollars, toCents } from "./income-tax.ts"
import { totalOf } from "./pay.ts"
import { afterPay, type JobPay } from "./pays.ts"
import { newYear, type YearSoFar } from "./withholding.ts"
import { type AmongOthers, takes } from "./years-pays.ts"

/* How one pay's CPP, CPP2 or EI comes about. Figures are dollars as they're worked out; amounts are money. */

export type ContributionKind = "cpp" | "cpp2" | "ei"

/**
 * - `whole`: what counts, at the rate.
 * - `rest`: what was left of the year's most, which this pay reaches.
 * - `done`: the year's most was paid before.
 * - `nothing`: nothing on this pay counts.
 */
export type HowTaken = "whole" | "rest" | "done" | "nothing"

export interface Contribution {
  readonly kind: ContributionKind
  readonly payDate: Day
  readonly how: HowTaken
  readonly amount: Cents
  /** Pay and taxable benefits for CPP, pay and insurable benefits for EI, and what this pay brings the year past the first ceiling for CPP2. */
  readonly on: number
  /** What of it doesn't count: CPP's exemption. */
  readonly less: number
  readonly rate: number
  /** The amount at the rate, before the year's most. */
  readonly uncapped: number
  /** CPP's base part, which earns a credit, and its enhanced part, which comes off taxable income. They add up to the amount. */
  readonly parts: { readonly base: Cents; readonly baseRate: number; readonly enhanced: Cents; readonly enhancedRate: number } | undefined
  readonly most: number
  /** What was left of that before this pay. */
  readonly left: number
  /** Paid earlier in the year, on statements and on pays that are worked out. */
  readonly before: { readonly onStatements: number; readonly workedOut: number }
  /** What the whole year's pays come to. */
  readonly ofYear: number
  /** The day the year's most is reached, if it is. */
  readonly reached: Day | undefined
  /** The day it's taken again or for the first time, where this pay has none. */
  readonly startsOn: Day | undefined
  /** The part of a year's pay it's on, and what of that has none on it. */
  readonly floor: number
  readonly ceiling: number
  readonly yearsExemption: number
  readonly periods: number
  /** The year's pay was past the first ceiling before this one, so CPP2 only pauses. */
  readonly isPastFloor: boolean
}

const nothing = 0.005

export const contribution = ({ after, it, year }: AmongOthers, kind: ContributionKind): Contribution => {
  const { pay, working: { soFar, tables: t, withholding: w } } = it, c = t.contributions, amount = totalOf(pay, kind)
  const of = {
    cpp: { on: w.pensionable, less: w.exemption, rate: c.rate, uncapped: w.cppUncapped, most: c.most, floor: 0, ceiling: t.ceiling },
    cpp2: { on: w.pastCeiling, less: 0, rate: c.secondRate, uncapped: w.pastCeiling * c.secondRate, most: c.secondMost, floor: t.ceiling, ceiling: t.secondCeiling },
    ei: { on: w.insurable, less: 0, rate: c.eiRate, uncapped: w.insurable * c.eiRate, most: c.eiMost, floor: 0, ceiling: c.eiMost / c.eiRate }
  }[kind], left = w.left[kind]
  const how: HowTaken = left < nothing ? "done" : of.uncapped < nothing ? "nothing" : toCents(of.uncapped) > amount ? "rest" : "whole"

  // As payroll counts it: a statement's own figure for the year wins over what came before it.
  const running = (pays: ReadonlyArray<JobPay>): ReadonlyArray<YearSoFar> =>
    pays.reduce<ReadonlyArray<YearSoFar>>((all, p) => [...all, afterPay(all.at(-1) ?? newYear, p.pay)], [])
  const soFarOfYear = running(year).map((y) => inDollars(y[kind])), paid = inDollars(soFar[kind])
  const stated = inDollars(running(year.slice(0, year.indexOf(it)).filter((p) => !p.working)).at(-1)?.[kind] ?? Money.zero)
  const onStatements = Math.min(stated, paid)

  // The last one with any of it, if that comes to the most. After one that only seemed to, more was taken.
  const last = year.findLastIndex((p) => takes(p, kind)), reached = (soFarOfYear[last] ?? 0) >= of.most - nothing ? year[last]?.pay.payDate : undefined
  const base = toCents(how === "whole" ? (of.on - of.less) * c.baseRate : inDollars(amount) * c.baseRate / c.rate)
  return {
    ...of, kind, payDate: pay.payDate, how, amount, left,
    parts: kind === "cpp" && amount > 0 ? { base, baseRate: c.baseRate, enhanced: Money.subtract(amount, base), enhancedRate: c.rate - c.baseRate } : undefined,
    before: { onStatements, workedOut: paid - onStatements }, ofYear: soFarOfYear.at(-1) ?? 0,
    reached, startsOn: amount > 0 ? undefined : after.find((p) => takes(p, kind))?.pay.payDate,
    yearsExemption: kind === "cpp" ? t.exemption : 0, periods: w.periods, isPastFloor: kind === "cpp2" && inDollars(soFar.pensionable) >= t.ceiling
  }
}
