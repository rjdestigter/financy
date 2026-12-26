import { type Cents, Money } from "../../shared-kernel/index.ts"
import type { Province } from "../calendar/index.ts"
import { incomeTax, inDollars, toCents } from "./income-tax.ts"
import { employmentIn, type Job } from "./job.ts"
import { employerRRSPOf, totalOf } from "./pay.ts"
import { employmentOf, type JobPay } from "./pays.ts"
import { type Contributions, type TaxingProvince, yearTables } from "./tables/index.ts"

/** The year's income tax: what's owed on everything, against what will have been withheld. */
export interface YearEnd {
  readonly year: number
  /** Pay and taxable benefits, from every job. */
  readonly employment: Cents
  readonly otherIncome: Cents
  readonly rrsp: Cents
  /** Enhanced CPP, and CPP2: they come off taxable income. */
  readonly enhanced: Cents
  readonly taxable: Cents
  readonly federal: Cents
  readonly provincial: Cents
  readonly taxedBy: TaxingProvince
  readonly withheld: Cents
  /** What one person pays in the year at most. */
  readonly cpp: Cents
  readonly cpp2: Cents
  readonly ei: Cents
  /** CPP, CPP2 and EI that employers together took past that. It comes back. */
  readonly overpaid: Cents
  /** Money back, or owed when it's below zero. */
  readonly refund: Cents
  readonly fromStatements: number
  readonly workedOut: number
  readonly jobs: number
  readonly isCarriedForward: boolean
}

/** What isn't in any pay. */
export interface OutsidePay {
  readonly income: Cents
  readonly rrsp: Cents
}

interface PaidIn {
  readonly cpp: Cents
  readonly cpp2: Cents
  readonly ei: Cents
}
const capped = (paid: PaidIn, c: Contributions): PaidIn => ({
  cpp: Money.cents(Math.min(paid.cpp, toCents(c.most))),
  cpp2: Money.cents(Math.min(paid.cpp2, toCents(c.secondMost))),
  ei: Money.cents(Math.min(paid.ei, toCents(c.eiMost)))
})
const allOf = ({ cpp, cpp2, ei }: PaidIn): Cents => Money.sum([cpp, cpp2, ei])
const together = (all: ReadonlyArray<PaidIn>): PaidIn =>
  ({ cpp: Money.sum(all.map((p) => p.cpp)), cpp2: Money.sum(all.map((p) => p.cpp2)), ei: Money.sum(all.map((p) => p.ei)) })

/**
 * The year's tax from each job's pays in it. Every employer takes CPP and EI up to the year's most as if it were the only
 * one, so with two, what's over comes back. Undefined for a year without pays.
 */
export const yearEnd = (
  year: number, jobs: ReadonlyArray<{ readonly job: Job; readonly pays: ReadonlyArray<JobPay> }>, home: Province, outside: OutsidePay
): YearEnd | undefined => {
  const paying = jobs.filter(({ pays }) => pays.length > 0), all = paying.flatMap(({ pays }) => pays), pays = all.map((p) => p.pay)
  if (all.length === 0) return undefined
  const sum = (of: (pay: JobPay["pay"]) => Cents): Cents => Money.sum(pays.map(of))

  // Pays worked out before a statement can come to more than its year-to-date says, and no employer takes more than the most.
  const taken = together(paying.map(({ job, pays: its }) => capped(together(its.map(({ pay }) =>
    ({ cpp: totalOf(pay, "cpp"), cpp2: totalOf(pay, "cpp2"), ei: totalOf(pay, "ei") }))), yearTables(year, employmentIn(job, home)).contributions)))
  const places = new Set(paying.map(({ job }) => employmentIn(job, home)))
  const t = yearTables(year, home, places.size === 1 ? [...places][0] : home), c = t.contributions
  const owed = capped(taken, c)

  const employment = sum(employmentOf), rrsp = Money.add(sum((p) => Money.add(totalOf(p, "rrsp"), employerRRSPOf(p))), outside.rrsp)
  const enhanced = Money.add(toCents(inDollars(owed.cpp) * ((c.rate - c.baseRate) / c.rate)), owed.cpp2)
  const taxable = Money.cents(Math.max(0, employment + outside.income - rrsp - enhanced))
  const tax = incomeTax(t, {
    taxable: inDollars(taxable), baseContributions: inDollars(owed.cpp) * (c.baseRate / c.rate), ei: inDollars(owed.ei), employment: inDollars(employment)
  })
  const federal = toCents(tax.federal), provincial = toCents(tax.provincial), withheld = sum((p) => totalOf(p, "incomeTax"))
  const overpaid = Money.subtract(allOf(taken), allOf(owed)), workedOut = all.filter((p) => p.working).length
  return {
    year, employment, otherIncome: outside.income, rrsp, enhanced, taxable, federal, provincial, taxedBy: t.taxedBy, withheld, ...owed, overpaid,
    refund: Money.sum([withheld, overpaid, Money.negate(federal), Money.negate(provincial)]),
    fromStatements: all.length - workedOut, workedOut, jobs: paying.length, isCarriedForward: t.isCarriedForward
  }
}
