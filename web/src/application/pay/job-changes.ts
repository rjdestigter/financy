import { type Household, jobsOf } from "../../contexts/household/index.ts"
import { type Account } from "../../contexts/ledger/index.ts"
import {
  grossOn, type Job, type JobAt, type JobDetails, type PayrollCommand, raiseMonthOf, raisesOf, regularGross, replacedRaise, salaryKnownOn, type SalaryStep, type YearEndDetails
} from "../../contexts/payroll/index.ts"
import { retireDay } from "../../contexts/retirement/index.ts"
import { scheduleLabel, timesAYear } from "../../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { type Dealing, doing, refuse } from "../dealing.ts"
import { inflationOf } from "../looking-ahead.ts"
import { rescheduled } from "../scheduled.ts"
import { startOf } from "./coming.ts"
import { fullMonth, money, percent } from "./figures.ts"
import { depositOf } from "./job-pays.ts"
import { unusedDeposits } from "./jobs.ts"

/* What can be said of a job by hand, and what each field tells of it. */

const payroll = (h: Household, command: PayrollCommand, says: string): Dealing => doing(h, { domain: "payroll", command }, says)
const isGone = () => refuse("That job isn't there any more.")

/** What an edit did, in a few words. */
const editWords = ({ employer }: Job, details: JobDetails): string =>
  details.employer !== undefined ? `Renamed “${employer}” to “${details.employer.trim()}”.`
    : "yearlyRaise" in details ? (details.yearlyRaise === undefined ? `No raise each year for ${employer}.` : `${employer}'s pay goes up ${percent(details.yearlyRaise)} each year in the forecast.`)
    : "raiseMonth" in details ? `Raises from ${employer} come each ${fullMonth(details.raiseMonth ?? 1)}.`
    : "ruleID" in details ? `Changed what ${employer}'s pay is deposited by.`
    : "rrspAccountID" in details ? (details.rrspAccountID === undefined ? "What comes off your pay into an RRSP isn't counted in the forecast." : "The forecast adds what comes off each pay to your RRSP.")
    : details.periodsPerYear !== undefined ? `${employer} pays ${details.periodsPerYear} times a year.` : `Changed the RRSP from each pay at ${employer}.`

export const editJob = (h: Household, at: JobAt, details: JobDetails): Dealing => {
  const job = jobsOf(h)[at]
  return job ? payroll(h, { kind: "editJob", at, details }, editWords(job, details)) : isGone()
}
export const setGross = (h: Household, at: JobAt, gross: Cents, today: Day): Dealing => payroll(h, { kind: "setGross", at, gross, today }, `Pays are worked out from ${money(gross)} before anything is taken off.`)
export const setYearEnd = (h: Household, details: YearEndDetails): Dealing =>
  payroll(h, { kind: "setYearEnd", details }, "rrspRoom" in details ? "Changed your RRSP deduction limit." : details.otherIncome !== undefined ? "Changed your other income for the year." : "Changed the RRSP contributions on your own.")

export const removeJob = (h: Household, at: JobAt): Dealing => {
  const job = jobsOf(h)[at]
  return job ? payroll(h, { kind: "removeJob", at }, `Removed ${job.employer}. What it's deposited by is still scheduled.`) : isGone()
}
/** A main job with statements stays: everything about the year is worked out from it. */
export const canRemove = (job: Job, at: JobAt): boolean => at > 0 || job.statements.length === 0
export const removalWords = (h: Household, job: Job): string => {
  const deposit = depositOf(h, job), n = job.statements.length
  return [...(deposit ? [`Its deposit item, “${deposit.name}”, stays and goes back to its own amount.`] : []), ...(n > 0 ? [`Its ${n} pay statement${n === 1 ? " is" : "s are"} removed.`] : [])].join(" ")
}

// ── The last day ────────────────────────────────────────────────────────────────────────────────────────────────────

export const lastDayOf = (h: Household, job: Job): Day | undefined => {
  const end = depositOf(h, job)?.schedule.end
  return end?.kind === "on" ? end.day : undefined
}
/** Where an end that's turned on starts out: the main job ends with work, any other in ten years. */
export const usualLastDay = (h: Household, job: Job, at: JobAt, today: Day): Day =>
  at === 0 && h.retirement ? Days.addDays(retireDay(h.retirement), -1) : Days.addMonths(startOf(h, job, today) ?? today, 120)

/** The job's last day is when its deposits end. */
export const setLastDay = (h: Household, at: JobAt, day: Day | undefined, today: Day): Dealing => {
  const job = jobsOf(h)[at], deposit = job && depositOf(h, job)
  if (!job) return isGone()
  if (!deposit) return refuse("Choose what this pay is deposited by first.")
  if (day !== undefined && day < deposit.schedule.start) return refuse(`The job starts on ${Days.mediumDate(deposit.schedule.start)}. Pick a later day.`)
  return rescheduled(h, deposit.id, { ...deposit.schedule, end: day === undefined ? { kind: "never" } : { kind: "on", day } }, today)
}

// ── What the fields say ─────────────────────────────────────────────────────────────────────────────────────────────

const ageOn = (birth: Day, day: Day): number => {
  const b = Days.civil(birth), d = Days.civil(day)
  return d.year - b.year - (d.month < b.month || (d.month === b.month && d.day < b.day) ? 1 : 0)
}

