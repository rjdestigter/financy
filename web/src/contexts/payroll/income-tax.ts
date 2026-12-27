import { type Cents, Money } from "../../shared-kernel/index.ts"
import type { Bracket, PayTables, ProvincialTax, SeniorAmounts } from "./tables/index.ts"

/*
 * Income tax on a year, by the CRA's formula (T4127, option 1). Tax is worked out in dollars, as its tables are, and only
 * becomes money at the end.
 */

/**
 * Dollars to cents, half a cent up. It's moved on first by far less than any real part of a cent, so that a half cent the
 * computer holds as just under one still goes up: 1.63% of $1,250 is $20.375, held as $20.374999….
 */
export const toCents = (dollars: number): Cents => {
  const x = Math.abs(dollars * 100)
  return Money.cents(Math.sign(dollars) * Math.round(x + Math.max(1e-9, x * 1e-12)))
}
export const inDollars = (c: Cents): number => c / 100

export interface YearsIncome {
  readonly taxable: number
  /** The base part of the year's CPP or QPP, which earns a credit. */
  readonly baseContributions: number
  readonly ei: number
  /** Income from work, for the Canada employment amount. */
  readonly employment: number
  /** Amounts claimed beside the basic personal one: for age and for a pension. */
  readonly claims?: { readonly federal: number; readonly provincial: number }
}

export interface IncomeTax {
  readonly federal: number
  readonly provincial: number
}

/** The bracket an income is in. One exactly on a threshold is in the higher. */
export const bracketAt = (brackets: ReadonlyArray<Bracket>, income: number): Bracket => brackets.findLast((b) => income >= b.from) ?? brackets[0]!

/** Tax on the brackets alone, before credits. */
export const onBrackets = (brackets: ReadonlyArray<Bracket>, income: number): number => {
  const { less, rate } = bracketAt(brackets, income)
  return rate * income - less
}
const lowestRate = (brackets: ReadonlyArray<Bracket>): number => brackets[0]!.rate

/** The federal basic personal amount, which falls as income goes from the fourth bracket's start to the fifth's. */
export const federalBasicAmount = ({ basicLeast, basicMost, brackets }: PayTables["federal"], income: number): number => {
  const low = brackets[3]!.from, high = brackets[4]!.from
  return income <= low ? basicMost : basicMost - (basicMost - basicLeast) * Math.min(1, (income - low) / (high - low))
}

/** A province's basic personal amount at an income, given the federal one there. */
export const provincialBasicAmount = ({ basic }: ProvincialTax, income: number, federal: number): number => {
  switch (basic.kind) {
    case "fixed": return basic.amount
    case "federal": return federal
    case "phasedOut":
      if (income <= basic.from) return basic.amount
      if (income >= basic.to) return 0
      return Math.round((basic.amount - (income - basic.from) * (basic.amount / (basic.to - basic.from))) * 100) / 100
  }
}

const healthPremiumSteps = [
  { upTo: 20_000, from: 0, start: 0, most: 0, rate: 0 },
  { upTo: 36_000, from: 20_000, start: 0, most: 300, rate: 0.06 },
  { upTo: 48_000, from: 36_000, start: 300, most: 450, rate: 0.06 },
  { upTo: 72_000, from: 48_000, start: 450, most: 600, rate: 0.25 },
  { upTo: 200_000, from: 72_000, start: 600, most: 750, rate: 0.25 },
  { upTo: Infinity, from: 200_000, start: 750, most: 900, rate: 0.25 }
] as const

/** The Ontario Health Premium on a year's taxable income. */
const healthPremium = (income: number): number => {
  const step = healthPremiumSteps.find((s) => income <= s.upTo) ?? healthPremiumSteps[0]
  return Math.min(step.most, step.start + step.rate * (income - step.from))
}

/** What a reduction takes off, given the tax and the surtax on it. */
const reducedBy = ({ reduction: r }: ProvincialTax, income: number, tax: number, surtax: number): number => {
  if (!r) return 0
  return r.kind === "twiceLessTax" ? Math.max(0, Math.min(tax + surtax, 2 * r.amount - (tax + surtax)))
    : income > r.to ? 0 : Math.min(tax, Math.max(0, r.amount - Math.max(0, income - r.from) * r.rate))
}

const credited = (t: PayTables, { baseContributions, ei }: YearsIncome): number =>
  Math.min(baseContributions, t.contributions.baseMost) + Math.min(ei, t.contributions.eiMost)
const employmentCredit = (rate: number, employment: number, amount: number): number => Math.min(rate * Math.max(employment, 0), rate * amount)

const provincialTax = (t: PayTables, income: YearsIncome): number => {
  const p = t.provincial, { taxable } = income, rate = lowestRate(p.brackets)
  const basic = rate * (provincialBasicAmount(p, taxable, federalBasicAmount(t.federal, taxable)) + (income.claims?.provincial ?? 0))
  const contributions = rate * credited(t, income)
  const employment = p.employmentAmount === undefined ? 0 : employmentCredit(rate, income.employment, p.employmentAmount)
  const supplemental = p.supplementalFrom === undefined ? 0 : Math.max(0, (basic + contributions - p.supplementalFrom) * 0.25)
  const tax = Math.max(0, onBrackets(p.brackets, taxable) - basic - contributions - employment - supplemental)
  const surtax = (p.surtax ?? []).reduce((all, s) => all + s.rate * Math.max(0, tax - s.over), 0)
  const premium = p.hasHealthPremium ? healthPremium(taxable) : 0
  return Math.max(0, tax + surtax + premium - reducedBy(p, taxable, tax, surtax))
}

/** Federal and provincial tax on a year's taxable income, after credits. */
export const incomeTax = (t: PayTables, income: YearsIncome): IncomeTax => {
  const { brackets, employmentAmount } = t.federal, rate = lowestRate(brackets)
  const basic = rate * (federalBasicAmount(t.federal, income.taxable) + (income.claims?.federal ?? 0))
  const credits = basic + rate * credited(t, income) + employmentCredit(rate, income.employment, employmentAmount)
  return { federal: Math.max(0, onBrackets(brackets, income.taxable) - credits), provincial: provincialTax(t, income) }
}

/** What someone claims for their age and for a pension, with their age on December 31. */
export const seniorsClaim = (a: SeniorAmounts, { age, income, pension }: { readonly age: number; readonly income: number; readonly pension: number }): number =>
  (age < 65 ? 0 : Math.max(0, a.age - 0.15 * Math.max(0, income - a.cutAbove)) + (a.supplementary ?? 0)) + Math.min(Math.max(pension, 0), a.pension)

/** Tax on a year without work, as a return has it: with the amounts for age and for a pension. */
export const taxWithoutWork = (t: PayTables, of: { readonly age: number; readonly income: number; readonly pension: number }): IncomeTax =>
  of.income <= 0 ? { federal: 0, provincial: 0 } : incomeTax(t, {
    taxable: of.income, baseContributions: 0, ei: 0, employment: 0,
    claims: { federal: seniorsClaim(t.seniors.federal, of), provincial: seniorsClaim(t.seniors.provinces[t.taxedBy], of) }
  })
