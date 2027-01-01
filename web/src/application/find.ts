import type { Household } from "../contexts/household/index.ts"
import { categoryPath, findAccount, type Ledger, lineage, register, type RegisterRow, type RowPart } from "../contexts/ledger/index.ts"
import { type Cents, type Day, Money, remembered, type RowId } from "../shared-kernel/index.ts"

/* Finds recorded transactions, in any account. Every word typed has to be in one somewhere. */

/** A word that's looked for, and the amount it may also be: exactly, or any from so many whole dollars. */
export interface Sought {
  readonly text: string
  readonly amount?: { readonly exact: Cents } | { readonly dollars: number } | undefined
}

export interface Found {
  readonly row: RowId
  readonly day: Day
  readonly payee: string
  readonly amount: Cents
  /** "Rewards Visa · Food › Groceries · a note" */
  readonly detail: string
  /** The line of the receipt that was found, when it isn't by the payment itself. */
  readonly line: { readonly name: string; readonly amount: Cents } | undefined
}

/** Marks on letters that are read the same without them. In other scripts, such as Japanese, they make it another letter. */
const accents = /(?<=[\p{Script=Latin}\p{Script=Greek}\p{Script=Cyrillic}]\p{M}*)\p{M}/gu
/** Lower case and without accents, so "Café" and "CAFE" are both "cafe". A sigma that ends a word is written another way, and is the same letter. */
export const fold = (text: string): string => text.normalize("NFD").replace(accents, "").normalize("NFC").toLowerCase().replaceAll("ς", "σ")

/** Whether every word typed is somewhere in the name, whatever its capitals and accents. Nothing typed is in every name. */
export const isNamed = (name: string, typed: string): boolean => fold(typed).split(/\s+/).every((w) => fold(name).includes(w))

/** What there is to find in each, latest first. Within a day the one recorded last comes first. */
const texts = remembered((ledger: Ledger) => register(ledger).map((row, i) => ({
  row, i, own: fold([row.payee, row.memo, row.posting.bank?.description ?? ""].join("\n")),
  lines: row.parts.flatMap((part) => (part.line ? [{ part, text: fold(part.line.name) }] : []))
})).toSorted((a, b) => b.row.day - a.row.day || b.i - a.i))

const isAmount = ({ amount: sought }: Sought, amount: Cents): boolean =>
  sought !== undefined && ("exact" in sought ? Math.abs(amount) === sought.exact : Math.trunc(Math.abs(amount) / 100) === sought.dollars)

export const mostFound = 200

export const find = (h: Household, words: ReadonlyArray<Sought>): { readonly count: number; readonly found: ReadonlyArray<Found> } => {
  if (words.length === 0) return { count: 0, found: [] }
  const sought = words.map((w) => ({ ...w, text: fold(w.text) }))
  const hits = texts(h.ledger).flatMap(({ lines, own, row }): ReadonlyArray<{ readonly row: RegisterRow; readonly part?: RowPart }> => {
    // The words the payment itself has not, each in one of its lines.
    const inLines = sought.filter((w) => !own.includes(w.text) && !isAmount(w, row.amount))
      .map((w) => lines.find((l) => l.text.includes(w.text) || isAmount(w, l.part.amount)))
    if (inLines.includes(undefined)) return []
    return [{ row, ...(inLines[0] ? { part: inLines[0].part } : {}) }]
  })
  const path = categoryPath(h.ledger.categories), up = lineage(h.ledger.categories)
  const under = ({ category, isMove, parts }: RegisterRow, part?: RowPart): string => {
    const only = part ? part.category : category ?? (parts.length === 1 ? parts[0]?.category : undefined)
    if (isMove) return "Transfer"
    if (part || parts.length < 2) return only === undefined ? "No category" : path(only) || "No category"
    return [...new Set(parts.map((p) => (p.category === undefined ? undefined : up(p.category)[0]?.name) ?? "No category"))].join(", ")
  }
  return {
    count: hits.length,
    found: hits.slice(0, mostFound).map(({ part, row }) => ({
      row: row.row, day: row.day, payee: row.payee, amount: row.amount,
      detail: [findAccount(h.ledger, row.account)?.name ?? "An account that's gone", under(row, part), row.memo].filter((w) => w).join(" · "),
      line: part?.line && { name: part.line.name, amount: part.amount }
    }))
  }
}

/** "12 transactions, newest first" */
export const foundWords = (count: number): string =>
  count > mostFound
    ? `The newest ${mostFound} of ${count.toLocaleString("en")} transactions. Type more to narrow it down.`
    : `${count} transaction${count === 1 ? "" : "s"}, newest first`
export const nothingTyped =
  `Every account's transactions, newest first. Type a payee, a note, or an amount like 42.17, or 42 for any amount from ${Money.formatMoney(Money.cents(4200))} to ${Money.formatMoney(Money.cents(4299))}.`
