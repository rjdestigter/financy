import type { Charge } from "../../contexts/forecast/index.ts"
import { type Household, jobsOf } from "../../contexts/household/index.ts"
import type { RegisterRow, Settles } from "../../contexts/ledger/index.ts"
import { isNear, isOnlyOneTime, type Job, paydayStatement, type PayStatement } from "../../contexts/payroll/index.ts"
import type { ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type Cents, Money } from "../../shared-kernel/index.ts"
import { depositOf, payCharges } from "./job-pays.ts"

/* Which pay statement a deposit is of. */

type Deposit = Pick<RegisterRow, "account" | "amount" | "day">

/** A job whose pay is worked out from its gross alone: what's taken off for a plan or a benefit isn't known yet. */
export const hasRoughPay = (h: Household, { id }: Pick<ScheduledItem, "id">): boolean => {
  const job = jobsOf(h).find((j) => j.ruleID === id)
  return job !== undefined && !job.statements.some((s) => !isOnlyOneTime(s))
}

/** The nearest statement with only a bonus or back pay that left just this much. */
const bonusOf = (job: Job, { amount, day }: Deposit): PayStatement | undefined =>
  job.statements.filter((s) => s.net === amount && isOnlyOneTime(s) && isNear(s, day)).toSorted((a, b) => Math.abs(a.payDate - day) - Math.abs(b.payDate - day))[0]

/** A bonus or back pay that was paid on its own is from the job, but for no payday: the regular pay beside it is still to come. */
export const betweenPaydays = (h: Household, deposit: Deposit): Settles | undefined => {
  if (deposit.amount <= 0) return undefined
  const job = jobsOf(h).find((job) => {
    const item = depositOf(h, job)
    return item?.isActive && item.flow.kind === "income" && item.flow.account === deposit.account && bonusOf(job, deposit)
  })
  return job && { item: job.ruleID! }
}

/** The statement that says what a deposit of a job is made of: it left just this much. */
export const statedOn = (h: Household, { item, nominal }: Settles, deposit: Deposit): { readonly amount: Cents; readonly charges: ReadonlyArray<Charge> } | undefined => {
  const job = jobsOf(h).find((j) => j.ruleID === item), s = job && (nominal === undefined ? bonusOf(job, deposit) : paydayStatement(job, deposit.day))
  return s && s.net === deposit.amount ? { amount: Money.negate(s.net), charges: payCharges(h.ledger.categories, s) } : undefined
}
