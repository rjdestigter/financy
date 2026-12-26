import type { Cents } from "../../shared-kernel/index.ts"
import { amountIn, cell, dayIn, figure, hasLetters, isDay, type Row, separatorOf, table, tidy } from "./cells.ts"
import { amountOf, type CsvLayout, isInOrder, type Run, runOf } from "./csv-layout.ts"
import type { Doubt } from "./file-row.ts"

/*
 * Which column of a bank's CSV holds what: from its names where it has them, and from what's in the columns where it
 * doesn't. What neither can settle is said, never guessed past.
 */

export interface CsvGuess {
  readonly layout: CsvLayout
  readonly doubts: ReadonlySet<Doubt>
  /**
   * With one column of amounts and a balance: whether the balance falls as the amounts written as positive come in. Missing
   * when nothing says, or it fits both ways.
   */
  readonly isBalanceOpposite?: boolean
}

/** The layout with its one column of amounts read one way. The balance turns round with it when it runs against them. */
export const readingPositiveAs = (into: "moneyIn" | "moneyOut", { isBalanceOpposite, layout }: Pick<CsvGuess, "isBalanceOpposite" | "layout">): CsvLayout => {
  const isFlipped = into === "moneyOut"
  const runsAgainst = isBalanceOpposite ?? (layout.amountFlipped ?? false) !== (layout.balanceFlipped ?? false)
  return { ...layout, amountFlipped: isFlipped, balanceFlipped: isFlipped !== runsAgainst }
}

// ── The table ───────────────────────────────────────────────────────────────────────────────────────────────────────

const words = {
  account: ["account", "compte", "card", "carte", "folio"], notAccount: ["balance", "solde", "amount", "montant"], number: ["number", "numero"], type: ["type"],
  out: ["debit", "withdraw", "retrait", "paid out", "money out"], into: ["credit", "deposit", "depot", "paid in", "money in"],
  balance: ["balance", "solde"], amount: ["amount", "montant", "cad"], posted: ["post"], date: ["date"],
  description: ["description"], payee: ["payee", "merchant", "name", "detail", "libelle", "narrative", "particulars"]
} as const
type Meaning = keyof typeof words

interface Sheet {
  readonly names: ReadonlyArray<string> | undefined
  readonly isNamed: (column: number, ...as: ReadonlyArray<Meaning>) => boolean
  readonly date: number
  /** Its transactions: the rows with a date. */
  readonly rows: ReadonlyArray<Row>
  readonly width: number
  /** Columns that hold dates, whichever was picked. */
  readonly dates: ReadonlySet<number>
}

const upTo = (n: number): ReadonlyArray<number> => Array.from({ length: n }, (_, i) => i)
/** The first with the most of something. */
const most = <T>(all: ReadonlyArray<T>, of: (x: T) => number): T | undefined =>
  all.reduce<{ readonly it: T; readonly n: number } | undefined>((best, it) => {
    const n = of(it)
    return best === undefined || n > best.n ? { it, n } : best
  }, undefined)?.it

const sheetOf = (all: ReadonlyArray<Row>): Sheet | undefined => {
  const widest = Math.max(0, ...all.map((r) => r.length)), long = all.filter((r) => r.length >= 3)
  if (widest < 3) return undefined
  const dated = upTo(widest).map((c) => long.filter((r) => isDay(cell(r, c))).length)
  // The column where the most rows hold a date. Those rows are the transactions.
  const likely = most(upTo(widest), (c) => dated[c]!)!
  if (dated[likely] === 0) return undefined
  const first = all.findIndex((r) => r.length >= 3 && isDay(cell(r, likely)))
  // The row above the first is their names when it's all words.
  const above = all[first - 1] ?? []
  const hasNames = above.length >= 3 && above.filter(hasLetters).length >= 2 && !above.some((c) => isDay(c) || figure(c) !== undefined)
  const names = hasNames ? above.map(tidy) : undefined
  const isNamed: Sheet["isNamed"] = (c, ...as) => as.some((a) => words[a].some((w) => names?.[c]?.includes(w)))
  // By name it's one called a date, and of two the day it posted. Never the account: a number of eight digits can read as a date.
  const rank = (c: number): number => (isNamed(c, "posted") ? 2 : isNamed(c, "date") ? 1 : 0) * (long.length + 1) + dated[c]!
  const date = names ? most(upTo(widest).filter((c) => dated[c]! > 0 && !isNamed(c, "account")), rank) ?? likely : likely
  const rows = all.slice(first).filter((r) => r.length >= 3 && isDay(cell(r, date)))
  if (rows.length === 0) return undefined
  const width = Math.max(...rows.map((r) => r.length))
  return {
    names, isNamed, date, rows, width,
    dates: new Set([date, ...upTo(width).filter((c) => dated[c]! * 2 > rows.length && !isNamed(c, "account"))])
  }
}

