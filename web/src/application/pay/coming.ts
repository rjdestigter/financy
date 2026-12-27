import { type Household, jobsOf } from "../../contexts/household/index.ts"
import { deductionsOf, grossOf, grossOn, type Job, type Pay, type PayAhead, totalOf } from "../../contexts/payroll/index.ts"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { relativeDay } from "../relative-day.ts"
import { noteBeside } from "./changes.ts"
import { money, percent, wholeMoney } from "./figures.ts"
import { depositOf, paysThrough } from "./job-pays.ts"
import { yearsTax } from "./year-tax.ts"

/* What the Pay screen shows of a job: its figures, and the pays still to come. */

export interface ComingPay {
  readonly payday: Day
  readonly turn: number
  readonly pay: Pay
  /** What changes from the one before. */
  readonly note: string | undefined
}

/** How many are listed before the rest of the year is asked for. */
export const listedAtFirst = 10

/** The day a job starts, when that's still to come. */
export const startOf = (h: Household, job: Job, today: Day): Day | undefined => {
  const start = depositOf(h, job)?.schedule.start
  return start !== undefined && start > today && job.statements.length === 0 ? start : undefined
}

/** The pays from today on, through a whole year: the next one at least, and far enough to see how the year after starts. */
export const comingPays = (h: Household, job: Job, today: Day): ReadonlyArray<ComingPay> => {
  const from = Days.latest(today, depositOf(h, job)?.schedule.start ?? today), yearOf = (d: Day): number => Days.civil(d).year
  const through = Days.day(Math.max(yearOf(Days.addMonths(from, 14)), yearOf(today) + 1), 12, 31)
  const ahead = paysThrough(h, job, through).filter((p): p is PayAhead => p.working !== undefined && p.payday !== undefined && p.pay.payDate >= today && p.pay.payDate <= through)
  const newest = job.statements.filter((s) => yearOf(s.payDate) === yearOf(today)).toSorted((a, b) => b.payDate - a.payDate)[0]
  return ahead.map((p, i) => ({ payday: p.payday, turn: p.turn, pay: p.pay, note: noteBeside(i === 0 ? newest : ahead[i - 1]!.pay, p) }))
}

/** The first ones, and how many more there are in the last one's year. */
export const listedOf = (coming: ReadonlyArray<ComingPay>, all: boolean): { readonly shown: ReadonlyArray<ComingPay>; readonly more: number; readonly year: number | undefined } => {
  const first = coming.slice(0, listedAtFirst), last = first.at(-1), year = last && Days.civil(last.pay.payDate).year
  const rest = coming.slice(listedAtFirst).filter((p) => Days.civil(p.pay.payDate).year === year)
  return { shown: all ? [...first, ...rest] : first, more: rest.length, year }
}

/** What comes off a pay, as its row has it. */
export const columnsOf = (pay: Pay) => {
  const incomeTax = totalOf(pay, "incomeTax"), pension = totalOf(pay, "cpp", "cpp2"), insurance = totalOf(pay, "ei", "qpip")
  return { gross: grossOf(pay), incomeTax, pension, insurance, other: Money.subtract(deductionsOf(pay), Money.sum([incomeTax, pension, insurance])), net: pay.net }
}

export interface Figure {
  readonly label: string
  readonly value: string
  readonly note: string
  readonly tone?: "in" | "warn"
}

/** Under the employer's name. */
export const jobWords = (h: Household, job: Job): string => {
  const deposit = depositOf(h, job)
  return [
    deposit ? `Deposited by “${deposit.name}”` : "Deposited by no scheduled item", `${job.periodsPerYear} pays a year`,
    ...(job.rrspRate + job.employerRRSPRate > 0 ? [`RRSP ${percent(job.rrspRate)} matched ${percent(job.employerRRSPRate)}`] : []),
    ...(job.statements.length === 0 ? ["worked out from gross pay"] : [])
  ].join(" · ")
}

/** The figures at the top. */
export const jobFigures = (h: Household, job: Job, coming: ReadonlyArray<ComingPay>, today: Day): ReadonlyArray<Figure> => {
  const [next] = coming, { year } = Days.civil(today), gross: Cents = next ? grossOf(next.pay) : grossOn(job, today), starts = startOf(h, job, today)
  const paid = job.statements.filter((s) => Days.civil(s.payDate).year === year), tax = starts === undefined ? yearsTax(h, year) : undefined
  return [
    ...(next ? [{ label: next.pay.payDate > Days.addMonths(today, 2) ? "First pay" : "Next pay", value: money(next.pay.net), note: Days.mediumDate(next.pay.payDate) }] : []),
    ...(gross > 0 ? [{ label: "Gross a pay", value: money(gross), note: `${wholeMoney(Money.cents(gross * job.periodsPerYear))} a year` }] : []),
    ...(paid.length > 0 ? [{ label: `Deposited in ${year}`, value: wholeMoney(Money.sum(paid.map((s) => s.net))), note: `${paid.length} statement${paid.length === 1 ? "" : "s"}` }] : []),
    ...(starts !== undefined ? [{ label: "Starts", value: Days.mediumDate(starts), note: relativeDay(starts, today) }] : []),
    ...(tax ? [{
      label: `${year} ${tax.refund >= 0 ? "refund" : "owing"}, estimated`, value: wholeMoney(Money.cents(Math.abs(tax.refund))),
      note: jobsOf(h).length > 1 ? "All your jobs; see below" : "See the estimate below", tone: tax.refund >= 0 ? "in" as const : "warn" as const
    }] : [])
  ]
}
