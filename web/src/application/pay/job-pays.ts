import { businessCalendar, type DaysOff } from "../../contexts/calendar/index.ts"
import type { Charge, SizeOf, WorkedOut } from "../../contexts/forecast/index.ts"
import { type Household, jobsOf } from "../../contexts/household/index.ts"
import type { Category, CategoryRole } from "../../contexts/ledger/index.ts"
import { employerRRSPOf, isDeduction, type Job, type JobPay, type PaidBy, type Pay, type PayLineKind, paysOf, totalOf } from "../../contexts/payroll/index.ts"
import type { Schedule, ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"

/* What the household's jobs pay: on their statements, and worked out for the paydays without one. */

/** The scheduled item a job's pay is deposited by. */
export const depositOf = (h: Household, job: Job): ScheduledItem | undefined => h.scheduling.items.find((i) => i.id === job.ruleID && i.flow.kind === "income")

const paidBy = (schedule: Schedule, daysOff: DaysOff): PaidBy => ({ schedule, calendar: businessCalendar(daysOff), home: daysOff.province })

interface Known {
  readonly schedule: Schedule
  readonly daysOff: DaysOff
  readonly through: Day
  readonly pays: ReadonlyArray<JobPay>
}
/** Every pay follows from the ones before it, so they're worked out once, as far ahead as anything asked for. */
const known = new WeakMap<Job, Known>()

/** A job's pays, in order: from the January of its first statement or of its start, through a day at least. None without an item that deposits them. */
export const paysThrough = (h: Household, job: Job, through: Day): ReadonlyArray<JobPay> => {
  const schedule = depositOf(h, job)?.schedule, { daysOff } = h
  if (!schedule) return []
  const was = known.get(job)
  if (was && was.schedule === schedule && was.daysOff === daysOff && was.through >= through) return was.pays
  const pays = paysOf(job, paidBy(schedule, daysOff), through)
  known.set(job, { schedule, daysOff, through, pays })
  return pays
}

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

/** What each payday comes to, through a day. Undefined for what isn't a job's, or a job that nothing says the gross of. */
export const sizeOfPay = (h: Household, through: Day): SizeOf => {
  const { categories } = h.ledger
  const jobs = new Map(jobsOf(h).flatMap((job): ReadonlyArray<readonly [ScheduledItemId, { readonly job: Job; readonly pays: ReadonlyMap<Day, Pay> }]> =>
    // One that's moved off a weekend is paid within a week.
    job.ruleID === undefined ? [] : [[job.ruleID, { job, pays: new Map(paysThrough(h, job, Days.addDays(through, 7)).flatMap((p) => (p.payday === undefined ? [] : [[p.payday, p.pay]]))) }]]))
  return ({ id }, nominal): WorkedOut | undefined => {
    const of = jobs.get(id), pay = of?.pays.get(nominal)
    if (!of || !pay) return undefined
    return {
      amount: pay.net, charges: payCharges(categories, pay),
      ...(of.job.rrspAccountID === undefined ? {} : {
        alongside: { name: "Payroll RRSP contribution", detail: "Yours and your employer's, from each pay", account: of.job.rrspAccountID, amount: intoRRSP(pay) }
      })
    }
  }
}
