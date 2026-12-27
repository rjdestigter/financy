import type { Charge } from "../../contexts/forecast/index.ts"
import { type Household, jobsOf } from "../../contexts/household/index.ts"
import type { RegisterRow, Settles } from "../../contexts/ledger/index.ts"
import { isNear, isOnlyOneTime, type Job, type JobPay, nearDays, type PayStatement } from "../../contexts/payroll/index.ts"
import { isIn, isNearAmount, type PaymentOn, type ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { depositOf, payCharges, paysThrough } from "./job-pays.ts"

/* Which pay statement a deposit is of. */

export type Deposit = Pick<RegisterRow, "account" | "amount" | "day">

/** A job whose pay is worked out from its gross alone: what's taken off for a plan or a benefit isn't known yet. */
export const hasRoughPay = (h: Household, { id }: Pick<ScheduledItem, "id">): boolean => {
  const job = jobsOf(h).find((j) => j.ruleID === id)
  return job !== undefined && !job.statements.some((s) => !isOnlyOneTime(s))
}

/**
 * The nearest statement with only a bonus or back pay that left just this much, but for the `taken` ones. None when regular
 * pay that left as much is nearer.
 */
export const bonusOf = (job: Job, { amount, day }: Deposit, taken: ReadonlySet<PayStatement> = new Set()): PayStatement | undefined => {
  const away = (s: PayStatement): number => Math.abs(s.payDate - day)
  const like = job.statements.filter((s) => s.net === amount && isNear(s, day) && !taken.has(s)).toSorted((a, b) => away(a) - away(b))
  const bonus = like.find(isOnlyOneTime), regular = like.find((s) => !isOnlyOneTime(s))
  return bonus && regular && away(regular) < away(bonus) ? undefined : bonus
}

/** A job's pays, far enough to have the ones near a day, each with the statement that's its own. */
export const paysNear = (h: Household, job: Job, day: Day): ReadonlyArray<JobPay> => paysThrough(h, job, Days.addDays(day, 2 * nearDays))

/** The regular pay that a deposit is sooner than a bonus of as much: nearer to it, at about what's expected, and still `isOpen`. */
export const regularPayFor = (h: Household, job: Job, deposit: Deposit, bonus: PayStatement, isOpen: (payday: PaymentOn) => boolean): JobPay | undefined =>
  paysNear(h, job, deposit.day).find(({ pay, payday, turn }) => payday !== undefined && Math.abs(pay.payDate - deposit.day) < Math.abs(bonus.payDate - deposit.day)
    && isNearAmount(deposit.amount, pay.net, false) && isOpen({ nominal: payday, turn }))

/**
 * A bonus or back pay that was paid on its own is from the job, but for no payday: the regular pay beside it is still to
 * come. A statement is of one deposit, so the ones that `others` of the job are of are taken. `isPaid` says which paydays
 * have their deposit.
 */
export const betweenPaydays = (
  h: Household, deposit: Deposit & { readonly words: string }, others: ReadonlyArray<Deposit & { readonly item: ScheduledItemId }>,
  isPaid: (item: ScheduledItemId, payday: PaymentOn) => boolean
): Settles | undefined => {
  if (deposit.amount <= 0) return undefined
  const job = jobsOf(h).find((job) => {
    const item = depositOf(h, job)
    if (!item?.isActive || item.flow.kind !== "income" || item.flow.account !== deposit.account) return false
    if (item.matchText.length > 0 && !isIn(deposit.words, item.matchText)) return false
    const taken = others.filter((o) => o.item === item.id).reduce<ReadonlySet<PayStatement>>((so, o) => {
      const s = bonusOf(job, o, so)
      return s ? new Set([...so, s]) : so
    }, new Set())
    const bonus = bonusOf(job, deposit, taken)
    return bonus !== undefined && !regularPayFor(h, job, deposit, bonus, (payday) => !isPaid(item.id, payday))
  })
  return job && { item: job.ruleID! }
}

/** The statement that says what a deposit of a job is made of: it left just this much. */
export const statedOn = (h: Household, { item, nominal }: Settles, deposit: Deposit): { readonly amount: Cents; readonly charges: ReadonlyArray<Charge> } | undefined => {
  const job = jobsOf(h).find((j) => j.ruleID === item)
  const s = job && (nominal === undefined ? bonusOf(job, deposit)
    : paysNear(h, job, Days.latest(nominal, deposit.day)).find((p) => p.payday === nominal && !p.working && p.pay.net === deposit.amount)?.pay)
  return s ? { amount: Money.negate(s.net), charges: payCharges(h.ledger.categories, s) } : undefined
}
