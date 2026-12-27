import { Result, Schema } from "effect"
import { type Cents, Day, Days, Money, WrittenFile } from "../../shared-kernel/index.ts"

/* A bill file: one bill in a small JSON format that a script or an assistant can write from the bill itself. */

const opt = Schema.optionalKey
const { fieldsOf, wrongInList, wrongWith } = WrittenFile

/** A bill as its file gave it. Amounts here are dollars with decimals, not cents. */
export const BillFile = Schema.Struct({
  format: Schema.String,
  version: Schema.Int,
  /** What the scheduled item it's for is called. */
  biller: Schema.String,
  date: Day,
  from: opt(Day),
  to: opt(Day),
  readings: opt(Schema.Array(Schema.Struct({ meter: opt(Schema.String), amount: Schema.Finite, unit: opt(Schema.String) }))),
  lines: Schema.Array(Schema.Struct({
    /** As on the bill. */
    name: Schema.String,
    /** The template's line it is, where that's called something else. "Meter › Line" says which of two. */
    line: opt(Schema.String),
    amount: Schema.Finite,
    quantity: opt(Schema.Finite),
    unit: opt(Schema.String)
  })),
  /** What this bill charges, without a balance carried forward. */
  total: Schema.Finite,
  source: opt(Schema.String),
  note: opt(Schema.String)
})
export type BillFile = typeof BillFile.Type

export class BillRefusal extends Schema.TaggedError<BillRefusal>()("BillRefusal", { message: Schema.String }) {}
export const refuseBill = (message: string) => Result.fail(new BillRefusal({ message }))

const formatName = "finances-bill", versionRead = 1

/** Each amount goes to the cent on its own, as it's printed. */
export const inCents = (dollars: number): Cents => Money.cents(Money.centsFromDollars(dollars) ?? 0)

/** Whether a file is a bill, rather than a statement: any version of one. */
export const isBillFile = (text: string): boolean => fieldsOf(text, formatName) !== undefined

const wrongIn = (x: WrittenFile.Fields): string | undefined =>
  wrongWith(x, "", { biller: "text", date: "text", lines: "list", total: "number" }, { from: "text", to: "text", readings: "list", source: "text", note: "text" })
  ?? wrongInList(x["lines"], "line", { name: "text", amount: "number" }, { line: "text", quantity: "number", unit: "text" })
  ?? wrongInList(x["readings"], "reading", { amount: "number" }, { meter: "text", unit: "text" })

/** More than any home uses of anything, in any unit. */
const mostUsed = 1_000_000_000

/** A bill put together from what it says, rather than read from a file. */
export const asBill = (b: Omit<BillFile, "format" | "version">): BillFile => ({ format: formatName, version: versionRead, ...b })

/** A bill whose lines add up to its total, to the cent. Nothing of one that doesn't is taken. */
export const checkedBill = (b: BillFile): Result.Result<BillFile, BillRefusal> => {
  if ([b.total, ...b.lines.map((l) => l.amount)].some((a) => Money.centsFromDollars(a) === undefined)) {
    return refuseBill(`It couldn't be read: an amount is past ${Money.formatMoney(inCents(Money.largestDollars), { decimals: false })}.`)
  }
  if ([...(b.readings ?? []).map((r) => r.amount), ...b.lines.map((l) => l.quantity ?? 0)].some((n) => Math.abs(n) > mostUsed)) {
    return refuseBill(`It couldn't be read: something used is past ${mostUsed.toLocaleString("en-CA")}.`)
  }
  const sum = Money.sum(b.lines.map((l) => inCents(l.amount))), total = inCents(b.total)
  const problems = [
    ...(b.biller.trim() === "" ? ["It has no biller."] : []), ...(b.lines.length === 0 ? ["It has no lines."] : []),
    ...(sum === total ? [] : [`Its lines add up to ${Money.formatMoney(sum)}, not the total of ${Money.formatMoney(total)}.`]),
    ...(b.from !== undefined && b.to !== undefined && b.to < b.from ? ["Its period ends before it starts."] : [])
  ]
  return problems.length > 0 ? refuseBill(problems.join(" ")) : Result.succeed(b)
}

/** Reads and checks a bill. */
export const readBill = (text: string): Result.Result<BillFile, BillRefusal> => {
  const x = fieldsOf(text, formatName)
  if (!x) return refuseBill("It isn't a bill file.")
  const version = wrongWith(x, "", { version: "number" })
  if (!version && x["version"] !== versionRead) return refuseBill(`It's bill format version ${String(x["version"])}; this app reads version ${versionRead}.`)
  const wrong = version ?? wrongIn(x)
  if (wrong) return refuseBill(`It couldn't be read: ${wrong}`)
  const odd = [x["date"], x["from"], x["to"]].find((d) => d !== undefined && Days.fromIso(d as string) === undefined)
  if (odd !== undefined) return refuseBill(`It couldn't be read: ${String(odd)} isn't a day.`)
  return checkedBill(Schema.decodeUnknownSync(BillFile)(x))
}
