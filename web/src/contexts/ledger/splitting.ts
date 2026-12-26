import { type CatalogueItemId, type CategoryId, type LineId, Money, type ReceiptId, type RowId } from "../../shared-kernel/index.ts"
import { isFiled, madeUpOf } from "./as-the-bank-has.ts"
import { accountPostings, type AccountPosting, type Line, postingFor, type RecordedEntry, type RowPart } from "./entry.ts"
import { registerRows } from "./register.ts"
import { filingOf, type TypedLine } from "./typed-in.ts"

/* A payment in the lines of its receipt, and out of them again. */

export interface ReceiptSplit {
  readonly row: RowId
  readonly receipt: ReceiptId
  /** They make up the whole of it. */
  readonly lines: ReadonlyArray<TypedLine>
  /** Where all of it goes, if nothing says that yet. */
  readonly category: CategoryId | undefined
  /** Its note, if it has none. */
  readonly note: string
  /** Someone asked for it, so what a rule filed is looked at too. */
  readonly isLookedAt: boolean
}

/** What has a category waits for no one, and what lost it waits again. One that was looked at and left without stays that way. */
const awaiting = (before: RecordedEntry, entry: RecordedEntry): RecordedEntry => {
  const isDone = isFiled(registerRows(entry)[0]!), wasDone = isFiled(registerRows(before)[0]!)
  return { ...entry, postings: entry.postings.map((p) => {
    if (p.to !== "account") return p
    const { needsReview: _, ...posting } = p
    return isDone ? posting : wasDone ? { ...posting, needsReview: true } : p
  }) }
}

/** A payment as its receipt has it, line by line. It keeps the category it has. */
export const splitBy = (entry: RecordedEntry, posting: AccountPosting, { category, isLookedAt, lines, note, receipt }: ReceiptSplit): RecordedEntry => {
  const whole = registerRows(entry)[0]!.category ?? category
  const { filedUnder, parts } = filingOf({
    kind: posting.amount > 0 ? "moneyIn" : "spending", account: posting.account, amount: Money.cents(Math.abs(posting.amount)), day: entry.day, payee: entry.payee, memo: entry.memo, category: whole, lines
  })
  const { awaitingReview, filedUnder: _, hasOwnLines: __, parts: ___, ...rest } = posting
  const mine: AccountPosting = { ...rest, receipt, ...(filedUnder === undefined ? {} : { filedUnder }), ...(awaitingReview && !isLookedAt ? { awaitingReview } : {}) }
  return awaiting(entry, { ...entry, memo: entry.memo || note, postings: [mine, ...parts.map(postingFor)] })
}

/** Without the lines a receipt gave it, and the note: it stays under the category it has. A bill's lines aren't the receipt's to take off. */
export const unsplit = (entry: RecordedEntry, posting: AccountPosting, note: string): RecordedEntry => {
  const r = registerRows(entry)[0]!
  if (r.parts.some((p) => p.line?.billLine !== undefined)) return entry
  const { filedUnder: _, hasOwnLines: __, receipt: ___, ...mine } = posting
  return awaiting(entry, {
    ...entry, memo: entry.memo === note ? "" : entry.memo,
    postings: [mine, postingFor({ amount: r.amount, ...(r.category === undefined ? {} : { category: r.category }) })]
  })
}

/** Its lines as they are, someone's own now, and nothing of the receipt they came from. */
export const withoutReceipt = (entry: RecordedEntry, note: string): RecordedEntry => ({
  ...entry, memo: entry.memo === note ? "" : entry.memo,
  postings: entry.postings.map((p) => {
    if (p.to !== "account") return p
    const { receipt: _, ...posting } = p
    return { ...posting, hasOwnLines: true }
  })
})

/** What a line is, and where it goes when it doesn't say. */
export interface LineLink {
  readonly line: LineId
  readonly item: CatalogueItemId
  readonly category: CategoryId | undefined
}

/** The entry with some of its lines known as what they are. The same one when none of them is in it. What waits to be looked at still does. */
export const withLinks = (entry: RecordedEntry, links: ReadonlyMap<LineId, LineLink>): RecordedEntry => {
  if (entry.isMove || accountPostings(entry).length !== 1) return entry
  const r = registerRows(entry)[0]!
  const parts = r.parts.map((p): RowPart => {
    const { line } = p, link = line && links.get(line.id)
    if (!line || !link) return p
    const { followsPayment, ...said } = line, isOwn = link.category !== undefined && link.category !== r.category && (followsPayment || p.category === undefined)
    return isOwn ? { amount: p.amount, category: link.category!, line: { ...said, item: link.item } } : { ...p, line: { ...line, item: link.item } }
  })
  return parts.every((p, i) => p === r.parts[i]) ? entry : madeUpOf(entry, r.row, parts)
}

/** The entry with its lines of one item known as another, or as nothing. The same one when it has none. */
export const relinked = (entry: RecordedEntry, from: CatalogueItemId, to: CatalogueItemId | undefined): RecordedEntry => {
  const now = (line: Line): Line => {
    if (line.item !== from) return line
    const { item: _, ...rest } = line
    return to === undefined ? rest : { ...rest, item: to }
  }
  const has = entry.postings.some((p) => (p.to === "account" ? p.parts?.some((x) => x.line?.item === from) : p.to !== "equity" && p.line?.item === from))
  return has ? { ...entry, postings: entry.postings.map((p) =>
    p.to === "account" ? (p.parts ? { ...p, parts: p.parts.map((x) => (x.line ? { ...x, line: now(x.line) } : x)) } : p) : p.to !== "equity" && p.line ? { ...p, line: now(p.line) } : p) } : entry
}
