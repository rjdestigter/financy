import { type Household, jobsOf } from "../../contexts/household/index.ts"
import { type TaxFigures, taxFiguresOf } from "../../contexts/investments/index.ts"
import { jobsIn, yearEnd, type YearEnd, yearOf } from "../../contexts/payroll/index.ts"
import { type Cents, Days, Money } from "../../shared-kernel/index.ts"
import { paysThrough } from "./job-pays.ts"

/** What Wealthsimple's activity comes to for a year's tax. Undefined when it isn't connected, or didn't cover the year. */
export const heldFigures = (h: Household, year: number): TaxFigures | undefined => taxFiguresOf(h.investments.wealthsimple, year)
/** What was put into RRSPs outside pay: said by hand, and at Wealthsimple. */
const rrspOutsidePay = (h: Household, year: number): Cents => Money.add(jobsIn(h.payroll)[0]?.extraRRSP ?? Money.zero, heldFigures(h, year)?.rrspContributions ?? Money.zero)

/** What a year's tax comes to, on every job's pays and what comes besides: as the household says, and at Wealthsimple. Undefined for a year without pays. */
export const yearsTax = (h: Household, year: number): YearEnd | undefined => {
  const [main] = jobsIn(h.payroll)
  if (!main) return undefined
  const held = heldFigures(h, year)
  const jobs = jobsOf(h).map((job) => ({ job, pays: paysThrough(h, job, Days.day(year, 12, 31)).filter((p) => yearOf(p) === year) }))
  return yearEnd(year, jobs, h.daysOff.province, {
    income: Money.sum([main.otherIncome, held?.interest ?? Money.zero, held?.dividends ?? Money.zero]), rrsp: rrspOutsidePay(h, year)
  })
}

/** What the year takes of the RRSP room: all that lowers its tax, or without any pay in it what's known to have been put in. */
export const rrspUsed = (h: Household, year: number): Cents => yearsTax(h, year)?.rrsp ?? heldFigures(h, year)?.rrspContributions ?? Money.zero
/** What's left of the year's RRSP deduction limit after what goes in, below zero when that's too much. Undefined when no limit is known for the year. */
export const roomLeft = (h: Household, year: number): Cents | undefined => {
  const [main] = jobsIn(h.payroll)
  if (main?.rrspRoom === undefined || main.rrspRoomYear !== year) return undefined
  return Money.subtract(main.rrspRoom, rrspUsed(h, year))
}
