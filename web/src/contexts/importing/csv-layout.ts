import { Result, Schema } from "effect"
import { type Cents, type Day, Money } from "../../shared-kernel/index.ts"
import { amountIn, cell, dayIn, figure, hasLetters, isWrittenAsDay, namesAMonth, type Row, type Separator, separators, sheetIn, tidy } from "./cells.ts"
import { cutOff, type FileRow, illegible, misdated, oneSpaced, type Read, runningOn } from "./file-row.ts"

const opt = Schema.optionalKey
const Column = Schema.Int

/** How a bank lays out its CSV. Columns count from 0. */
export const CsvLayout = Schema.Struct({
  separator: Schema.String,
  /** Its names, tidied, where it has any. */
  header: opt(Schema.Array(Schema.String)),
  width: Schema.Int,
  date: Column,
  dateOrder: Schema.Literals(["monthFirst", "dayFirst"]),
  /** Read together, in this order. */
  description: Schema.Array(Column),
  /** One column of amounts, or one for money out and one for money in. */
  amount: opt(Column),
  debit: opt(Column),
  credit: opt(Column),
  balance: opt(Column),
  account: opt(Column),
  /** Money out is written as positive. */
  amountFlipped: opt(Schema.Boolean),
  /** Money owed is written as positive. */
  balanceFlipped: opt(Schema.Boolean)
})
export type CsvLayout = typeof CsvLayout.Type

// ── A running balance ───────────────────────────────────────────────────────────────────────────────────────────────

/** How a column of balances moves with the amounts beside it. */
export interface Run {
  readonly isOldestFirst: boolean
  /** Money owed, written as positive: it falls as money comes in. */
  readonly isOpposite: boolean
  /** No other reading that fits as well says otherwise about that. */
  readonly isSure: boolean
}
type Figures = ReadonlyArray<Cents | undefined>

/** In the order they're preferred when more than one fits as well, as with equal amounts on one day. */
const readings = [
  { isOldestFirst: true, isOpposite: false }, { isOldestFirst: false, isOpposite: false },
  { isOldestFirst: true, isOpposite: true }, { isOldestFirst: false, isOpposite: true }
] as const

/**
 * Whether the balances run with the amounts, for at least 4 steps in 5. Oldest first, each is the one above and this row's
 * amount; newest first, the one above is this one and the amount above. `starts` are rows another account begins at.
 */
export const runOf = (
  amounts: Figures, balances: Figures,
  { isOldestFirst, isSettled = false, starts = new Set() }: {
    /** Known from the dates. */
    readonly isOldestFirst?: boolean | undefined
    /** The signs are right already, so it can't move the other way. */
    readonly isSettled?: boolean
    readonly starts?: ReadonlySet<number>
  } = {}
): Run | undefined => {
  const steps = amounts.flatMap((here, i) => {
    const above = amounts[i - 1], before = balances[i - 1], after = balances[i]
    return i === 0 || starts.has(i) || here === undefined || above === undefined || before === undefined || after === undefined ? []
      : [{ step: Money.subtract(after, before), here, above }]
  })
  const fits = readings.filter((r) => (isOldestFirst === undefined || r.isOldestFirst === isOldestFirst) && !(isSettled && r.isOpposite)).map((r) => ({
    ...r,
    hits: steps.filter(({ above, here, step }) => step === (r.isOldestFirst ? (r.isOpposite ? -here : here) : r.isOpposite ? above : -above)).length
  }))
  const most = Math.max(0, ...fits.map((r) => r.hits)), best = fits.filter((r) => r.hits === most)
  const [pick] = best
  if (!pick || most === 0 || most * 5 < steps.length * 4) return undefined
  return { isOldestFirst: pick.isOldestFirst, isOpposite: pick.isOpposite, isSure: best.every((r) => r.isOpposite === pick.isOpposite) }
}

