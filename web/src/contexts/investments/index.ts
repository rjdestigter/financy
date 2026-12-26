import { Schema } from "effect"
import { AccountId, Cents, Day, Moment } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

/** What the read-only Wealthsimple sync last saw. It never holds the sign-in. */
export const WealthsimpleLink = Schema.Struct({
  accounts: Schema.Array(
    Schema.Struct({
      id: Schema.String,
      name: Schema.String,
      number: opt(Schema.String),
      type: Schema.String,
      currency: Schema.String,
      status: Schema.String,
      value: opt(Cents),
      netDeposits: opt(Cents)
    })
  ),
  throughPayroll: Schema.Array(Schema.String),
  tax: Schema.Array(
    Schema.Struct({
      year: Schema.Int,
      rrspContributions: Cents,
      interest: Cents,
      dividends: Cents,
      tfsaContributions: opt(Cents),
      tfsaWithdrawals: opt(Cents)
    })
  ),
  email: opt(Schema.String),
  importFrom: opt(Day),
  lastSync: opt(Moment),
  lastResult: opt(Schema.String),
  clearedOtherIncome: opt(Schema.Boolean),
  history: opt(
    Schema.Array(
      Schema.Struct({
        accountID: Schema.String,
        points: Schema.Array(Schema.Struct({ date: Day, value: Cents, netDeposits: Cents }))
      })
    )
  ),
  holdings: opt(
    Schema.Array(
      Schema.Struct({
        accountID: Schema.String,
        securityID: Schema.String,
        symbol: Schema.String,
        name: Schema.String,
        securityType: Schema.String,
        quantity: Schema.Finite,
        value: Cents,
        bookValue: opt(Cents),
        currency: Schema.String
      })
    )
  ),
  holdingsAsOf: opt(Moment),
  tfsaRoom: opt(Cents),
  tfsaRoomYear: opt(Schema.Int),
  seen: opt(Schema.Array(Schema.Struct({ id: Schema.String, type: Schema.String })))
})

export const Investments = Schema.Struct({
  wealthsimple: opt(WealthsimpleLink),
  /** Which of the household's accounts each Wealthsimple one keeps up to date. */
  links: Schema.Array(Schema.Struct({ account: AccountId, wealthsimple: Schema.String }))
})
export type Investments = typeof Investments.Type
