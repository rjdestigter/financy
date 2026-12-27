import { Result } from "effect"
import { change, type Household, jobsOf } from "../../../contexts/household/index.ts"
import { grossOn, type Job, type JobAt, looksLikeBonus, mostGross, perPay, raisedShare, raiseMonthOf, raisesOf, nextYearlyRaise, salaryKnownOn } from "../../../contexts/payroll/index.ts"
import { type Cents, type Day, Days, Money, nameKey } from "../../../shared-kernel/index.ts"
import { type NotDealt, refuse, together } from "../../dealing.ts"
import { editJob, recordRaise } from "../../pay/job-changes.ts"
import { depositOf } from "../../pay/job-pays.ts"
import { day, type Given, money, number, text, whole } from "../arguments.ts"
import { answers, type Asked, did, mayRead, tool } from "../tool.ts"
import { formatMoney, mediumDate } from "../words.ts"

/* A raise the person knows of before a pay statement shows it, and the one they expect each year. */

type Found<T> = Result.Result<T, NotDealt>

/** Past this, decades of raises on the largest pay would be more than can be counted. */
const mostYearly = 20
const mostYears = 50

const raising = {
  job: text("The employer, as get_finance_context names it. Needed only with more than one job."), from: day("yyyy-mm-dd the new pay starts. Needed with gross, annualSalary or percent."),
  gross: money("Dollars a pay, before tax."), annualSalary: money("Dollars a year, before tax: divided by the job's pays a year."),
  percent: number("Percent more than the pay before `from`, e.g. 3. Below zero for a pay cut."), yearly: number("The raise expected each year, in percent, e.g. 2.5. 0 turns it off."),
  month: whole("The month the yearly raise lands, 1–12. Kept as it is when left out.", 1, 12)
}
type Raising = Given<typeof raising>

/** 3 as "3", 2.5 as "2.5". */
const percentWords = (p: number): string => String(Number(p.toFixed(2)))

const jobNamed = (h: Household, name: string | undefined): Found<JobAt> => {
  const jobs = jobsOf(h), all = jobs.map((j) => j.employer).join(", ")
  if (jobs.length === 0) return refuse("There's no job in the app yet: add one on the Pay screen.")
  if (name === undefined) return jobs.length === 1 ? Result.succeed(0 as JobAt) : refuse(`There's more than one job: give the \`job\`, one of ${all}.`)
  const at = (is: (employer: string) => boolean): ReadonlyArray<JobAt> => jobs.flatMap((j, i) => (is(nameKey(j.employer)) ? [i as JobAt] : [])), want = nameKey(name), exact = at((e) => e === want), close = at((e) => e.includes(want))
  if (exact.length > 1) return refuse(`${exact.length} jobs are called “${name}”: the user can tell them apart on the Pay screen.`)
  const one = exact[0] ?? (close.length === 1 ? close[0] : undefined)
  return one !== undefined ? Result.succeed(one) : refuse(`${close.length === 0 ? "No job is" : "More than one job is"} called “${name}”. The jobs: ${all}.`)
}

interface Raise { readonly from: Day; readonly gross: Cents; readonly says: string }
/** The raise as one pay's gross. A percent with reading off leaves the figure out, for it gives away the pay before. */
const raiseSent = (job: Job, { annualSalary, from, gross: sent, percent }: Raising, today: Day, reads: boolean): Found<Raise> => {
  const known = salaryKnownOn(job), lead = `Recorded a raise for ${job.employer}`
  if (known === undefined) return refuse(`${job.employer} has no gross a pay yet for a raise to go on top of: set it on the Pay screen.`)
  if (from === undefined) return refuse("It needs `from`: the yyyy-mm-dd the new pay starts.")
  if (from <= known) return refuse(`A statement or the gross set from ${mediumDate(known)} already says the pay then: a raise to record starts after it.`)
  if (from > Days.addMonths(today, mostYears * 12)) return refuse(`\`from\` is more than ${mostYears} years away.`)
  if (percent === 0) return refuse("A raise of 0% changes nothing.")
  if (percent !== undefined && percent <= -100) return refuse("A cut of all the pay can't be recorded.")
  const was = grossOn(job, Days.addDays(from, -1)), tooMuch = `More than ${Money.formatMoney(mostGross, { decimals: false })} a pay isn't forecast.`
  // Before it's money: far more than that is no amount at all.
  if (percent !== undefined && was * (1 + percent / 100) > mostGross) return refuse(tooMuch)
  const gross = sent ?? (annualSalary !== undefined ? perPay(annualSalary, job.periodsPerYear) : raisedShare(was, percent! / 100)), each = `${formatMoney(gross)} a pay before tax`
  if (gross <= 0) return refuse("A raise needs a gross above zero. Removing a raise is done on the Pay screen.")
  if (gross > mostGross) return refuse(tooMuch)
  const bonus = looksLikeBonus(job, { from, gross })
  if (bonus) return refuse(`The ${mediumDate(bonus.payDate)} statement's bonus pay is this much: record the raise from the day after.`)
  return Result.succeed({ from, gross, says: sent !== undefined ? `${lead}: ${each}, from ${mediumDate(from)}.`
    : annualSalary !== undefined ? `${lead}: ${formatMoney(annualSalary)} a year over ${job.periodsPerYear} pays is ${each}, from ${mediumDate(from)}.`
    : `${percent! > 0 ? lead : `Recorded a pay cut for ${job.employer}`}: ${percent! > 0 ? `${percentWords(percent!)}% more than` : `a cut of ${percentWords(-percent!)}% from`} the pay before, from ${mediumDate(from)}${reads ? `, ${each}` : ""}.` })
}