// ── Reading by a layout ─────────────────────────────────────────────────────────────────────────────────────────────

/** Its amount as it's kept here, money in above zero. Undefined when the row has none that can be read. */
export const amountOf = ({ amount, amountFlipped, credit, debit }: CsvLayout, row: Row): Cents | undefined => {
  if (amount !== undefined) {
    const cents = amountIn(cell(row, amount))
    return cents !== undefined && amountFlipped ? Money.negate(cents) : cents
  }
  const out = debit === undefined ? "" : cell(row, debit), into = credit === undefined ? "" : cell(row, credit)
  if (out === "" && into === "") return undefined
  const paid = out === "" ? Money.zero : amountIn(out), received = into === "" ? Money.zero : amountIn(into)
  // Some banks put a minus on what went out. It's money out either way.
  return paid === undefined || received === undefined ? undefined : Money.cents(Math.abs(received) - Math.abs(paid))
}

export type Unnumbered = Omit<FileRow, "index">
type Line =
  | { readonly kind: "row"; readonly row: Unnumbered; readonly width: number }
  /** An amount without a day that exists. */
  | { readonly kind: "misdated"; readonly name: string; readonly written: string }
  | { readonly kind: "unread" }
  /** A day, and something that isn't an amount where one goes. */
  | { readonly kind: "garbled"; readonly name: string; readonly written: string }
  /** A day, and then it stops before its amount. */
  | { readonly kind: "cut"; readonly name: string }
  /** Laid out some other way, so the whole file is. */
  | { readonly kind: "other" }

/** Only digits and what stands between those of a date or a time. */
const isDateLike = (text: string): boolean => /^[\p{N}/\-. :T]+$/u.test(text)

const lineOf = (layout: CsvLayout, used: ReadonlySet<number>, row: Row, name: string): Line => {
  const { account, balance, balanceFlipped, date, dateOrder, description, header, width } = layout
  const written = cell(row, date), day = dayIn(written, dateOrder), cents = amountOf(layout, row)
  const amounts = [layout.amount, layout.debit, layout.credit].filter((c) => c !== undefined)
  // Without names to go by, a row that's wider, or that stops short of a column that's read, says it's another layout.
  const isWidthOff = header === undefined && (row.length > width || row.length <= Math.max(...used))
  if (day === undefined) {
    const isMeant = isDateLike(written) || namesAMonth(written)
    if (isMeant && isWidthOff) return { kind: "other" }
    // One that was cut off, or says no amount that can be read, is a transaction too.
    if (isWrittenAsDay(written) && cents === undefined) {
      if (amounts.some((c) => cell(row, c) !== "")) return { kind: "misdated", name, written }
      if (row.length <= Math.max(...amounts)) return { kind: "cut", name }
    }
    // Under its own names, whatever is described and has an amount is a transaction. A total has no description.
    const isDescribed = header !== undefined && description.some((c) => c !== date && cell(row, c) !== "")
    return (written === "" || isMeant || isDescribed) && cents !== undefined && !isWidthOff ? { kind: "misdated", name, written } : { kind: "unread" }
  }
  if (isWidthOff) return { kind: "other" }
  if (cents === undefined) {
    // An amount where the layout doesn't look, or more than money here can be: leaving it out would lose it without a word.
    const isMissed = row.some((c, i) => {
      const read = figure(c)
      return read !== undefined && (used.has(i) ? i !== date && read.cents === undefined && !description.includes(i) && i !== account : read.decimals === 2)
    })
    if (isMissed) return { kind: "other" }
    const garbled = amounts.map((c) => cell(row, c)).find((w) => w !== "" && amountIn(w) === undefined)
    if (garbled !== undefined) return { kind: "garbled", name, written: garbled }
    return row.length <= Math.max(...amounts) ? { kind: "cut", name } : { kind: "unread" }
  }
  const after = balance === undefined ? "" : cell(row, balance), left = amountIn(after)
  if (after !== "" && left === undefined) return { kind: "garbled", name, written: after }
  const words = description.map((c) => cell(row, c)).filter((w) => w !== "").join(" ")
    // With nothing there, it's called by whatever else it says.
    || row.filter((c, i) => !used.has(i) && hasLetters(c)).reduce((best, c) => (c.length > best.length ? c : best), "")
  return {
    kind: "row", width: row.length,
    row: {
      accountText: account === undefined ? "" : cell(row, account), day, description: oneSpaced(words), amount: cents,
      ...(left === undefined ? {} : { balance: balanceFlipped ? Money.negate(left) : left })
    }
  }
}

