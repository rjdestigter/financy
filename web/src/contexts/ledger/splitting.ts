import { type CatalogueItemId, type CategoryId, type Cents, type LineId, Money, type ReceiptId, type RowId } from "../../shared-kernel/index.ts"
import { isFiled, madeUpOf, refiled, withAmount } from "./as-the-bank-has.ts"
import { type KeptForTax, partKept } from "./after-bill.ts"
import { accountPostings, type AccountPosting, type Line, postingFor, type RecordedEntry, type RowPart, type Settles } from "./entry.ts"
import { registerRows } from "./register.ts"
import { filingOf, type TypedLine } from "./typed-in.ts"

/* A payment in the lines of its receipt or its bill, and out of them again. */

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

export interface BillSplit {
  readonly row: RowId
  /** The scheduled payment it turned out to be, when it wasn't known as one. */
  readonly settles?: Settles | undefined
  /** Where all of it goes, if nothing says that yet. */
  readonly category?: CategoryId | undefined
  /** What the bill was paid with after all, for one that was recorded from an estimate. */
  readonly amount?: Cents | undefined
  /** What the bank kept for tax, which left the account on top of that. */
  readonly tax?: KeptForTax | undefined
  /** The payment's last part says already what was kept. The new one takes its place. */
  readonly hadTax?: boolean | undefined
  /** What the bill charged. They make up the whole of it. Missing: it was paid with another amount, so it stays whole. */
  readonly lines?: ReadonlyArray<TypedLine> | undefined
  /** The payment that was written down from an estimate, which this one is. */
  readonly replaces?: RowId | undefined
}

/** The entry without its last part: that much less left the account. */
const withoutLast = (entry: RecordedEntry): RecordedEntry => {
  const last = entry.postings.at(-1)!
  return { ...entry, postings: entry.postings.slice(0, -1).map((p) => (p.to === "account" ? { ...p, amount: Money.add(p.amount, last.amount) } : p)) }
}

/** What a payment is once its bill is here. The bill's lines aren't a receipt's, so none of those is on it any more. */
export const billedAs = (written: RecordedEntry, posting: AccountPosting, { amount, category, hadTax, lines, settles, tax }: Omit<BillSplit, "row" | "replaces">): RecordedEntry => {
  const one = (e: RecordedEntry) => registerRows(e).find((r) => r.row === posting.row)!
  const entry = hadTax ? withoutLast(written) : written
  const paid = amount === undefined ? entry : withAmount(entry, one(entry), Money.negate(amount)).entry
  const own = one(paid).category, whole = own ?? category
  const filed = own === undefined && whole !== undefined && !isFiled(one(paid)) ? refiled(paid, posting.row, { category: whole, isMove: false }) : paid
  const { awaitingReview: _, needsReview, receipt, ...mine } = { ...accountPostings(filed)[0]!, ...(settles ? { settles } : {}) }, { filedUnder: __, ...unfiled } = mine
  const parts = lines?.map(({ amount, category: own, line }): RowPart => {
    const signed = Money.negate(amount)
    return own !== undefined ? { amount: signed, category: own, line } : { amount: signed, ...(whole === undefined ? {} : { category: whole }), line: { ...line, followsPayment: true } }
  })
  const now: RecordedEntry = {
    ...filed, postings: parts
      ? [{ ...unfiled, ...(whole === undefined ? {} : { filedUnder: whole }) }, ...parts.map(postingFor)]
      : [{ ...mine, ...(receipt === undefined ? {} : { receipt }) }, ...filed.postings.filter((p) => p.to !== "account")]
  }
  // It waits no longer once everything it was for is said.
  const seen = needsReview && !isFiled(one(now)) ? { ...now, postings: now.postings.map((p) => (p.to === "account" ? { ...p, needsReview } : p)) } : now
  return tax === undefined || tax.amount === 0 ? seen : { ...seen, postings: [
    ...seen.postings.map((p) => (p.to === "account" ? { ...p, amount: Money.subtract(p.amount, tax.amount) } : p)),
    postingFor(partKept(tax))
  ] }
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

/** The entry with each of its lines as `now` has it. The same one when that changes none. */
const withLines = (entry: RecordedEntry, now: (line: Line) => Line): RecordedEntry => {
  const same = <P extends { readonly line?: Line }>(p: P): P => {
    const line = p.line && now(p.line)
    return line === p.line ? p : { ...p, line }
  }
  const postings = entry.postings.map((p) => {
    if (p.to === "equity") return p
    if (p.to !== "account") return same(p)
    const parts = p.parts?.map(same)
    return !parts || parts.every((x, i) => x === p.parts![i]) ? p : { ...p, parts }
  })
  return postings.every((p, i) => p === entry.postings[i]) ? entry : { ...entry, postings }
}

/** The entry with its lines of one item known as another, or as nothing. */
export const relinked = (entry: RecordedEntry, from: CatalogueItemId, to: CatalogueItemId | undefined): RecordedEntry => withLines(entry, (line) => {
  if (line.item !== from) return line
  const { item: _, ...rest } = line
  return to === undefined ? rest : { ...rest, item: to }
})
export const withLinesCalled = (entry: RecordedEntry, lines: ReadonlySet<LineId>, name: string): RecordedEntry =>
  withLines(entry, (line) => (lines.has(line.id) && line.name !== name ? { ...line, name } : line))
