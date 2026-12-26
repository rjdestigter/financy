import { Match, Result, Schema } from "effect"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { type Job, jobsIn, mostGross, type Payroll, salaryKnownOn, type SalaryStep } from "./job.ts"
import { looksLikeBonus, replacedRaise, withGross, withStatement } from "./learning.ts"
import { deductionsOf, grossOf, netOf, type PayStatement } from "./pay.ts"

/** Where a job is among them all: the main one is 0. */
export type JobAt = number

/** What's said of a job by hand. Undefined takes away what needn't be there. */
export type JobDetails = { readonly [K in "employer" | "periodsPerYear" | "rrspRate" | "employerRRSPRate"]?: Job[K] }
  & { readonly [K in "ruleID" | "rrspAccountID" | "yearlyRaise" | "raiseMonth"]?: Job[K] | undefined }
/** What the year-end estimate needs beside the pay. */
export type YearEndDetails = { readonly [K in "otherIncome" | "extraRRSP"]?: Cents } & { readonly [K in "rrspRoom" | "rrspRoomYear"]?: Job[K] | undefined }

export type PayrollCommand =
  /** The first one is the main job. */
  | { readonly kind: "addJob"; readonly job: Job }
  /** Its scheduled item stays. The next job takes the place of the main one, with the year-end figures. */
  | { readonly kind: "removeJob"; readonly at: JobAt }
  | { readonly kind: "editJob"; readonly at: JobAt; readonly details: JobDetails }
  | { readonly kind: "setYearEnd"; readonly details: YearEndDetails }
  /** The gross of one pay, for a job that no statement says it of. */
  | { readonly kind: "setGross"; readonly at: JobAt; readonly gross: Cents; readonly today: Day }
  | { readonly kind: "recordRaise"; readonly at: JobAt; readonly raise: SalaryStep }
  | { readonly kind: "removeRaise"; readonly at: JobAt; readonly from: Day }
  /** What the newest statement shows stands, not the raise it came after. */
  | { readonly kind: "forgetReplacedRaise"; readonly at: JobAt }
  | { readonly kind: "fileStatement"; readonly at: JobAt; readonly statement: PayStatement }

export class PayrollRefusal extends Schema.TaggedError<PayrollRefusal>()("PayrollRefusal", {
  reason: Schema.Literals(["unknownJob", "noEmployer", "sharedDeposit", "badFigure", "badRaise", "badStatement", "hasStatements"]),
  message: Schema.String
}) {}
type Decided<A> = Result.Result<A, PayrollRefusal>
const refuse = (reason: PayrollRefusal["reason"], message: string) => Result.fail(new PayrollRefusal({ reason, message }))

/** A pay statement that doesn't add up is refused, with what's wrong. */
export const problemWithStatement = (s: PayStatement): string | undefined => {
  const gross = grossOf(s), net = netOf(s), money = Money.formatMoney
  if (s.items.some((i) => i.kind !== "earning" && i.amount < 0)) return "Only pay can be below zero, when some is taken back."
  if (gross <= 0) return s.items.some((i) => i.kind === "earning" && i.amount < 0)
    ? `Its earnings come to ${money(gross)}, so there's no pay to file. Give its lines with the pay statement they adjust.` : "It has no earnings."
  if (s.net < 0) return `Its net pay is ${money(s.net)}: a pay that takes money back can't be filed. Give its lines with the pay statement they adjust.`
  return net === s.net ? undefined
    : `Its earnings (${money(gross)}) less deductions (${money(deductionsOf(s))}) come to ${money(net)}, not the net pay of ${money(s.net)}. Check each item's kind and amount.`
}

const problemWithRaise = (job: Job, raise: SalaryStep): string | undefined => {
  const known = salaryKnownOn(job), bonus = looksLikeBonus(job, raise)
  if (raise.gross <= 0) return "A raise needs what a pay comes to."
  if (raise.gross > mostGross) return "More than $10,000,000 a pay isn't forecast."
  if (known === undefined) return "Set the gross a pay first."
  if (raise.from <= known) return job.statements.length > 0 ? `Your ${Days.mediumDate(known)} statement says what the pay was then. Pick a later day.` : `The gross is set from ${Days.mediumDate(known)}. Pick a later day.`
  return bonus && `Your ${Days.mediumDate(bonus.payDate)} statement's bonus pay is this much: record it from the day after.`
}

/** The changed fields over the job's own, without what's undefined. */
const edited = <Of extends object>(was: Of, details: Partial<Record<keyof Of, unknown>>): Of =>
  Object.fromEntries(Object.entries({ ...was, ...details }).filter(([, value]) => value !== undefined)) as Of

