import { Schema } from "effect"
import { AccountId, Cents, Day, Days, Money, ScheduledItemId } from "../../shared-kernel/index.ts"
import type { Province } from "../calendar/index.ts"
import { hasQPIP, isOnlyOneTime, PayStatement, regularGross } from "./pay.ts"

const opt = Schema.optionalKey

/** Gross for one pay, from a day on. */
export const SalaryStep = Schema.Struct({ from: Day, gross: Cents })
export type SalaryStep = typeof SalaryStep.Type

export const Job = Schema.Struct({
  employer: Schema.String,
  periodsPerYear: Schema.Int,
  salary: Schema.Array(SalaryStep),
  /** Shares of the gross. */
  rrspRate: Schema.Finite,
  employerRRSPRate: Schema.Finite,
  statements: Schema.Array(PayStatement),
  otherIncome: Cents,
  extraRRSP: Cents,
  /** The scheduled item its pay is deposited by. */
  ruleID: opt(ScheduledItemId),
  rrspRoom: opt(Cents),
  rrspRoomYear: opt(Schema.Int),
  /** Where the RRSP contributions from each pay go, yours and the employer's. */
  rrspAccountID: opt(AccountId),
  /** The raise expected each year: 0.025 for 2.5%. */
  yearlyRaise: opt(Schema.Finite),
  raiseMonth: opt(Schema.Int)
})
export type Job = typeof Job.Type

/** The main job holds the year-end figures: other income, RRSP outside payroll, RRSP room. */
export const Payroll = Schema.Struct({ main: opt(Job), others: opt(Schema.Array(Job)) })
export type Payroll = typeof Payroll.Type

/** Every job, the main one first. */
export const jobsIn = ({ main, others = [] }: Payroll): ReadonlyArray<Job> => main ? [main, ...others] : others

/** Where a job's tax is withheld: in Quebec when its statements say so, else where the household is. */
export const employmentIn = (job: Job, home: Province): Province => job.statements.some(hasQPIP) ? "QC" : home

// ── Which statement is a payday's ───────────────────────────────────────────────────────────────────────────────────

/** How far a statement's day can be from its payday or its deposit, when a weekend or holiday moves one of them. */
export const nearDays = 4
export const isNear = (statement: PayStatement, day: Day): boolean => Math.abs(Days.daysBetween(statement.payDate, day)) <= nearDays

const nearest = (statements: ReadonlyArray<PayStatement>, day: Day): PayStatement | undefined =>
  statements.filter((s) => isNear(s, day)).toSorted((a, b) => Math.abs(a.payDate - day) - Math.abs(b.payDate - day))[0]

export const statementNear = (job: Job, day: Day): PayStatement | undefined => nearest(job.statements, day)
/** The statement of a payday. One with only a bonus or back pay never is: the day's regular pay is still to come. */
export const paydayStatement = (job: Job, day: Day, taken: ReadonlySet<PayStatement> = new Set()): PayStatement | undefined =>
  nearest(job.statements.filter((s) => !taken.has(s) && !isOnlyOneTime(s)), day)

// ── Salary ──────────────────────────────────────────────────────────────────────────────────────────────────────────

/** The most a raise can make a pay, set by hand or each year: $10 million. It keeps decades of raises within whole cents. */
export const mostGross: Cents = Money.cents(1_000_000_000)

const byDay = (a: SalaryStep, b: SalaryStep): number => a.from - b.from
export const inOrder = (salary: ReadonlyArray<SalaryStep>): ReadonlyArray<SalaryStep> => salary.toSorted(byDay)

const stepOn = (job: Job, day: Day): SalaryStep | undefined => {
  const steps = inOrder(job.salary)
  return steps.findLast((s) => s.from <= day) ?? steps[0]
}
export const grossOn = (job: Job, day: Day): Cents => stepOn(job, day)?.gross ?? Money.zero

/** Days with regular pay on a statement, oldest first. */
export const regularPaydays = (job: Job): ReadonlyArray<Day> =>
  job.statements.filter((s) => regularGross(s) > 0).map((s) => s.payDate).toSorted((a, b) => a - b)

/** Where what's known of the salary ends: the newest statement with regular pay, else the first gross that was set. */
export const salaryKnownOn = (job: Job, paydays: ReadonlyArray<Day> = regularPaydays(job)): Day | undefined => paydays.at(-1) ?? inOrder(job.salary)[0]?.from

/** Raises that were recorded for after what's known of the salary, oldest first. */
export const raisesOf = (job: Job): ReadonlyArray<SalaryStep> => {
  const known = salaryKnownOn(job)
  return known === undefined ? [] : inOrder(job.salary).filter((s) => s.from > known)
}

/** January when no month is set. */
export const raiseMonthOf = (job: Job): number => Math.min(Math.max(job.raiseMonth ?? 1, 1), 12)

/** A gross after `times` raises, stopped at the most a pay can be. */
export const raisedBy = (gross: Cents, raise: number, times: number): Cents => {
  const most = Math.max(gross, mostGross), grown = gross * Math.pow(Math.max(1 + raise, 0), times)
  return Money.cents(Number.isNaN(grown) ? 0 : grown < most ? Math.round(Math.max(grown, 0)) : most)
}

/** What a coming pay's gross comes to, and why. */
export interface ExpectedSalary {
  readonly gross: Cents
  /** Before yearly raises, and the day it's from. */
  readonly base: Cents
  readonly from: Day | undefined
  /** How many yearly raises are in it. */
  readonly raises: number
}

/**
 * The salary on a coming payday, with the raise expected each year. Raises count from the newest of the day the salary was
 * set, the job's start, and the newest statement by then: one that shows the same pay after a raise month says it didn't
 * come. Until a raise that was recorded, pays stay as they are, for it takes the place of the yearly ones.
 */
export const expectedSalary = (job: Job, day: Day, startsOn: Day, paydays: ReadonlyArray<Day> = regularPaydays(job)): ExpectedSalary => {
  const step = stepOn(job, day), base = step?.gross ?? Money.zero, asSet: ExpectedSalary = { gross: base, base, from: step?.from, raises: 0 }
  const known = salaryKnownOn(job, paydays), raise = job.yearlyRaise ?? 0
  if (raise === 0 || (known !== undefined && job.salary.some((s) => s.from > day && s.from > known))) return asSet
  const start = step?.from ?? day
  const from = Days.latest(Days.latest(start, startsOn), paydays.findLast((d) => d <= day) ?? start)
  const month = raiseMonthOf(job), first = Days.civil(from).year, last = Days.civil(day).year
  const raises = Array.from({ length: Math.max(0, last - first) + 1 }, (_, i) => Days.day(first + i, month, 1)).filter((r) => r > from && r <= day).length
  return raises === 0 ? asSet : { ...asSet, gross: raisedBy(base, raise, raises), raises }
}

/** The first day a yearly raise lands after a day, or after the job starts when that's later. */
export const nextYearlyRaise = (job: Job, after: Day, startsOn: Day): Day => {
  const from = Days.latest(after, startsOn), first = Days.day(Days.civil(from).year, raiseMonthOf(job), 1)
  return first > from ? first : Days.addMonths(first, 12)
}

/** The payroll without an account that isn't there any more, where contributions went. */
export const withoutRrspAccount = ({ main, others }: Payroll, account: AccountId): Payroll => {
  const without = ({ rrspAccountID, ...job }: Job): Job => ({ ...job, ...(rrspAccountID === undefined || rrspAccountID === account ? {} : { rrspAccountID }) })
  return { ...(main && { main: without(main) }), ...(others && { others: others.map(without) }) }
}
