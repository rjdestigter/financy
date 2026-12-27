import type { Charge } from "../../contexts/forecast/index.ts"
import { type Household, jobsOf } from "../../contexts/household/index.ts"
import type { RegisterRow, Settles } from "../../contexts/ledger/index.ts"
import { isNear, isOnlyOneTime, type Job, nearDays, paydayStatement, type PayStatement } from "../../contexts/payroll/index.ts"
import { isIn, isNearAmount, type ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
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

/** Whether a deposit that was taken for a payday's is its regular pay after all: nearer to it than to a bonus of as much, at about what was expected. */
export const isRegularPay = (h: Household, job: Job, deposit: Deposit, nominal: Day, bonus: PayStatement): boolean => {
  const due = paysThrough(h, job, Days.addDays(deposit.day, 2 * nearDays)).find((p) => p.payday === nominal)?.pay
  return due !== undefined && Math.abs(due.payDate - deposit.day) < Math.abs(bonus.payDate - deposit.day) && isNearAmount(deposit.amount, due.net, false)
}

/**
 * A bonus or back pay that was paid on its own is from the job, but for no payday: the regular pay beside it is still to
 * come. A statement is of one deposit, so the ones that `others` are of are taken.
 */
export const betweenPaydays = (h: Household, deposit: Deposit & { readonly words: string }, others: ReadonlyArray<Deposit>): Settles | undefined => {
  if (deposit.amount <= 0) return undefined
  const job = jobsOf(h).find((job) => {
    const item = depositOf(h, job)
    if (!item?.isActive || item.flow.kind !== "income" || item.flow.account !== deposit.account) return false
    if (item.matchText.length > 0 && !isIn(deposit.words, item.matchText)) return false
    const taken = others.filter((o) => o.account === deposit.account).reduce<ReadonlySet<PayStatement>>((so, o) => {
      const s = bonusOf(job, o, so)
      return s ? new Set([...so, s]) : so
    }, new Set())
    return bonusOf(job, deposit, taken) !== undefined
  })
  return job && { item: job.ruleID! }
}

/** The statement that says what a deposit of a job is made of: it left just this much. */
export const statedOn = (h: Household, { item, nominal }: Settles, deposit: Deposit): { readonly amount: Cents; readonly charges: ReadonlyArray<Charge> } | undefined => {
  const job = jobsOf(h).find((j) => j.ruleID === item), s = job && (nominal === undefined ? bonusOf(job, deposit) : paydayStatement(job, deposit.day))
  return s && s.net === deposit.amount ? { amount: Money.negate(s.net), charges: payCharges(h.ledger.categories, s) } : undefined
}
