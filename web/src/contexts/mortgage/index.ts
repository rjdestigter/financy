import { Schema } from "effect"
import { AccountId, Cents, Day, PartId, ScheduledItemId } from "../../shared-kernel/index.ts"
import { Amount, Schedule } from "../scheduling/index.ts"

const opt = Schema.optionalKey

/** `schedule` and `amount` are parameters only so a version 5 file can be read with the words it used. */
export const mortgage = <S extends Schema.Constraint, A extends Schema.Constraint>(schedule: S, amount: A) =>
  Schema.Struct({
    accountID: AccountId,
    payFromAccountID: AccountId,
    /** What its regular payments settle. */
    paymentRuleID: ScheduledItemId,
    /** What's owed, as a **positive** figure. The ledger's account is negative. */
    balance: Cents,
    balanceDate: Day,
    balanceKnown: opt(Day),
    balanceInterest: opt(Schema.Struct({ owed: Schema.Finite, balance: Cents, day: Day })),
    annualRate: Schema.Finite,
    compounding: Schema.Literals(["semiAnnual", "monthly", "daily"]),
    daysPerYear: Schema.Finite,
    payments: Schema.Array(
      Schema.Struct({ id: PartId, from: Day, amount: Cents, taxPortion: Cents, note: Schema.String })
    ),
    paymentSchedule: schedule,
    originalAmount: Cents,
    termName: Schema.String,
    termStart: opt(Day),
    renewalDate: opt(Day),
    prepaymentLimitPerYear: opt(Cents),
    extras: Schema.Array(
      Schema.Struct({
        id: ScheduledItemId,
        name: Schema.String,
        amount,
        schedule,
        enabled: Schema.Boolean,
        matchText: Schema.Array(Schema.String)
      })
    ),
    paymentMatchText: Schema.Array(Schema.String)
  })
export const Mortgage = mortgage(Schedule, Amount)
export type Mortgage = typeof Mortgage.Type