const yearlySent = (job: Job, { month, yearly }: Raising): Found<Pick<Job, "raiseMonth" | "yearlyRaise">> => {
  if (yearly !== undefined && !(yearly >= 0 && yearly <= mostYearly)) return refuse(`\`yearly\` should be from 0 to ${mostYearly}%.`)
  const rate = yearly === undefined ? job.yearlyRaise : yearly === 0 ? undefined : yearly / 100, lands = month === undefined ? job.raiseMonth : month === 1 ? undefined : month
  return month !== undefined && rate === undefined ? refuse("There's no yearly raise for a month to go with: give `yearly` too.")
    : Result.succeed({ ...(rate === undefined ? {} : { yearlyRaise: rate }), ...(lands === undefined ? {} : { raiseMonth: lands }) })
}

const record = (given: Raising, asked: Asked) => Result.gen(function*() {
  const { household: h, today } = asked, reads = mayRead(asked), ways = [given.gross, given.annualSalary, given.percent].filter((x) => x !== undefined).length, isYearly = given.yearly !== undefined || given.month !== undefined
  if (ways > 1) return yield* refuse(`Give one of \`gross\`, \`annualSalary\` and \`percent\`, not ${ways}.`)
  if (ways === 0 && !isYearly) return yield* refuse("It needs the raise: `from` with `gross`, `annualSalary` or `percent`, or `yearly`.")
  const at = yield* jobNamed(h, given.job), job = jobsOf(h)[at]!, { employer } = job
  const raise = ways === 0 ? undefined : yield* raiseSent(job, given, today, reads), old = raise && raisesOf(job).find((r) => r.from === raise.from), isNew = raise !== undefined && old?.gross !== raise.gross
  const yearly = isYearly ? yield* yearlySent(job, given) : { yearlyRaise: job.yearlyRaise, raiseMonth: job.raiseMonth }, isOther = yearly.yearlyRaise !== job.yearlyRaise || yearly.raiseMonth !== job.raiseMonth
  const commands = [
    ...(isNew ? [(yield* recordRaise(h, at, { from: raise.from, gross: raise.gross })).command] : []),
    ...(isOther ? [(yield* editJob(h, at, { yearlyRaise: yearly.yearlyRaise, raiseMonth: yearly.raiseMonth })).command] : [])
  ]
  const says = (rate: string): string => `${rate} each year in ${Days.monthNames[raiseMonthOf({ ...job, raiseMonth: yearly.raiseMonth } as Job) - 1]}`
  const each = yearly.yearlyRaise === undefined ? undefined : says(`${percentWords(yearly.yearlyRaise * 100)}%`)
  // Yearly raises stop before a raise that's recorded, so it's said that they carry on after the last one.
  const now = isNew ? Result.getOrElse(Result.map(change(h, together(commands)), (after) => jobsOf(after)[at]!), () => job) : job
  const carriesOn = isNew && !isYearly && job.yearlyRaise && raisesOf(now).at(-1)?.from === raise.from ? nextYearlyRaise(now, raise.from, depositOf(h, job)?.schedule.start ?? raise.from) : undefined
  const said = [
    ...(!raise ? [] : !isNew ? [`That raise is already recorded for ${employer} from ${mediumDate(raise.from)}.`]
      : [raise.says, ...(old ? [`It replaces the raise already recorded from that day${reads ? ` (${formatMoney(old.gross)} a pay)` : ""}.`] : [])]),
    // What it comes to is the person's own, unless the assistant sent it.
    ...(!isYearly ? [] : each === undefined ? [`${employer} now has no raise each year: forecast pays stay at the salary they're on.`] : [`${employer}'s raise is now ${given.yearly !== undefined || reads ? each : says("a raise")}.`]),
    ...(carriesOn === undefined ? [] : [`Yearly raises carry on after it, next in ${Days.monthYear(carriesOn)}.`])
  ].join(" ")
  return yield* commands.length === 0 ? answers(`${said} Nothing changed.`) : did(together(commands), said, `${[
    ...(isNew ? [`recorded a raise for ${employer}: ${formatMoney(raise.gross)} a pay from ${mediumDate(raise.from)}`] : []),
    ...(isOther ? [each === undefined ? `turned off the raise each year for ${employer}` : `set ${employer}'s raise to ${each}`] : [])
  ].join("; ")}.`)
})

export const recordingARaise = { record_raise: tool("Records a raise at a job that no pay statement shows yet, the Pay screen's \"Record a raise\": the gross a pay from the day it takes effect, given as `gross` a pay, an `annualSalary`, or `percent` more than the pay before. The app keeps the gross a pay, and the answer says what it recorded. A raise already recorded from the same day is replaced. With `yearly` and `month` it sets the raise expected each year instead, or as well. Removing a raise is done on the Pay screen.", raising, record) }