/** What's known of a column from the transactions. */
interface Column {
  readonly filled: number
  readonly negatives: number
  readonly withLetters: number
  readonly length: number
  readonly values: ReadonlySet<string>
  /** Everything in it is a number. */
  readonly isNumeric: boolean
  readonly isMostlyNumeric: boolean
  /** Amounts: all numbers, and nearly all written with cents. */
  readonly isMoney: boolean
}
const columnOf = (rows: ReadonlyArray<Row>, c: number): Column => {
  const cells = rows.map((r) => cell(r, c)).filter((v) => v !== ""), figures = cells.map(figure).filter((f) => f !== undefined)
  const isNumeric = figures.length === cells.length
  return {
    filled: cells.length, isNumeric, isMostlyNumeric: figures.length * 2 > cells.length, negatives: figures.filter((f) => (f.cents ?? 0) < 0).length, withLetters: cells.filter(hasLetters).length,
    length: cells.reduce((n, v) => n + v.length, 0), values: new Set(cells),
    isMoney: cells.length > 0 && isNumeric && figures.filter((f) => f.decimals === 2).length * 5 >= cells.length * 4
  }
}

// ── The columns ─────────────────────────────────────────────────────────────────────────────────────────────────────

type Amounts = Pick<CsvLayout, "amount" | "credit" | "debit">
interface Named extends Amounts {
  readonly balance?: number
  readonly account?: number
  readonly taken: ReadonlySet<number>
}

const byName = ({ dates, isNamed, names, rows, width }: Sheet, columns: ReadonlyArray<Column>): Named => {
  if (!names) return { taken: dates }
  const free = upTo(width).filter((c) => !dates.has(c)), accounts = free.filter((c) => isNamed(c, "account") && !isNamed(c, "notAccount"))
  const account = accounts.find((c) => isNamed(c, "number")) ?? accounts.find((c) => !isNamed(c, "type")) ?? accounts[0]
  // A column called an amount needn't be written with cents. It does need to hold numbers.
  const meaning = (c: number): "amount" | "balance" | "credit" | "debit" | undefined => {
    const isOut = isNamed(c, "out"), isIn = isNamed(c, "into"), isFilled = columns[c]!.filled > 0
    if (isNamed(c, "balance")) return "balance"
    // "Debit/Credit" is one column of signed amounts.
    if (isOut && isIn && isFilled) return "amount"
    return isOut ? "debit" : isIn ? "credit" : isNamed(c, "amount") && isFilled ? "amount" : undefined
  }
  const others = free.filter((c) => !accounts.includes(c)), numeric = others.filter((c) => columns[c]!.isNumeric), mostly = others.filter((c) => columns[c]!.isMostlyNumeric)
  // Something in it that isn't a number doesn't make it another column: read, that row is named, where a column left out would lose it.
  const first = (as: ReturnType<typeof meaning>) => numeric.find((c) => meaning(c) === as) ?? mostly.find((c) => meaning(c) === as)
  /** The other half of a pair, whatever is written in it, when it's filled only where the first half isn't. */
  const besides = (half: number | undefined, as: "credit" | "debit") =>
    half === undefined ? undefined : others.find((c) => meaning(c) === as && rows.every((r) => cell(r, c) === "" || cell(r, half) === ""))
  const [amount, balance, into, out] = [first("amount"), first("balance"), first("credit"), first("debit")]
  const credit = into ?? besides(out, "credit"), debit = out ?? besides(into, "debit")
  // One each way beats a single one, should a file have both.
  const isPair = debit !== undefined || credit !== undefined
  return {
    ...(debit === undefined ? {} : { debit }), ...(credit === undefined ? {} : { credit }), ...(isPair || amount === undefined ? {} : { amount }),
    ...(balance === undefined ? {} : { balance }), ...(account === undefined ? {} : { account }),
    taken: new Set([...dates, ...accounts, ...[amount, balance, credit, debit].filter((c) => c !== undefined)])
  }
}

