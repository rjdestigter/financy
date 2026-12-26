import { type Household, jobsOf } from "../../contexts/household/index.ts"
import { jobsIn, yearEnd, type YearEnd, yearOf } from "../../contexts/payroll/index.ts"
import { type Cents, Days, Money } from "../../shared-kernel/index.ts"
import { paysThrough } from "./job-pays.ts"

/** What a year's tax comes to, on every job's pays and what the household says comes besides. Undefined for a year without pays. */
export const yearsTax = (h: Household, year: number): YearEnd | undefined => {
  const [main] = jobsIn(h.payroll)
  if (!main) return undefined
  const jobs = jobsOf(h).map((job) => ({ job, pays: paysThrough(h, job, Days.day(year, 12, 31)).filter((p) => yearOf(p) === year) }))
  return yearEnd(year, jobs, h.daysOff.province, { income: main.otherIncome, rrsp: main.extraRRSP })
}

/** What's left of the year's RRSP deduction limit after what goes in, below zero when that's too much. Undefined when no limit is known for the year. */
export const roomLeft = (h: Household, year: number): Cents | undefined => {
  const [main] = jobsIn(h.payroll)
  if (main?.rrspRoom === undefined || main.rrspRoomYear !== year) return undefined
  return Money.subtract(main.rrspRoom, yearsTax(h, year)?.rrsp ?? main.extraRRSP)
}
