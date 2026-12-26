import { Result, Schema } from "effect"
import { type Cents, Day, Days, Money } from "../../shared-kernel/index.ts"

/* A receipt file: what was bought, line by line, in a small JSON format that a script or an assistant can write from a photo. */

const opt = Schema.optionalKey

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

/** Each amount goes to the cent on its own, as it's printed. */
export const inCents = (dollars: number): Cents => Money.cents(Money.centsFromDollars(dollars) ?? 0)
/** What was paid. Below zero for a refund. */
export const totalOf = (r: Receipt): Cents => inCents(r.total)

const linesAndTaxes = (r: Receipt): Cents => Money.sum([...r.lines, ...(r.taxes ?? [])].map((l) => inCents(l.amount)))
/** Whether its lines and taxes make up its total, to the cent. */
export const addsUp = (r: Receipt): boolean => linesAndTaxes(r) === totalOf(r)

type Fields = Readonly<Record<string, unknown>>
const isFields = (x: unknown): x is Fields => typeof x === "object" && x !== null && !Array.isArray(x)
const parsed = (text: string): unknown => {
  try {
    return JSON.parse(text)
  } catch {
    return undefined
  }
}
/** Whether a file is a receipt, rather than a statement: any version of one. */
export const isReceiptFile = (text: string): boolean => {
  const found = /^\uFEFF?\s*\{/.test(text) ? parsed(text.replace(/^\uFEFF/, "")) : undefined
  return isFields(found) && found["format"] === formatName
}

type Kind = "text" | "number" | "list" | "group"
const isKind = (x: unknown, kind: Kind): boolean =>
  kind === "text" ? typeof x === "string" : kind === "number" ? typeof x === "number" && Number.isFinite(x) : kind === "list" ? Array.isArray(x) : isFields(x)

/** What's wrong with the fields of one thing, in words. Null is the same as leaving it out. */
const wrongWith = (x: unknown, at: string, needs: Readonly<Record<string, Kind>>, may: Readonly<Record<string, Kind>> = {}): string | undefined => {
  if (!isFields(x)) return `“${at}” has the wrong kind of value.`
  const path = (field: string) => (at === "" ? field : `${at}.${field}`)
  const missing = Object.keys(needs).find((f) => x[f] === undefined || x[f] === null)
  if (missing) return `“${path(missing)}” is missing.`
  const odd = Object.entries({ ...needs, ...may }).find(([f, kind]) => x[f] !== undefined && x[f] !== null && !isKind(x[f], kind))
  return odd && `“${path(odd[0])}” has the wrong kind of value.`
}
const wrongInList = (list: unknown, at: string, needs: Readonly<Record<string, Kind>>, may?: Readonly<Record<string, Kind>>): string | undefined =>
  ((list ?? []) as ReadonlyArray<unknown>).map((x, i) => wrongWith(x, `${at} ${i + 1}`, needs, may)).find((w) => w !== undefined)

const wrongIn = (x: Fields): string | undefined =>
  wrongWith(x, "", { store: "text", date: "text", lines: "list", total: "number" }, { time: "text", taxes: "list", subtotal: "number", payment: "group", source: "text", note: "text" })
  ?? wrongInList(x["lines"], "line", { text: "text", amount: "number" }, { name: "text", quantity: "number", unit: "text", unitPrice: "number", category: "text" })
  ?? wrongInList(x["taxes"], "tax", { name: "text", amount: "number" })
  ?? (x["payment"] ? wrongWith(x["payment"], "payment", {}, { method: "text", last4: "text" }) : undefined)

const withoutNulls = (x: unknown): unknown =>
  Array.isArray(x) ? x.map(withoutNulls) : isFields(x) ? Object.fromEntries(Object.entries(x).flatMap(([k, v]) => (v === null ? [] : [[k, withoutNulls(v)]]))) : x

/** Reads and checks a receipt: its lines and taxes add up to its total, to the cent. Nothing of one that doesn't is taken. */
export const readReceipt = (text: string): Result.Result<Receipt, ReceiptRefusal> => {
  const x = withoutNulls(parsed(text.replace(/^\uFEFF/, "")))
  if (!isFields(x) || x["format"] !== formatName) return refuse("It isn't a receipt file.")
  if (x["version"] !== undefined && x["version"] !== versionRead) return refuse(`It's receipt format version ${String(x["version"])}; this app reads version ${versionRead}.`)
  const wrong = x["version"] === undefined ? "“version” is missing." : wrongIn(x)
  if (wrong) return refuse(`It couldn't be read: ${wrong}`)
  const date = x["date"] as string
  if (Days.fromIso(date) === undefined) return refuse(`It couldn't be read: ${date} isn't a day.`)
  const r = Schema.decodeUnknownSync(Receipt)(x), amounts = [r.total, ...(r.subtotal === undefined ? [] : [r.subtotal]), ...r.lines.map((l) => l.amount), ...(r.taxes ?? []).map((t) => t.amount)]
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
