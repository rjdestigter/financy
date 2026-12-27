import { Result, Schema } from "effect"
import { type Cents, Day, Days, Money, WrittenFile } from "../../shared-kernel/index.ts"

/* A receipt file: what was bought, line by line, in a small JSON format that a script or an assistant can write from a photo. */

const opt = Schema.optionalKey
const { fieldsOf, wrongInList, wrongWith } = WrittenFile

export const ReceiptLine = Schema.Struct({
  /** As printed. */
  text: Schema.String,
  amount: Schema.Finite,
  /** In plain words. It finds or makes the item. */
  name: opt(Schema.String),
  quantity: opt(Schema.Finite),
  unit: opt(Schema.String),
  unitPrice: opt(Schema.Finite),
  /** A category's name or path, as text. */
  category: opt(Schema.String)
})
export type ReceiptLine = typeof ReceiptLine.Type

/** A receipt as its file gave it. Amounts here are dollars with decimals, not cents. */
export const Receipt = Schema.Struct({
  format: Schema.String,
  version: Schema.Int,
  store: Schema.String,
  date: Day,
  time: opt(Schema.String),
  lines: Schema.Array(ReceiptLine),
  taxes: opt(Schema.Array(Schema.Struct({ name: Schema.String, amount: Schema.Finite }))),
  subtotal: opt(Schema.Finite),
  total: Schema.Finite,
  payment: opt(Schema.Struct({ method: opt(Schema.String), last4: opt(Schema.String) })),
  source: opt(Schema.String),
  note: opt(Schema.String)
})
export type Receipt = typeof Receipt.Type

export class ReceiptRefusal extends Schema.TaggedError<ReceiptRefusal>()("ReceiptRefusal", { message: Schema.String }) {}
const refuse = (message: string) => Result.fail(new ReceiptRefusal({ message }))

const formatName = "finances-receipt", versionRead = 1
/** What a receipt that didn't come as a file says of its format. */
export const asReceipt = (r: Omit<Receipt, "format" | "version">): Receipt => ({ format: formatName, version: versionRead, ...r })

/** Each amount goes to the cent on its own, as it's printed. */
export const inCents = (dollars: number): Cents => Money.cents(Money.centsFromDollars(dollars) ?? 0)
/** What was paid. Below zero for a refund. */
export const totalOf = (r: Receipt): Cents => inCents(r.total)

const linesAndTaxes = (r: Receipt): Cents => Money.sum([...r.lines, ...(r.taxes ?? [])].map((l) => inCents(l.amount)))
/** Whether its lines and taxes make up its total, to the cent. */
export const addsUp = (r: Receipt): boolean => linesAndTaxes(r) === totalOf(r)

/** Whether a file is a receipt, rather than a statement: any version of one. */
export const isReceiptFile = (text: string): boolean => fieldsOf(text, formatName) !== undefined

const wrongIn = (x: WrittenFile.Fields): string | undefined =>
  wrongWith(x, "", { store: "text", date: "text", lines: "list", total: "number" }, { time: "text", taxes: "list", subtotal: "number", payment: "group", source: "text", note: "text" })
  ?? wrongInList(x["lines"], "line", { text: "text", amount: "number" }, { name: "text", quantity: "number", unit: "text", unitPrice: "number", category: "text" })
  ?? wrongInList(x["taxes"], "tax", { name: "text", amount: "number" })
  ?? (x["payment"] ? wrongWith(x["payment"], "payment", {}, { method: "text", last4: "text" }) : undefined)

/** A receipt whose lines and taxes add up to its total, to the cent. Nothing of one that doesn't is taken. */
export const checkedReceipt = (r: Receipt): Result.Result<Receipt, ReceiptRefusal> => {
  const amounts = [r.total, ...(r.subtotal === undefined ? [] : [r.subtotal]), ...r.lines.map((l) => l.amount), ...(r.taxes ?? []).map((t) => t.amount)]
  if (amounts.some((a) => Money.centsFromDollars(a) === undefined)) {
    return refuse(`It couldn't be read: an amount is past ${Money.formatMoney(inCents(Money.largestDollars), { decimals: false })}.`)
  }
  const sum = linesAndTaxes(r)
  const problems = [
    ...(r.store.trim() === "" ? ["It has no store."] : []), ...(r.lines.length === 0 ? ["It has no lines."] : []),
    ...(sum === totalOf(r) ? [] : [`Its lines and taxes add up to ${Money.formatMoney(sum)}, not the total of ${Money.formatMoney(totalOf(r))}.`])
  ]
  return problems.length > 0 ? refuse(problems.join(" ")) : Result.succeed(r)
}

/** Reads and checks a receipt. */
export const readReceipt = (text: string): Result.Result<Receipt, ReceiptRefusal> => {
  const x = fieldsOf(text, formatName)
  if (!x) return refuse("It isn't a receipt file.")
  const version = wrongWith(x, "", { version: "number" })
  if (!version && x["version"] !== versionRead) return refuse(`It's receipt format version ${String(x["version"])}; this app reads version ${versionRead}.`)
  const wrong = version ?? wrongIn(x)
  if (wrong) return refuse(`It couldn't be read: ${wrong}`)
  const date = x["date"] as string
  if (Days.fromIso(date) === undefined) return refuse(`It couldn't be read: ${date} isn't a day.`)
  return checkedReceipt(Schema.decodeUnknownSync(Receipt)(x))
}
