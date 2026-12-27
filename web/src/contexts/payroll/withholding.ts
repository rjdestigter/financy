import { type Cents, Money } from "../../shared-kernel/index.ts"
import { incomeTax, inDollars, toCents } from "./income-tax.ts"
import { benefitsOf, employerRRSPOf, grossOf, insurableBenefitsOf, type Pay, totalOf } from "./pay.ts"
import type { PayTables } from "./tables/index.ts"

/** What a job has taken and paid so far in a calendar year. */
export interface YearSoFar {
  readonly cpp: Cents
  readonly cpp2: Cents
  readonly ei: Cents
  /** Pay and taxable benefits: what CPP is on. */
  readonly pensionable: Cents
}
export const newYear: YearSoFar = { cpp: Money.zero, cpp2: Money.zero, ei: Money.zero, pensionable: Money.zero }

/** What one pay's income tax, CPP and EI are worked out on. */
export interface TaxedPay {
  readonly gross: Cents
  /** Taxable benefits: taxed, but not paid in cash. */
  readonly benefits: Cents
  /** The part of the benefits EI is on. */
  readonly insurableBenefits: Cents
  /** RRSP contributions, the employer's too. They come off taxable income. */
  readonly rrsp: Cents
}

export const taxedPart = (pay: Pick<Pay, "items">): TaxedPay =>
  ({ gross: grossOf(pay), benefits: benefitsOf(pay), insurableBenefits: insurableBenefitsOf(pay), rrsp: Money.add(totalOf(pay, "rrsp"), employerRRSPOf(pay)) })

/**
 * Income tax, CPP, CPP2 and EI on one pay, and the figures on the way there, which explain it. The amounts are money; the
 * figures are dollars, not rounded.
 */
export interface Withholding {
  readonly incomeTax: Cents
  readonly cpp: Cents
  readonly cpp2: Cents
  readonly ei: Cents
  readonly periods: number
  readonly pensionable: number
  readonly insurable: number
  readonly rrsp: number
  /** What of a pay has no CPP on it. */
  readonly exemption: number
  /** CPP at its rate, before the year's most. */
  readonly cppUncapped: number
  /** What was left of the year's most before this pay. */
  readonly left: { readonly cpp: number; readonly cpp2: number; readonly ei: number }
  /** What this pay brings the year past the first ceiling: what CPP2 is on. */
  readonly pastCeiling: number
  /** The enhanced part of CPP, and CPP2. They come off taxable income. */
  readonly enhanced: number
  /** A year's taxable income, if every pay were like this one. */
  readonly taxable: number
  /** The year's contributions that earn a credit. */
  readonly credits: { readonly base: number; readonly ei: number }
  /** The year's tax on `taxable`, cut down to the cent. */
  readonly federal: number
  readonly provincial: number
}

const cutToCent = (dollars: number): number => Math.floor(dollars * 100) / 100

/** What an employer takes off one pay, the way payroll works it out (T4127, option 1). */
export const withhold = (pay: TaxedPay, soFar: YearSoFar, periods: number, t: PayTables): Withholding => {
  const c = t.contributions, exemption = t.exemption / periods
  const pensionable = inDollars(Money.add(pay.gross, pay.benefits)), insurable = inDollars(Money.add(pay.gross, pay.insurableBenefits)), rrsp = inDollars(pay.rrsp)
  const paid = { cpp: inDollars(soFar.cpp), cpp2: inDollars(soFar.cpp2), ei: inDollars(soFar.ei), pensionable: inDollars(soFar.pensionable) }
  const left = { cpp: Math.max(0, c.most - paid.cpp), cpp2: Math.max(0, c.secondMost - paid.cpp2), ei: Math.max(0, c.eiMost - paid.ei) }

  const cppUncapped = Math.max(0, c.rate * (pensionable - exemption))
  const pastCeiling = Math.max(0, paid.pensionable + pensionable - Math.max(paid.pensionable, t.ceiling))
  const cpp = toCents(Math.min(left.cpp, cppUncapped)), cpp2 = toCents(Math.min(left.cpp2, pastCeiling * c.secondRate))
  const ei = toCents(Math.max(0, Math.min(left.ei, c.eiRate * insurable)))

  const enhanced = inDollars(cpp) * ((c.rate - c.baseRate) / c.rate) + inDollars(cpp2)
  const taxable = periods * (pensionable - rrsp - enhanced)
  // The credits are on the whole year's contributions, so they hold once the most is paid.
  const base = Math.min(Math.max(periods * inDollars(cpp), paid.cpp + inDollars(cpp)) * (c.baseRate / c.rate), c.baseMost)
  const eiOfYear = Math.min(Math.max(periods * inDollars(ei), paid.ei + inDollars(ei)), c.eiMost)
  const tax = incomeTax(t, { taxable, baseContributions: base, ei: eiOfYear, employment: taxable })
  const federal = cutToCent(tax.federal), provincial = cutToCent(tax.provincial)
  return {
    // Each part is rounded on its own, which is what statements have more often than the total rounded.
    incomeTax: Money.add(toCents(federal / periods), toCents(provincial / periods)), cpp, cpp2, ei,
    periods, pensionable, insurable, rrsp, exemption, cppUncapped, left, pastCeiling, enhanced, taxable,
    credits: { base, ei: eiOfYear }, federal, provincial
  }
}