const isShare = (n: number | undefined): boolean => n === undefined || (n >= 0 && n <= 1)

const problemWithJob = (job: Job, others: ReadonlyArray<Job>): Decided<Job> =>
  job.employer.trim() === "" ? refuse("noEmployer", "Say who pays you.")
    : job.ruleID !== undefined && others.some((o) => o.ruleID === job.ruleID) ? refuse("sharedDeposit", "Another job is deposited by that item already.")
    : job.periodsPerYear < 1 || job.periodsPerYear > 366 ? refuse("badFigure", "A job pays between 1 and 366 times a year.")
    : !isShare(job.rrspRate) || !isShare(job.employerRRSPRate) ? refuse("badFigure", "An RRSP contribution is between 0% and 100% of the pay.")
    : job.raiseMonth !== undefined && (job.raiseMonth < 1 || job.raiseMonth > 12) ? refuse("badFigure", "A raise comes in one of twelve months.")
    : Result.succeed({ ...job, employer: job.employer.trim() })

const payrollOf = ([main, ...others]: ReadonlyArray<Job>): Payroll => main ? { main, ...(others.length > 0 ? { others } : {}) } : {}

/** The figures of the household's year, which the main job keeps. */
const yearEndOf = ({ extraRRSP, otherIncome, rrspRoom, rrspRoomYear }: Job) => ({ extraRRSP, otherIncome, rrspRoom, rrspRoomYear })

export const handle = (payroll: Payroll, command: PayrollCommand): Decided<Payroll> => {
  const jobs = jobsIn(payroll)
  const changing = (at: JobAt, change: (job: Job) => Decided<Job>): Decided<Payroll> => {
    const job = jobs[at]
    return job ? Result.map(change(job), (now) => payrollOf(jobs.with(at, now))) : refuse("unknownJob", "That job isn't there any more.")
  }
  return Match.value(command).pipe(Match.discriminatorsExhaustive("kind")({
    addJob: ({ job }) => Result.map(problemWithJob(job, jobs), (job) => payrollOf([...jobs, job])),
    removeJob: ({ at }): Decided<Payroll> => {
      if (!jobs[at]) return refuse("unknownJob", "That job isn't there any more.")
      const [next, ...others] = jobs.toSpliced(at, 1)
      return Result.succeed(payrollOf(next ? [at === 0 ? edited(next, yearEndOf(jobs[0]!)) : next, ...others] : []))
    },
    editJob: ({ at, details }) => changing(at, (job) =>
      (details.yearlyRaise ?? 0) < 0 ? refuse("badFigure", "A raise each year is zero or more. Record a pay cut with its day instead.") : problemWithJob(edited(job, details), jobs.toSpliced(at, 1))),
    setYearEnd: ({ details }) => changing(0, (job) => {
      const now = edited(job, details)
      return [now.otherIncome, now.extraRRSP, now.rrspRoom ?? 0].some((c) => c < 0) ? refuse("badFigure", "The amount should be zero or more.") : Result.succeed(now)
    }),
    setGross: ({ at, gross, today }) => changing(at, (job) =>
      job.statements.length > 0 ? refuse("hasStatements", "The gross comes from the newest statement.")
        : gross <= 0 || gross > mostGross ? refuse("badFigure", gross <= 0 ? "The gross should be more than zero." : "More than $10,000,000 a pay isn't forecast.")
        : Result.succeed(withGross(job, gross, today))),
    recordRaise: ({ at, raise }) => changing(at, (job) => {
      const problem = problemWithRaise(job, raise)
      return problem === undefined ? Result.succeed({ ...job, salary: [...job.salary.filter((s) => s.from !== raise.from), raise].toSorted((a, b) => a.from - b.from) }) : refuse("badRaise", problem)
    }),
    removeRaise: ({ at, from }) => changing(at, (job) => {
      const known = salaryKnownOn(job)
      return known === undefined || from <= known ? refuse("badRaise", "That isn't a raise you recorded.") : Result.succeed({ ...job, salary: job.salary.filter((s) => s.from !== from) })
    }),
    forgetReplacedRaise: ({ at }) => changing(at, (job) => {
      const raise = replacedRaise(job)?.raise
      return Result.succeed(raise ? { ...job, salary: job.salary.filter((s) => s !== raise) } : job)
    }),
    fileStatement: ({ at, statement }) => changing(at, (job) => {
      const problem = problemWithStatement(statement)
      return problem === undefined ? Result.succeed(withStatement(job, statement)) : refuse("badStatement", problem)
    })
  }))
}
