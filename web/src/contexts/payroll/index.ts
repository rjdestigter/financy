import { Schema } from "effect"
import { AccountId, Cents, Day, PartId, ScheduledItemId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

export const PayItem = Schema.Struct({
  id: PartId,
  name: Schema.String,
  kind: Schema.Literals(["earning", "incomeTax", "cpp", "cpp2", "ei", "qpip", "rrsp", "deduction", "benefit"]),
  amount: Cents,
  yearToDate: opt(Cents),
  hours: opt(Schema.Finite)
})

export const PayStatement = Schema.Struct({
  id: PartId,
  payDate: Day,
  items: Schema.Array(PayItem),
  net: Cents,
  note: Schema.String,
  from: opt(Day),
  to: opt(Day),
  document: opt(Schema.String)
})

export const Job = Schema.Struct({
  employer: Schema.String,
  periodsPerYear: Schema.Int,
  /** Gross for one pay, from each date. */
  salary: Schema.Array(Schema.Struct({ from: Day, gross: Cents })),
  rrspRate: Schema.Finite,
  employerRRSPRate: Schema.Finite,
  statements: Schema.Array(PayStatement),
  otherIncome: Cents,
  extraRRSP: Cents,
  ruleID: opt(ScheduledItemId),
  rrspRoom: opt(Cents),
  rrspRoomYear: opt(Schema.Int),
  rrspAccountID: opt(AccountId),
  yearlyRaise: opt(Schema.Finite),
  raiseMonth: opt(Schema.Int)
})

/** The main job holds the year-end figures: other income, RRSP outside payroll, RRSP room. */
export const Payroll = Schema.Struct({ main: opt(Job), others: opt(Schema.Array(Job)) })
export type Payroll = typeof Payroll.Type
