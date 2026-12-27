import type { Province } from "../../calendar/index.ts"
import type { Day } from "../../../shared-kernel/index.ts"

/*
 * One year's payroll figures as the CRA publishes them (T4127, Payroll Deductions Formulas), in dollars a year. Each year
 * is a file of its own here, so a new year is new data and nothing else.
 */

/** Tax on an income in this bracket, before credits: `rate` × income − `less`. */
export interface Bracket {
  readonly from: number
  readonly rate: number
  /** What the formula calls K: it stands for the lower rates of the brackets below. */
  readonly less: number
}

export const bracketsOf = (from: ReadonlyArray<number>, rates: ReadonlyArray<number>, less: ReadonlyArray<number>): ReadonlyArray<Bracket> => {
  if (from.length !== rates.length || rates.length !== less.length) throw new RangeError("Every bracket needs a start, a rate and a constant.")
  return from.map((start, i) => ({ from: start, rate: rates[i]!, less: less[i]! }))
}

/** The basic personal amount: what's claimed when no form says otherwise. */
export type BasicAmount =
  | { readonly kind: "fixed"; readonly amount: number }
  /** The full amount up to `from` of income, falling evenly to nothing at `to`. */
  | { readonly kind: "phasedOut"; readonly amount: number; readonly from: number; readonly to: number }
  /** The same as the federal one at that income. */
  | { readonly kind: "federal" }

/** A tax reduction for lower incomes. */
export type Reduction =
  /** Up to `amount`, less `rate` of the income above `from`, and none above `to`. */
  | { readonly kind: "lessAsIncomeRises"; readonly amount: number; readonly from: number; readonly to: number; readonly rate: number }
  /** Twice `amount` less the tax, and no more than the tax. */
  | { readonly kind: "twiceLessTax"; readonly amount: number }

/** The income tax of a province or territory. Its credits are at its lowest rate. */
export interface ProvincialTax {
  readonly brackets: ReadonlyArray<Bracket>
  readonly basic: BasicAmount
  /** Alberta's supplemental credit: a quarter of the credits above this much. */
  readonly supplementalFrom?: number
  /** Yukon's own credit for the Canada employment amount. */
  readonly employmentAmount?: number
  /** Ontario's tax on tax: each a rate on the tax over an amount. */
  readonly surtax?: ReadonlyArray<{ readonly over: number; readonly rate: number }>
  readonly hasHealthPremium?: boolean
  readonly reduction?: Reduction
}

/** What's paid into the Canada or the Quebec Pension Plan, and for EI. */
export interface Contributions {
  readonly rate: number
  /** The part of `rate` that earns a tax credit. The rest is the enhanced part, which comes off taxable income. */
  readonly baseRate: number
  readonly most: number
  readonly baseMost: number
  /** CPP2 or QPP2: on the pay between the two ceilings. */
  readonly secondRate: number
  readonly secondMost: number
  readonly eiRate: number
  readonly eiMost: number
}

/** What people 65 or older and pensioners claim on a return. */
export interface SeniorAmounts {
  readonly age: number
  /** The net income the age amount is cut above. */
  readonly cutAbove: number
  readonly pension: number
  /** Saskatchewan's, for everyone 65 or older whatever their income. */
  readonly supplementary?: number
}

/** Quebec has an income tax of its own, which isn't built. */
export type TaxingProvince = Exclude<Province, "QC">

export interface YearTables {
  readonly year: number
  readonly federal: {
    readonly brackets: ReadonlyArray<Bracket>
    /** The basic personal amount falls from the most to the least between the fourth bracket's start and the fifth's. */
    readonly basicMost: number
    readonly basicLeast: number
    /** The Canada employment amount. */
    readonly employmentAmount: number
  }
  /** Pay past this in a year has no more CPP on it, and CPP2 instead (YMPE). */
  readonly ceiling: number
  /** Pay past this has no CPP2 either (YAMPE). */
  readonly secondCeiling: number
  /** What of a year's pay has no CPP on it. */
  readonly exemption: number
  readonly canada: Contributions
  readonly quebec: Contributions
  readonly provinces: Readonly<Record<TaxingProvince, ProvincialTax>>
  readonly seniors: { readonly federal: SeniorAmounts; readonly provinces: Readonly<Record<TaxingProvince, SeniorAmounts>> }
  /**
   * What employers withheld with where that differs from the year's own figures, from a day on. A change announced during
   * the year is withheld at a prorated rate from the first pay in July, so that the whole year comes out right.
   */
  readonly withheld: ReadonlyArray<{ readonly from: Day; readonly provinces: Partial<Record<TaxingProvince, ProvincialTax>> }>
}
