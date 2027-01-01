import { type CategoryId, type Cents, type Day, Money, type RowId } from "../../shared-kernel/index.ts"
import { type AccountPosting, accountPostings, filedAs, isImported, type Posting, postingFor, type RecordedEntry, type RowPart } from "./entry.ts"
import { withoutOtherSide } from "./ledger.ts"
import { type RegisterRow, registerRows } from "./register.ts"

/* What an entry becomes once a bank's statement shows it. */

const under = (category: CategoryId | undefined) => (category === undefined ? {} : { category })

/** Whether everything it was for is said. */
export const isFiled = (r: Pick<RegisterRow, "category" | "isMove" | "parts">): boolean => r.isMove || r.category !== undefined || r.parts.every((p) => p.category !== undefined)

/** The other side of a part of a move that was only seen on one side. */
export const onItsWay = ({ amount, category, line }: RowPart): Posting => ({ to: "transit", amount: Money.negate(amount), ...under(category), ...(line && { line }) })

/** The entry with what one of its rows was made of. */
export const madeUpOf = (entry: RecordedEntry, row: RowId, parts: ReadonlyArray<RowPart>, isMove = entry.isMove): RecordedEntry => {
  const own = accountPostings(entry)
  return own.length > 1
    ? { ...entry, postings: entry.postings.map((p) => (p.to === "account" && p.row === row ? { ...p, parts } : p)) }
    : { ...entry, isMove, postings: [...own, ...parts.map(isMove ? onItsWay : postingFor)] }
}

/** The entry with one of its rows filed: under a category, as a move between accounts, or as neither. Its lines stay. */
export const refiled = (entry: RecordedEntry, row: RowId, { category, isMove }: { readonly category: CategoryId | undefined; readonly isMove: boolean }): RecordedEntry => {
  const { filedUnder, parts } = filedAs(registerRows(entry).find((r) => r.row === row)!.parts, category)
  const filed = madeUpOf(entry, row, parts, isMove)
  return { ...filed, postings: filed.postings.map((p) => {
    if (p.to !== "account" || p.row !== row) return p
    const { filedUnder: _, ...posting } = p
    return filedUnder === undefined ? posting : { ...posting, filedUnder }
  }) }
}

/** The entry with what the bank says of one of its rows. The other side of a move keeps its own day and words. */
export const asTheBankHas = (entry: RecordedEntry, posting: AccountPosting, { day, memo, payee }: { readonly day: Day; readonly payee: string; readonly memo: string }, said: Partial<AccountPosting>): RecordedEntry => {
  const isAlone = accountPostings(entry).length === 1, { day: _, isEstimated: ____, memo: __, payee: ___, ...rest } = posting
  const own = isAlone ? {} : { ...(day === entry.day ? {} : { day }), ...(payee === entry.payee ? {} : { payee }), ...(memo === entry.memo ? {} : { memo }) }
  const mine: AccountPosting = { ...rest, ...own, ...said }
  return { ...entry, ...(isAlone ? { day, memo, payee } : {}), postings: entry.postings.map((p) => (p === posting ? mine : p)) }
}

/**
 * The entry for a payment that was recorded with another amount than went through. What it was made of doesn't fit any more, so
 * the whole of it goes where most of it did. A side the bank has already seen can't change: it's left on its own.
 */
export const withAmount = (entry: RecordedEntry, r: RegisterRow, amount: Cents): { readonly entry: RecordedEntry; readonly leaves?: RecordedEntry } => {
  const posted = accountPostings(entry), was = posted.find((p) => p.row === r.row)!, other = posted.find((p) => p !== was)
  // As it is by now: its other side can have changed both of them since the row was looked up.
  if (was.amount === amount) return { entry }
  const { parts: _, ...mine } = was, posting = { ...mine, amount }
  if (!other) return { entry: madeUpOf({ ...entry, postings: [posting] }, r.row, [{ amount, ...under(r.category ?? r.parts[0]?.category) }]) }
  if (isImported(other)) {
    const { filedUnder, ...alone } = posting
    return { entry: { ...entry, postings: [alone, onItsWay({ amount, ...under(filedUnder) })] }, leaves: withoutOtherSide(entry, other) }
  }
  const { parts: __, ...theirs } = other, held = entry.postings.filter((p) => p.to !== "account")
  const arrived = { ...theirs, amount: Money.negate(Money.sum([amount, ...held.map((p) => p.amount)])) }
  return { entry: { ...entry, postings: entry.postings.map((p) => (p === was ? posting : p === other ? arrived : p)) } }
}

/** What one side of a transfer was said to be for, which it keeps. */
const saidOf = ({ category, parts, posting: { filedUnder } }: RegisterRow) => {
  // Each of its parts says its own. One that says nothing isn't filed yet.
  const isSplit = parts.length > 1 || parts.some((p) => p.line), under = filedUnder ?? (isSplit ? undefined : category)
  return { ...(under === undefined ? {} : { filedUnder: under }), ...(isSplit ? { parts } : {}) }
}

/** The two sides of a transfer, each seen by its own bank, as the one move they are. */
export const joined = (left: RecordedEntry, arrived: RecordedEntry): RecordedEntry => {
  const [mine] = accountPostings(left), [theirs] = accountPostings(arrived), [r] = registerRows(left), [seen] = registerRows(arrived)
  const { awaitingReview: _, needsReview: __, ...from } = mine!, { awaitingReview: ___, day: ____, memo: _____, needsReview: ______, payee: _______, ...to } = theirs!
  return {
    ...left, isMove: true,
    postings: [
      { ...from, ...saidOf(r!) },
      { ...to, ...saidOf(seen!), ...(seen!.day === left.day ? {} : { day: seen!.day }), ...(seen!.payee === left.payee ? {} : { payee: seen!.payee }), ...(seen!.memo === left.memo ? {} : { memo: seen!.memo }) }
    ]
  }
}

/** A move with the bank's own row in place of a side that someone recorded. What either was said to be for stays: the recorded side's when both say. */
export const withTheBanksSide = (entry: RecordedEntry, recorded: AccountPosting, { r }: { readonly r: RegisterRow }): RecordedEntry =>
  asTheBankHas(entry, recorded, r, { ...(recorded.filedUnder === undefined && recorded.parts === undefined ? saidOf(r) : {}), row: r.row, ...(r.posting.bank ? { bank: r.posting.bank } : {}) })

/** How far apart the two sides of a transfer can clear, in days. */
export const clearsWithin = 3

/**
 * The row that's the other side of money that left, or came: the same amount within a few days, the nearest, and one already taken for a
 * transfer first. One that was given a category isn't: it keeps it. `arrived` is for when less did than left, as when tax was kept from it.
 */
export const otherSideOf = <T extends { readonly r: RegisterRow }>(left: RegisterRow, among: ReadonlyArray<T>, arrived: Cents = Money.negate(left.amount)): T | undefined => {
  const away = ({ r }: T) => Math.abs(r.day - left.day)
  return among.filter((x) => x.r.amount === arrived && away(x) <= clearsWithin && (x.r.isMove || !isFiled(x.r)) && !x.r.posting.settles)
    .toSorted((a, b) => Number(b.r.isMove) - Number(a.r.isMove) || away(a) - away(b))[0]
}
