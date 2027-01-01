import type { Household } from "../contexts/household/index.ts"
import { categoryPath, inDayOrder, register, type RegisterRow } from "../contexts/ledger/index.ts"
import { type Cents, type Day, Days } from "../shared-kernel/index.ts"

/*
 * Every transaction as a spreadsheet, so a person can leave with all of it. One row for each part of a transaction: a split one has a row
 * for each line and one for what they leave over, so the amounts add up by category.
 */

export const csvHeader = [
  "Date", "Account", "Payee", "Amount", "Category", "Line", "Quantity", "Unit", "Memo", "Transfer", "Transaction amount", "Bank balance", "Foreign amount", "Scheduled item", "Needs review", "Source", "Transaction ID"
] as const

/** First in the file, so a spreadsheet reads it as UTF-8. */
const byteOrderMark = "\uFEFF"
const lineEnd = "\r\n"

const quoted = (cell: string): string => (/[,"\n\r]/.test(cell) ? `"${cell.replaceAll("\"", "\"\"")}"` : cell)
/** A spreadsheet runs a cell that starts with one of these. An apostrophe in front keeps it text. */
const asText = (cell: string): string => (/^[=+\-@\t\r]/.test(cell) ? `'${cell}` : cell)
/** "-1234.50": as a spreadsheet reads it, whatever it's set to. */
export const plainAmount = (c: Cents): string => `${c < 0 ? "-" : ""}${Math.trunc(Math.abs(c) / 100)}.${String(Math.abs(c) % 100).padStart(2, "0")}`
const yes = (is: boolean): string => (is ? "Yes" : "No")

const inOrder = (h: Household): ReadonlyArray<RegisterRow> => {
  const at = new Map(h.ledger.accounts.map((a, i) => [a.id, i])), place = (r: RegisterRow): number => at.get(r.account) ?? Infinity
  return inDayOrder(register(h.ledger)).toSorted((a, b) => a.day - b.day || (a.account === b.account ? 0 : place(a) - place(b)))
}

export const transactionsCsv = (h: Household): { readonly text: string; readonly transactions: number } => {
  const path = categoryPath(h.ledger.categories), accounts = new Map(h.ledger.accounts.map((a) => [a.id, a.name])), items = new Map(h.scheduling.items.map((i) => [i.id, i.name])), rows = inOrder(h)
  const cells = rows.flatMap((r) => {
    const { bank, needsReview = false, settles } = r.posting
    return r.parts.map(({ amount, category, line }) => [
      Days.toIso(r.day), asText(accounts.get(r.account) ?? ""), asText(r.payee), plainAmount(amount), asText(category === undefined ? "" : path(category)), asText(line?.name ?? ""), line?.quantity === undefined ? "" : String(line.quantity),
      asText(line?.unit ?? ""), asText(r.memo), yes(r.isMove), plainAmount(r.amount), bank?.balance === undefined ? "" : plainAmount(bank.balance), asText(bank?.foreignAmount ?? ""),
      asText((settles && items.get(settles.item)) ?? ""), yes(needsReview), bank?.fingerprint === undefined ? "Typed in" : "Imported", r.row
    ])
  })
  return { text: byteOrderMark + [csvHeader, ...cells].map((row) => row.map(quoted).join(",") + lineEnd).join(""), transactions: rows.length }
}

export const csvName = (today: Day): string => `Financy transactions ${Days.toIso(today)}.csv`
export const copyName = (today: Day): string => `Financy backup ${Days.toIso(today)}.json`