/** Two side by side, never negative nor both filled on one row, are money out and money in. Otherwise the first with a minus in it. */
const byContent = (rows: ReadonlyArray<Row>, columns: ReadonlyArray<Column>, money: ReadonlyArray<number>): Amounts | undefined => {
  const isNothing = (r: Row, c: number) => (amountIn(cell(r, c)) ?? 0) === 0
  const out = money.find((c) => money.includes(c + 1) && columns[c]!.negatives === 0 && columns[c + 1]!.negatives === 0 && rows.every((r) => isNothing(r, c) || isNothing(r, c + 1)))
  if (out !== undefined) return { debit: out, credit: out + 1 }
  const amount = money.find((c) => columns[c]!.negatives > 0) ?? money[0]
  return amount === undefined ? undefined : { amount }
}

const dateOrderOf = (rows: ReadonlyArray<Row>, date: number): { readonly dateOrder: CsvLayout["dateOrder"]; readonly isOpen: boolean } => {
  const read = (order: CsvLayout["dateOrder"]) => rows.map((r) => dayIn(cell(r, date), order))
  const [months, days] = [read("monthFirst"), read("dayFirst")], [asMonths, asDays] = [months.filter((d) => d !== undefined), days.filter((d) => d !== undefined)]
  if (asMonths.length !== asDays.length) return { dateOrder: asMonths.length > asDays.length ? "monthFirst" : "dayFirst", isOpen: false }
  // Both read. A statement runs in order, which only one of them may keep. Failing that, month first, as most Canadian banks write it.
  return { dateOrder: !isInOrder(asMonths) && isInOrder(asDays) ? "dayFirst" : "monthFirst", isOpen: months.some((d, i) => d !== days[i]) }
}

/** By name, or the one with the most to say: one that repeats a few words says little, and one that never changes nothing. */
const descriptionOf = ({ isNamed, rows, width }: Sheet, columns: ReadonlyArray<Column>, taken: ReadonlySet<number>): ReadonlyArray<number> | undefined => {
  const isWorded = (c: number) => columns[c]!.filled > 0 && columns[c]!.withLetters * 2 > columns[c]!.filled
  const weight = (c: number): number => {
    const { filled, length, values } = columns[c]!, each = length / filled
    return rows.length >= 2 && values.size === 1 ? each / 20 : rows.length >= 4 ? (each * values.size) / filled : each
  }
  const free = upTo(width).filter((c) => !taken.has(c)), worded = free.filter(isWorded)
  const main = worded.find((c) => isNamed(c, "description")) ?? worded.find((c) => isNamed(c, "payee")) ?? most(worded, weight)
  if (main === undefined) return undefined
  // "Description 1" and "Description 2" are read together, also when the second is empty this time.
  return isNamed(main, "description") ? [main, ...free.filter((c) => c !== main && isNamed(c, "description") && (isWorded(c) || columns[c]!.filled === 0))] : [main]
}

// ── The guess ───────────────────────────────────────────────────────────────────────────────────────────────────────

