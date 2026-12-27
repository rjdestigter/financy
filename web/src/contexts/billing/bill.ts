import { Schema } from "effect"
import { CategoryId, Cents, Day, Days, LineId, Money, PartId, ScheduledItemId } from "../../shared-kernel/index.ts"

/* A bill that came, and how a utility's bills are made up. */

const opt = Schema.optionalKey

/** More than any home uses of anything, in any unit. */
export const mostUsed = 1_000_000_000

export const Meter = Schema.Struct({
  id: PartId,
  name: Schema.String,
  unit: Schema.String,
  /** What's used on the bill paid in each month, January first. */
  usage: Schema.Array(Schema.Finite)
})
export type Meter = typeof Meter.Type

/** One line of how a bill is worked out. */
export const BillTemplateLine = Schema.Struct({
  id: PartId,
  name: Schema.String,
  basis: Schema.Literals(["usage", "daily", "dailyAndUsage", "fixed", "tax"]),
  /** Cents, with decimals: prices per unit are finer than a cent. */
  perUnit: Schema.Finite,
  perDay: Schema.Finite,
  /** A bill, or a term for what's paid once for one. Below zero for a credit. */
  fixed: Cents,
  /** Of a tax: 0.05 is 5%. */
  rate: Schema.Finite,
  /** For what's used, rather than for delivery and fees. */
  isUsage: Schema.Boolean,
  categoryID: opt(CategoryId),
  /** The meter it's read from, or whose part of the bill it's in. A tax with one is on that meter's lines alone. */
  meterID: opt(PartId),
  /** Left off payments after this day. */
  ends: opt(Day),
  untaxed: opt(Schema.Boolean)
})
export type BillTemplateLine = typeof BillTemplateLine.Type

/** How a bill is worked out, so that one that hasn't come can be estimated. */
export const BillTemplate = Schema.Struct({
  meters: Schema.Array(Meter),
  lines: Schema.Array(BillTemplateLine),
  /** How many a bill usually covers. */
  days: Schema.Finite,
  /** Its prices and its use are worked out again from the bills, each time one comes. */
  followsBills: Schema.Boolean,
  /** The lines it had when its breakdown was removed. Its bills say which of them they're for, so setting it up again brings them back. */
  setAside: opt(Schema.Array(BillTemplateLine))
})
export type BillTemplate = typeof BillTemplate.Type

/** A line of a bill that came. */
export const BillLine = Schema.Struct({
  id: LineId,
  name: Schema.String,
  /** Below zero for a credit. */
  amount: Cents,
  categoryID: opt(CategoryId),
  quantity: opt(Schema.Finite),
  unit: opt(Schema.String),
  /** The template's line it is. Missing: one the template doesn't have, such as a one-off fee. */
  billLineID: opt(PartId),
  itemID: opt(PartId)
})
export type BillLine = typeof BillLine.Type

export const Bill = Schema.Struct({
  id: PartId,
  /** The day on it. */
  date: Day,
  readings: Schema.Array(Schema.Struct({ meterID: PartId, amount: Schema.Finite })),
  lines: Schema.Array(BillLine),
  note: Schema.String,
  /** What it's for, both days counted. */
  from: opt(Day),
  to: opt(Day),
  /** The file it was read from. */
  document: opt(Schema.String)
})
export type Bill = typeof Bill.Type

/** A utility's bills: how the next one is worked out, and those received, oldest first. */
export const Biller = Schema.Struct({
  item: ScheduledItemId,
  template: opt(BillTemplate),
  received: opt(Schema.Array(Bill))
})
export type Biller = typeof Biller.Type

export const totalOfBill = (b: Bill): Cents => Money.sum(b.lines.map((l) => l.amount))
/** How many days it covers, when it says. */
export const daysCovered = ({ from, to }: Pick<Bill, "from" | "to">): number | undefined =>
  from === undefined || to === undefined ? undefined : Days.daysBetween(from, to) + 1
export const readingOf = (b: Bill, meter: PartId): number | undefined => b.readings.find((r) => r.meterID === meter)?.amount
/** What it charged for one of the template's lines. Undefined when it hasn't got it. */
export const chargedFor = (b: Bill, line: PartId): Cents | undefined => {
  const mine = b.lines.filter((l) => l.billLineID === line)
  return mine.length === 0 ? undefined : Money.sum(mine.map((l) => l.amount))
}

/** Whether there's something to work a bill out from. */
export const hasTemplate = (b: Pick<Biller, "template"> | undefined): b is { readonly template: BillTemplate } => (b?.template?.lines.length ?? 0) > 0

/** To a number of decimals, halves away from zero. */
export const toDecimals = (x: number, places: number): number => Math.sign(x) * Math.round(Math.abs(x) * 10 ** places) / 10 ** places
