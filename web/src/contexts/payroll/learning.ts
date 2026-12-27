import { Days, type Cents, type Day, Money } from "../../shared-kernel/index.ts"
import { grossOn, inOrder, type Job, raisesOf, type SalaryStep } from "./job.ts"
import { contributionBase, employerRRSPOf, grossOf, hasOneTimePay, isOnlyOneTime, type PayStatement, regularGross, totalOf } from "./pay.ts"

/*
 * What a job's statements say of its salary. The newest one with regular pay is what's known, and raises recorded for after
 * it stay. One that's filed late says what was paid from its day until the next one's.
 */

const isSame = (a: SalaryStep, b: SalaryStep): boolean => a.from === b.from && a.gross === b.gross
const withRegularPay = (job: Job): ReadonlyArray<PayStatement> => job.statements.filter((s) => regularGross(s) > 0).toSorted((a, b) => b.payDate - a.payDate)

const salaryFrom = (salary: ReadonlyArray<SalaryStep>, { payDate }: PayStatement, gross: Cents): ReadonlyArray<SalaryStep> => {
  const before = salary.filter((s) => s.from <= payDate)
  // Without a step by its day, what's known then is a later raise's, which isn't what it was paid.
  return inOrder(before).at(-1)?.gross === gross ? salary : inOrder([...salary.filter((s) => s.from !== payDate), { from: payDate, gross }])
}

/**
 * The job as its newest statement with regular pay has it: the salary from that day, and the shares that go into the RRSP. A
 * bonus is in neither. `recorded` are the raises that were recorded before it came in: other steps after it go. `since` is
 * the day of the statement that came in, so the order they're filed in makes no difference.
 */
export const learned = (job: Job, recorded?: ReadonlyArray<SalaryStep>, since?: Day): Job => {
  const paid = withRegularPay(job), [newest] = paid
  if (!newest) return job
  const kept = recorded ? job.salary.filter((s) => s.from <= newest.payDate || recorded.some((r) => isSame(r, s))) : job.salary
  const said = since === undefined ? [newest] : paid.filter((s) => s === newest || s.payDate >= since).toReversed()
  const salary = said.reduce((steps, s) => salaryFrom(steps, s, regularGross(s)), kept)
  // RRSP taken off a bonus is in the same line as the rest, so one without a bonus says it best.
  const rates = paid.find((s) => !hasOneTimePay(s)) ?? newest, base = contributionBase(rates) > 0 ? contributionBase(rates) : regularGross(rates)
  return { ...job, salary, rrspRate: totalOf(rates, "rrsp") / base, employerRRSPRate: employerRRSPOf(rates) / base }
}

/** The job with a statement filed. One with the same pay date takes the place of its copy. */
export const withStatement = (job: Job, statement: PayStatement): Job => {
  const was = job.statements.find((s) => s.payDate === statement.payDate), recorded = raisesOf(job)
  if (!was) return learned({ ...job, statements: [...job.statements, statement].toSorted((a, b) => a.payDate - b.payDate) }, recorded, statement.payDate)
  const now: PayStatement = { ...statement, id: was.id, ...(statement.document === undefined && was.document !== undefined ? { document: was.document } : {}) }
  const statements = job.statements.map((s) => (s === was ? now : s))
  if (!isOnlyOneTime(now)) return learned({ ...job, statements }, recorded, now.payDate)
  // It turned out to be only a bonus, so what was taken for salary from it goes, and raises that it had taken over from count again.
  const put = { ...job, statements, salary: job.salary.filter((s) => s.from !== was.payDate || s.gross !== regularGross(was)) }
  return learned(put, raisesOf(put), now.payDate)
}

export interface ReplacedRaise {
  readonly raise: SalaryStep
  readonly statement: PayStatement
}

/**
 * A recorded raise that the newest statement took over from, at another gross: payroll may not have put it through yet. It's
 * still in the salary, before that statement and on no statement's day.
 */
export const replacedRaise = (job: Job): ReplacedRaise | undefined => {
  const [newest, earlier] = withRegularPay(job), before = earlier?.payDate ?? inOrder(job.salary)[0]?.from
  if (!newest || before === undefined || job.statements.some((s) => s.payDate > newest.payDate)) return undefined
  const days = new Set(withRegularPay(job).map((s) => s.payDate))
  const raise = inOrder(job.salary).findLast((s) => s.from > before && s.from <= newest.payDate && !days.has(s.from))
  return !raise || raise.gross === regularGross(newest) || grossOn(job, newest.payDate) !== regularGross(newest) ? undefined : { raise, statement: newest }
}

// ── What an older app took for salary ───────────────────────────────────────────────────────────────────────────────

/** The Mac app took a bonus for salary until 10 December 2026. A week on covers a statement filed ahead of its payday. */
const takenForSalaryBefore: Day = Days.day(2026, 12, 18)

const leftByBonus = (step: SalaryStep, s: PayStatement): boolean =>
  s.payDate < takenForSalaryBefore && grossOf(s) !== regularGross(s) && step.from === s.payDate && step.gross === grossOf(s)

/** The statement that a raise would look like a bonus taken for salary from. */
export const looksLikeBonus = (job: Job, raise: SalaryStep): PayStatement | undefined => job.statements.find((s) => leftByBonus(raise, s))

/**
 * A job from the Mac app's file, without the salary steps that it made of a bonus. A job with no regular pay on any statement
 * stays as it is, for its gross can have been set by hand.
 */
export const withoutBonusInSalary = (job: Job): Job => {
  const oneTime = job.statements.filter((s) => grossOf(s) !== regularGross(s)).toSorted((a, b) => a.payDate - b.payDate), last = oneTime.at(-1)
  if (!last || withRegularPay(job).length === 0) return job
  const put = oneTime.reduce<{ readonly job: Job; readonly found: boolean }>((so, s) => {
    const at = so.job.salary.findIndex((step) => leftByBonus(step, s))
    if (at < 0) return so
    const without = { ...so.job, salary: so.job.salary.toSpliced(at, 1) }, gross = regularGross(s)
    return { found: true, job: gross > 0 && grossOn(without, s.payDate) !== gross ? { ...without, salary: without.salary.toSpliced(at, 0, { from: s.payDate, gross }) } : without }
  }, { job, found: false })
  return put.found || !job.statements.some((s) => s.payDate > last.payDate) ? learned(put.job) : job
}

/** A gross for a job without statements, from a day: what was set before goes, and raises for later stay. */
export const withGross = (job: Job, gross: Cents, from: Day): Job => ({ ...job, salary: [{ from, gross }, ...inOrder(job.salary).filter((s) => s.from > from)] })

/** A share more, or a year's pay, as the gross of one pay. */
export const raisedShare = (gross: Cents, more: number): Cents => Money.rounded(gross * (1 + more))
export const perPay = (yearly: Cents, periods: number): Cents => Money.rounded(yearly / periods)