/** Undefined when it isn't a table of transactions: no dates, no amounts, or nothing that describes them. */
export const guessLayout = (text: string): CsvGuess | undefined => {
  const separator = separatorOf(text), sheet = sheetOf(table(text, separator))
  if (!sheet) return undefined
  const { date, names, rows, width } = sheet, columns = upTo(width).map((c) => columnOf(rows, c))
  const named = byName(sheet, columns), money = upTo(width).filter((c) => !named.taken.has(c) && columns[c]!.isMoney)
  const isByName = named.amount !== undefined || named.debit !== undefined || named.credit !== undefined
  const found = isByName ? named : byContent(rows, columns, money)
  if (!found) return undefined
  const { dateOrder, isOpen } = dateOrderOf(rows, date)

  // Which way they run, from the first account whose dates differ: with several, one follows the other.
  const owners = rows.map((r) => (named.account === undefined ? "" : cell(r, named.account)))
  const starts = new Set(upTo(rows.length).filter((i) => i > 0 && owners[i] !== owners[i - 1]))
  const days = rows.map((r) => dayIn(cell(r, date), dateOrder)), bounds = [0, ...starts, rows.length]
  const isOldestFirst = bounds.slice(1).flatMap((end, i) => {
    const [a, b] = [days[bounds[i]!], days[end - 1]]
    return a !== undefined && b !== undefined && a !== b ? [a < b] : []
  })[0]

  const layoutOf = (amounts: Amounts): CsvLayout => ({ separator, ...(names ? { header: names } : {}), width, date, dateOrder, description: [], ...amounts })
  const amountsOf = ({ amount, credit, debit }: Amounts) => ({
    ...(amount === undefined ? {} : { amount }), ...(credit === undefined ? {} : { credit }), ...(debit === undefined ? {} : { debit })
  })
  const valuesOf = (amounts: Amounts): ReadonlyArray<Cents | undefined> => rows.map((r) => amountOf(layoutOf(amounts), r))
  const run = (amounts: Amounts, balance: number | undefined): Run | undefined =>
    balance === undefined ? undefined : runOf(valuesOf(amounts), rows.map((r) => amountIn(cell(r, balance))), { isOldestFirst, starts })
  const columnsOf = ({ amount, credit, debit }: Amounts) => [amount, credit, debit].filter((c) => c !== undefined)
  const balance = named.balance ?? money.find((c) => !columnsOf(found).includes(c) && run(amountsOf(found), c) !== undefined)

  // One column of amounts, none negative, beside an empty one: likely one of a pair whose other half has nothing this time.
  // The balance says which half it is, as it falls when money goes out. As one column, a later file's other half would go unread.
  const spoken = new Set([...named.taken, ...columnsOf(found), ...(balance === undefined ? [] : [balance])])
  const isEmpty = (c: number) => c >= 0 && c < width && !spoken.has(c) && columns[c]!.filled === 0
  const lone = !isByName && found.amount !== undefined && columns[found.amount]!.negatives === 0 ? found.amount : undefined
  const runsAgainst = run(amountsOf(found), balance)?.isOpposite
  const paired: Amounts | undefined = lone === undefined ? undefined
    : runsAgainst === true && isEmpty(lone + 1) ? { debit: lone, credit: lone + 1 }
    : runsAgainst === false && isEmpty(lone - 1) ? { debit: lone - 1, credit: lone } : undefined
  const amounts = paired ?? amountsOf(found), itsRun = run(amounts, balance), isOpposite = itsRun?.isOpposite ?? false

  // Most of a statement is money going out, so when most are positive the file writes that as positive. That's a guess.
  const signed = amounts.amount === undefined ? [] : valuesOf(amounts).filter((c) => c !== undefined && c !== 0)
  const positive = signed.filter((c) => c! > 0).length, isFlipped = positive * 2 > signed.length

  const taken = new Set([...spoken, ...columnsOf(amounts)])
  // Without names, the account is a column with the same few on every row, each like an account's or a card's number.
  const account = named.account ?? (names ? undefined : upTo(width).find((c) => {
    const { filled, isMoney, values } = columns[c]!
    return !taken.has(c) && !isMoney && filled * 5 >= rows.length * 4 && values.size <= 3 && [...values].every((v) => v.includes("*") || v.replace(/\P{N}/gu, "").length >= 4)
  }))
  const description = descriptionOf(sheet, columns, new Set([...taken, ...(account === undefined ? [] : [account])]))
  if (!description) return undefined
  const open: ReadonlyArray<Doubt> = [
    ...(isOpen ? ["dateOrder" as const] : []),
    ...(amounts.amount !== undefined && positive * 2 >= signed.length ? ["sign" as const] : []),
    ...(lone !== undefined && !paired && (isEmpty(lone + 1) || isEmpty(lone - 1)) ? ["columns" as const] : [])
  ]
  return {
    layout: {
      ...layoutOf(amounts), description, ...(balance === undefined ? {} : { balance }), ...(account === undefined ? {} : { account }),
      amountFlipped: isFlipped, balanceFlipped: isFlipped !== isOpposite
    },
    doubts: new Set(open),
    ...(amounts.amount !== undefined && itsRun?.isSure ? { isBalanceOpposite: isOpposite } : {})
  }
}
