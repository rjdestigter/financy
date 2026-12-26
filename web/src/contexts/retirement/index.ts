import { Schema } from "effect"
import { AccountId, Cents, Day, Days, PartId, ScheduledItemId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

export const PlanIncome = Schema.Struct({
  id: PartId,
  name: Schema.String,
  annual: Cents,
  fromAge: Schema.Finite,
  indexed: Schema.Boolean,
  taxable: Schema.Boolean,
  toAge: opt(Schema.Finite),
  pension: opt(Schema.Boolean),
  indexShare: opt(Schema.Finite),
  source: opt(Schema.String)
})

export const HomeSale = Schema.Struct({
  homeAccountID: AccountId,
  age: Schema.Finite,
  sellingCosts: Schema.Finite,
  rentMonthly: Cents,
  stops: Schema.Array(ScheduledItemId),
  intoAccountID: opt(AccountId),
  date: opt(Day)
})

export const RetirementPlan = Schema.Struct({
  birth: Day,
  retireAge: Schema.Finite,
  lifeExpectancy: Schema.Finite,
  cppStartAge: Schema.Finite,
  oasStartAge: Schema.Finite,
  yearsInCanada: Schema.Finite,
  pensions: Schema.Array(PlanIncome),
  inflation: Schema.Finite,
  retirementReturn: Schema.Finite,
  goal: opt(Cents),
  cppAt65: opt(Cents),
  cppMonthlyAt60: opt(Cents),
  cppMonthlyAt70: opt(Cents),
  accounts: opt(Schema.Array(AccountId)),
  retireDate: opt(Day),
  homeSale: opt(HomeSale),
  moves: opt(
    Schema.Struct({
      cushion: Cents,
      day: Schema.Int,
      accountID: opt(AccountId),
      extraInto: opt(AccountId),
      order: opt(Schema.Array(AccountId)),
      scheduled: opt(Schema.Boolean)
    })
  ),
  oneForecast: opt(Schema.Boolean),
  partner: opt(
    Schema.Struct({
      name: Schema.String,
      birth: Day,
      cppAt65: opt(Cents),
      cppStartAge: Schema.Finite,
      oasStartAge: Schema.Finite,
      yearsInCanada: Schema.Finite,
      pensions: Schema.Array(PlanIncome)
    })
  ),
  splitPension: opt(Schema.Boolean),
  assumptions: opt(
    Schema.Struct({
      cppMaxAt65: Cents,
      oasFull: Cents,
      oasClawbackFrom: Cents,
      goalShare: Schema.Finite,
      careerStartAge: Schema.Finite,
      careerPayShare: Schema.Finite,
      conservativeChange: Schema.Finite,
      optimisticChange: Schema.Finite
    })
  )
})
export type RetirementPlan = typeof RetirementPlan.Type

/** The day work ends: the one picked, or the birthday at that age. */
export const retireDay = ({ birth, retireAge, retireDate }: RetirementPlan): Day =>
  retireDate ?? Days.addMonths(birth, Math.round(retireAge * 12))