/** Newest first, one account at a time: a file can hold several, one after the other. Dates say which way they run, or on a single day the balance does. */
export const numbered = (rows: ReadonlyArray<Unnumbered>): ReadonlyArray<FileRow> => {
  const places = new Map<Unnumbered, number>()
  for (const mine of Map.groupBy(rows, (r) => r.accountText).values()) {
    const first = mine[0]!.day, last = mine.at(-1)!.day
    const isOldestFirst = first === last ? runOf(mine.map((r) => r.amount), mine.map((r) => r.balance), { isSettled: true })?.isOldestFirst ?? false : first < last
    for (const r of isOldestFirst ? mine.toReversed() : mine) places.set(r, places.size)
  }
  return rows.map((r) => ({ ...r, index: places.get(r)! }))
}

/** The rows of a file laid out this way. Undefined when it isn't. It's refused when it is, but a row with an amount has no real date. */
export const readByLayout = (layout: CsvLayout, text: string): Read<ReadonlyArray<FileRow> | undefined> => {
  const { account, amount, balance, credit, date, debit, description, header, width } = layout, not = Result.succeed(undefined)
  if (!(separators as ReadonlyArray<string>).includes(layout.separator)) return not
  const { rows: all, runsOn } = sheetIn(text, layout.separator as Separator)
  const top = header === undefined ? -1 : all.slice(0, 30).findIndex((r) => r.length === header.length && r.every((c, i) => tidy(c) === header[i]))
  if (header !== undefined && top < 0) return not
  const used = new Set([date, ...description, amount, debit, credit, balance, account].filter((c) => c !== undefined))
  // Rows are called by their place in the file, its names and what's above them included.
  const lines = all.flatMap((r, i) => (i > top && (r.length >= 3 || dayIn(cell(r, date), layout.dateOrder) !== undefined || isWrittenAsDay(cell(r, date))) ? [lineOf(layout, used, r, `Row ${i + 1}`)] : []))
  if (lines.some((l) => l.kind === "other")) return not
  const read = lines.filter((l) => l.kind === "row"), wrong = lines.find((l) => l.kind === "misdated")
  const refused = wrong && misdated(wrong.name, wrong.written)
  // Under its own names it is laid out this way, even when not one date is real.
  if (refused && header !== undefined && read.length === 0) return refused
  const looked = lines.length - lines.filter((l) => l.kind === "misdated").length
  if (read.length === 0 || read.length * 5 < looked * 4) return not
  if (header === undefined && Math.max(...read.map((l) => l.width)) !== width) return not
  if (runsOn !== undefined) return runningOn(`row ${runsOn}`)
  // Left out, it would be money gone without a word.
  const garbled = lines.find((l) => l.kind === "garbled")
  if (garbled) return illegible(garbled.name, garbled.written)
  const cut = lines.find((l) => l.kind === "cut")
  if (cut) return cutOff(cut.name)
  return refused ?? Result.succeed(numbered(read.map((l) => l.row)))
}

/** Whether they run in order, one way or the other. */
export const isInOrder = (days: ReadonlyArray<Day>): boolean =>
  days.every((d, i) => i === 0 || days[i - 1]! <= d) || days.every((d, i) => i === 0 || days[i - 1]! >= d)
