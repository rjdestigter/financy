import { Schema } from "effect"
import { CategoryId, Cents, Day, LineId, PartId, ScheduledItemId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

export const Meter = Schema.Struct({
  id: PartId,
  name: Schema.String,
  unit: Schema.String,
  /** A typical month's use, January first. */
  usage: Schema.Array(Schema.Finite)
})

/** One line of how a bill is worked out. */
export const BillTemplateLine = Schema.Struct({
  id: PartId,
  name: Schema.String,
  basis: Schema.Literals(["usage", "daily", "dailyAndUsage", "fixed", "tax"]),
  /** Cents, with decimals: prices per unit are finer than a cent. */
  perUnit: Schema.Finite,
  perDay: Schema.Finite,
  fixed: Cents,
  rate: Schema.Finite,
  isUsage: Schema.Boolean,
  categoryID: opt(CategoryId),
  meterID: opt(PartId),
  ends: opt(Day),
  untaxed: opt(Schema.Boolean)
})

export const BillTemplate = Schema.Struct({
  meters: Schema.Array(Meter),
  lines: Schema.Array(BillTemplateLine),
  days: Schema.Finite,
  followsBills: Schema.Boolean
})

/** A line of a bill that came. */
export const BillLine = Schema.Struct({
  id: LineId,
  name: Schema.String,
  amount: Cents,
  categoryID: opt(CategoryId),
  quantity: opt(Schema.Finite),
  unit: opt(Schema.String),
  billLineID: opt(PartId),
  itemID: opt(PartId)
})

export const Bill = Schema.Struct({
  id: PartId,
  date: Day,
  readings: Schema.Array(Schema.Struct({ meterID: PartId, amount: Schema.Finite })),
  lines: Schema.Array(BillLine),
  note: Schema.String,
  from: opt(Day),
  to: opt(Day),
  /** The file it was read from. */
  document: opt(Schema.String)
})

/** A utility's bills: how the next one is worked out, and those received, oldest first. */
export const Biller = Schema.Struct({
  item: ScheduledItemId,
  template: opt(BillTemplate),
  received: opt(Schema.Array(Bill))
})
export type Biller = typeof Biller.Type
