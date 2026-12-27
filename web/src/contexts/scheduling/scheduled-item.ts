import { Schema } from "effect"
import { AccountId, CategoryId, Day, Owner, ScheduledItemId } from "../../shared-kernel/index.ts"
import { Amount, Rise } from "./amount.ts"
import { Ends, Schedule } from "./schedule.ts"

const opt = Schema.optionalKey

/** Which way the money goes. A transfer with no `to` leaves for somewhere the household doesn't keep here. */
export const Flow = Schema.Union([
  Schema.Struct({ kind: Schema.Literal("income"), account: AccountId }),
  Schema.Struct({ kind: Schema.Literal("expense"), account: AccountId }),
  Schema.Struct({ kind: Schema.Literal("transfer"), from: AccountId, to: opt(AccountId) })
])
export type Flow = typeof Flow.Type

/** A transfer whose amount is worked out on its day: what keeps an account comfortable, or everything. */
export const Sizing = Schema.Literals(["asNeeded", "wholeBalance"])
export type Sizing = typeof Sizing.Type

/** One payment sent out on another day, once: its nominal date stays its identity. */
export const PaymentMove = Schema.Struct({ from: Day, to: Day })
export type PaymentMove = typeof PaymentMove.Type

/** A rule that makes expected payments: pay, a bill, a transfer, a one-time cost. */
export const ScheduledItem = Schema.Struct({
  id: ScheduledItemId,
  name: Schema.String,
  detail: Schema.String,
  note: Schema.String,
  flow: Flow,
  amount: Amount,
  schedule: Schedule,
  category: opt(CategoryId),
  /** Lowercase words that identify it on a statement. */
  matchText: Schema.Array(Schema.String),
  /** An everyday-spending allowance, not a bill. */
  isEstimate: Schema.Boolean,
  /** False is paused. */
  isActive: Schema.Boolean,
  /** A real bill whose amount is only about right. */
  amountVaries: opt(Schema.Boolean),
  sizing: opt(Sizing),
  /** Nominal dates, one for each payment skipped: a date may be there twice. */
  skipped: opt(Schema.Array(Day)),
  moved: opt(Schema.Array(PaymentMove)),
  /** Records itself on its day, from this one on. */
  recordsItselfFrom: opt(Day),
  /** Marks: nominal dates the app has recorded, so one that's deleted isn't recorded again. */
  recordedByApp: opt(Schema.Array(Day)),
  /** The household said this expense has no end. */
  runsForLife: opt(Schema.Boolean),
  /** As-needed transfers a plan answer cut short, with the ends they had. */
  tookOver: opt(Schema.Array(Schema.Struct({ item: ScheduledItemId, end: Ends }))),
  rises: opt(Rise),
  owner: opt(Owner),
  /** The household said to count it on top of the budget. */
  keptWithBudget: opt(Schema.Boolean)
})
export type ScheduledItem = typeof ScheduledItem.Type

export const Scheduling = Schema.Struct({
  items: Schema.Array(ScheduledItem),
  /** The last day items that record themselves were checked. */
  recordedThrough: opt(Day)
})
export type Scheduling = typeof Scheduling.Type

/** What's scheduled under one category, under another. */
export const refiledItems = (s: Scheduling, from: CategoryId, into: CategoryId): Scheduling => ({ ...s, items: s.items.map((i) => (i.category === from ? { ...i, category: into } : i)) })
