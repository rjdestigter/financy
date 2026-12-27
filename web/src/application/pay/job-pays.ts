import { businessCalendar, type DaysOff } from "../../contexts/calendar/index.ts"
import type { Charge, SizeOf, WorkedOut } from "../../contexts/forecast/index.ts"
import { type Household, jobsOf, schedulingFacts } from "../../contexts/household/index.ts"
import type { Category, CategoryRole } from "../../contexts/ledger/index.ts"
import { employerRRSPOf, isDeduction, type Job, type JobPay, type PaidBy, type Pay, type PayLineKind, paysOf, totalOf } from "../../contexts/payroll/index.ts"
import { occurrenceKey, type ScheduledItem, settlements } from "../../contexts/scheduling/index.ts"
import { type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"

/* What the household's jobs pay: on their statements, and worked out for the paydays without one. */

/** The scheduled item a job's pay is deposited by. */
export const depositOf = (h: Household, job: Job): ScheduledItem | undefined => h.scheduling.items.find((i) => i.id === job.ruleID && i.flow.kind === "income")

/** One whose deposit is recorded was paid, though it had been skipped. */
const paidBy = (h: Household, item: ScheduledItem): PaidBy => {
  const { isActive, moved = [], schedule, skipped = [] } = item, settled = skipped.length === 0 ? undefined : settlements(schedulingFacts(h).matches, [item])
  return { schedule, moved, isSkipped: (payday) => settled?.isSkipped(item.id, payday) === true, isPaused: !isActive, calendar: businessCalendar(h.daysOff), home: h.daysOff.province }
}

interface Known {
  readonly deposit: ScheduledItem
  /** How many deposits are recorded for the days with a skip. */
  readonly paid: string
  readonly daysOff: DaysOff
  readonly through: Day
  readonly pays: ReadonlyArray<JobPay>
}
/** Every pay follows from the ones before it, so they're worked out once, as far ahead as anything asked for. */
const known = new WeakMap<Job, Known>()

/** Every payday, with what a skipped one would have been. */
const withSkipped = (h: Household, job: Job, through: Day): ReadonlyArray<JobPay> => {
  const deposit = depositOf(h, job), { daysOff } = h
  if (!deposit) return []
  const paid = (deposit.skipped ?? []).map((day) => schedulingFacts(h).matches(deposit.id, day)).join(), was = known.get(job)
  if (was && was.deposit === deposit && was.paid === paid && was.daysOff === daysOff && was.through >= through) return was.pays
  const pays = paysOf(job, paidBy(h, deposit), through)
  known.set(job, { deposit, paid, daysOff, through, pays })
  return pays
}

/**
 * A job's pays, in order: from the January of its first statement or of its start, through a day at least, but for those
 * that are skipped. None without an item that deposits them.
 */
export const paysThrough = (h: Household, job: Job, through: Day): ReadonlyArray<JobPay> => withSkipped(h, job, through).filter((p) => p.isSkipped !== true)

// ── As lines of a deposit ───────────────────────────────────────────────────────────────────────────────────────────

const roles: Readonly<Record<Exclude<PayLineKind, "benefit">, CategoryRole>> = {
  earning: "salary", incomeTax: "incomeTax", cpp: "cpp", cpp2: "cpp", ei: "ei", qpip: "ei", rrsp: "rrspContribution", deduction: "payrollBenefits"
}
/** What the app files a pay's lines under. */
export const payRoles: ReadonlySet<CategoryRole> = new Set(Object.values(roles))

/** What a deposit is made of: the pay, less what came off it. Benefits are only taxed, so they aren't in it. */
export const payCharges = (categories: ReadonlyArray<Category>, pay: Pick<Pay, "items">): ReadonlyArray<Charge> => pay.items.flatMap(({ amount, kind, name }) =>
  kind === "benefit" || amount === 0 ? [] : [{ name, amount: isDeduction(kind) ? amount : Money.negate(amount), category: categories.find((c) => c.role === roles[kind])?.id }])

/** What goes into the group RRSP with a pay, yours and your employer's. */
export const intoRRSP = (pay: Pay) => Money.add(totalOf(pay, "rrsp"), employerRRSPOf(pay))

/** What each payday comes to, through a day, and what a skipped one would. Undefined for what isn't a job's, or a job that nothing says the gross of. */
export const sizeOfPay = (h: Household, through: Day): SizeOf => {
  const { categories } = h.ledger
  const jobs = new Map(jobsOf(h).flatMap((job): ReadonlyArray<readonly [ScheduledItemId, { readonly job: Job; readonly pays: ReadonlyMap<string, Pay> }]> =>
    // One that's moved off a weekend is paid within a week.
    job.ruleID === undefined ? [] : [[job.ruleID, { job, pays: new Map(withSkipped(h, job, Days.addDays(through, 7)).flatMap((p) => (p.payday === undefined ? [] : [[occurrenceKey({ nominal: p.payday, turn: p.turn }), p.pay]]))) }]]))
  return ({ id }, payment): WorkedOut | undefined => {
    const of = jobs.get(id), pay = of?.pays.get(occurrenceKey(payment))
    if (!of || !pay) return undefined
    return {
      amount: pay.net, charges: payCharges(categories, pay),
      ...(of.job.rrspAccountID === undefined ? {} : {
        alongside: { name: "Payroll RRSP contribution", detail: "Yours and your employer's, from each pay", account: of.job.rrspAccountID, amount: intoRRSP(pay) }
      })
    }
  }
}