export const grossHint = (h: Household, job: Job, today: Day): string => {
  const starts = startOf(h, job, today)
  return job.statements.length > 0 ? "From your newest statement; a new one updates it."
    : starts !== undefined ? `Before tax, when it starts on ${Days.mediumDate(starts)}. Raises come after that.` : "Before tax, in today's dollars: it grows by the raise each year from now."
}
export const periodsHint = (h: Household, job: Job): string => {
  const schedule = depositOf(h, job)?.schedule, n = schedule && timesAYear(schedule)
  return !schedule || n === undefined || Math.round(n) === job.periodsPerYear ? "Tax is worked out per pay from this." : `Its deposit item is ${scheduleLabel(schedule).toLowerCase()}, ${Math.round(n)} a year.`
}
export const lastDayHint = (h: Household, job: Job, today: Day): string => {
  const starts = startOf(h, job, today), last = lastDayOf(h, job), birth = h.retirement?.birth
  return `${starts === undefined ? "" : `Starts ${Days.mediumDate(starts)} (its deposit item's first date). `}${
    last === undefined ? "None: the pay carries on." : `Pay stops after this day${birth === undefined ? "" : `, at ${ageOn(birth, last)}`}. Other income follows its own dates.`}`
}
export const raiseHint = (h: Household, job: Job, today: Day): string => {
  const month = Days.monthNames[raiseMonthOf(job) - 1]!, last = raisesOf(job).at(-1), starts = startOf(h, job, today)
  if (!job.yearlyRaise) return `None: forecast pays stay at today's amount. Inflation in your plan is ${percent(inflationOf(h))}.`
  if (last) return `From ${month} each year after the raise you've recorded from ${Days.mediumDate(last.from)}; none before it.`
  if (job.statements.length > 0) return `From ${month} each year, on the pay after your last statement. A new statement resets it.`
  return `From ${month} each year, ${starts === undefined ? "from today's gross." : `starting the first one after ${Days.mediumDate(starts)}, when the job starts.`}`
}
export const rrspHint = (job: Job): string =>
  job.rrspRate + job.employerRRSPRate === 0 ? "Nothing comes off this pay into an RRSP."
    : job.rrspAccountID === undefined ? "Not counted: the forecast leaves out what comes off your pay into a group RRSP."
    : `Yours (${percent(job.rrspRate)}) and your employer's (${percent(job.employerRRSPRate)}) of each gross pay, on pay day, until your last day.`

/** Money can go into an RRSP from a pay. */
export const rrspAccounts = (h: Household): ReadonlyArray<Account> => h.ledger.accounts.filter((a) => a.registration === "rrsp" || a.kind === "investment")
/** What a job can be deposited by: its own item, and those no job has. */
export const depositsFor = (h: Household, job: Job): ReadonlyArray<{ readonly id: ScheduledItemId; readonly name: string }> => {
  const own = depositOf(h, job)
  return [...(own ? [own] : []), ...unusedDeposits(h).filter((i) => i !== own)]
}

// ── Raises ──────────────────────────────────────────────────────────────────────────────────────────────────────────

/** "+3%", or "−1.5%". */
export const moreThan = (gross: Cents, before: Cents): string => {
  if (before <= 0) return ""
  const by = gross / before - 1
  return `${by >= 0 ? "+" : "−"}${percent(Math.abs(by), 1)}`
}
export interface RaiseRow extends SalaryStep {
  readonly more: string
}
export const raiseRows = (job: Job): ReadonlyArray<RaiseRow> => raisesOf(job).map((r) => ({ ...r, more: moreThan(r.gross, grossOn(job, Days.addDays(r.from, -1))) }))

/** A new raise starts out on the first of next month, or the day after what's known of the pay. */
export const newRaise = (job: Job, today: Day, gross?: Cents): SalaryStep => {
  const { month, year } = Days.civil(today), next = Days.addMonths(Days.day(year, month, 1), 1), known = salaryKnownOn(job)
  const from = known === undefined ? next : Days.latest(next, Days.addDays(known, 1))
  return { from, gross: gross ?? grossOn(job, from) }
}
export const recordRaise = (h: Household, at: JobAt, raise: SalaryStep): Dealing => {
  const job = jobsOf(h)[at]
  return job ? payroll(h, { kind: "recordRaise", at, raise }, `${job.employer} pays ${money(raise.gross)} before anything is taken off from ${Days.mediumDate(raise.from)}.`) : isGone()
}
export const removeRaise = (h: Household, at: JobAt, from: Day): Dealing => payroll(h, { kind: "removeRaise", at, from }, `Removed the raise from ${Days.mediumDate(from)}.`)
export const forgetRaise = (h: Household, at: JobAt): Dealing => payroll(h, { kind: "forgetReplacedRaise", at }, "Forgot the raise. Coming pays follow your newest statement.")

export const raisesHint = (job: Job): string =>
  salaryKnownOn(job) === undefined
    ? job.statements.length === 0 ? "Set the gross a pay first: a raise is on top of it." : "A statement with regular pay sets the salary first: a raise is on top of it."
    : raisesOf(job).length === 0 ? "A raise coming, or one that started after your newest statement: record it from the day it takes effect."
    : "Pays from each day on get its gross. A statement from that day on takes over from it."

/** Said when the newest statement took over from a raise at another pay, so that the forecast going back is no surprise. */
export const replacedWords = (job: Job): { readonly text: string; readonly gross: Cents } | undefined => {
  const it = replacedRaise(job)
  return it && {
    gross: it.raise.gross,
    text: `Your ${Days.mediumDate(it.statement.payDate)} statement shows ${money(regularGross(it.statement))} a pay, not the ${money(it.raise.gross)} raise you recorded from ${
      Days.mediumDate(it.raise.from)}. Coming pays follow the statement. If the raise is still coming, record it again.`
  }
}
