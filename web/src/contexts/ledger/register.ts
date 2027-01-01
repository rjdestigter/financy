import { type AccountId, type CategoryId, type Cents, type Day, type EntryId, Money, remembered, type RowId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { Account } from "./account.ts"
import type { Ledger } from "./ledger.ts"
import { accountPostings, type AccountPosting, isImported, type Line, type Posting, type RecordedEntry, type RowPart } from "./entry.ts"

/** A row of an account's register: one account's side of an entry, read the way its statement shows it. */
export interface RegisterRow {
  readonly row: RowId
  readonly entry: EntryId
  readonly account: AccountId
  readonly day: Day
  readonly payee: string
  readonly memo: string
  readonly amount: Cents
  readonly isMove: boolean
  /** What the whole payment is filed under. */
  readonly category: CategoryId | undefined
  readonly parts: ReadonlyArray<RowPart>
  readonly posting: AccountPosting
}

const categoryOf = (p: Posting): CategoryId | undefined =>
  p.to === "category" || p.to === "transit" ? p.category : undefined

const part = (amount: Cents, category?: CategoryId, line?: Line): RowPart =>
  ({ amount, ...(category && { category }), ...(line && { line }) })

export const registerRows = (e: RecordedEntry): ReadonlyArray<RegisterRow> => {
  const own = accountPostings(e)
  const others = e.postings.filter((p) => p.to !== "account")
  const elsewhere = others.map((p) => part(Money.negate(p.amount), categoryOf(p), "line" in p ? p.line : undefined))
  /** With both sides known, each row says its own parts, or is one. What didn't arrive, such as tax kept back, came out of the side that left. */
  const partsOf = ({ amount, filedUnder, parts }: AccountPosting): ReadonlyArray<RowPart> => {
    if (own.length === 1 && others.length > 0) return elsewhere
    // A part that names no category goes with the whole of it.
    if (parts) return parts.map((p) => (p.category === undefined && filedUnder !== undefined ? { ...p, category: filedUnder } : p))
    return amount < 0
      ? [part(Money.subtract(amount, Money.sum(elsewhere.map((p) => p.amount))), filedUnder), ...elsewhere]
      : [part(amount, filedUnder)]
  }
  return own.map((posting) => {
    const parts = partsOf(posting)
    return {
      row: posting.row,
      entry: e.id,
      account: posting.account,
      day: posting.day ?? e.day,
      payee: posting.payee ?? e.payee,
      memo: posting.memo ?? e.memo,
      amount: posting.amount,
      isMove: e.isMove,
      category: posting.filedUnder ?? parts.find((p) => p.line === undefined)?.category,
      parts,
      posting
    }
  })
}

/** Every row in the ledger, in the order recorded. Found once for a ledger. */
export const register = remembered((ledger: Ledger): ReadonlyArray<RegisterRow> =>
  ledger.entries.flatMap((e) => (e.kind === "recorded" ? registerRows(e) : [])))

/**
 * What of a row is money in or out for the household as a whole. All of one that isn't between its own accounts. Of a
 * transfer, only what's filed, such as a loan's payment, and only once: on the side it left, when both are known.
 */
export const moneyInOrOut = (r: RegisterRow, account: Account | undefined, isArrival: boolean): ReadonlyArray<RowPart> =>
  // A mortgage's own side only says what's still owed.
  account?.kind === "mortgage" || (r.isMove && isArrival) ? [] : r.isMove ? r.parts.filter((p) => p.category !== undefined) : r.parts

/** The row the money left from, of each transfer with both sides known. */
export const departuresOf = remembered((ledger: Ledger): ReadonlyMap<EntryId, RowId> =>
  new Map([...Map.groupBy(register(ledger).filter((r) => r.isMove), (r) => r.entry)].flatMap(([entry, rows]) =>
    (rows.length < 2 ? [] : [[entry, rows.reduce((so, r) => (r.amount < so.amount ? r : so)).row] as const]))))

/**
 * The rows with each account's of one day in the order its bank has them, as far as that's known: where someone put them,
 * and the rest as recorded. What no statement has shown yet comes after what one has, unless it was put before it, so the
 * balances up to there are the bank's.
 */
export const inDayOrder = (rows: ReadonlyArray<RegisterRow>): ReadonlyArray<RegisterRow> =>
  [...Map.groupBy(rows, (r) => `${r.account}|${r.day}`).values()].flatMap((all) => {
    const at = ({ day, posting: { place } }: RegisterRow) => (place?.day === day ? place.at : undefined)
    const put = all.filter((r) => at(r) !== undefined).toSorted((a, b) => at(a)! - at(b)!), rest = all.filter((r) => at(r) === undefined)
    const seen = put.findLastIndex((r) => isImported(r.posting)) + 1
    return [
      ...put.slice(0, seen), ...rest.filter((r) => isImported(r.posting)), ...put.slice(seen), ...rest.filter((r) => !isImported(r.posting))
    ]
  })

/** One thing that changed an account's balance, and the balance after it. */
export type StatementLine =
  & { readonly day: Day; readonly amount: Cents; readonly balance: Cents }
  & (
    | { readonly kind: "row"; readonly row: RegisterRow }
    /** What was there before the ledger began. */
    | { readonly kind: "opening"; readonly id: EntryId }
    /** What made up a difference with a balance set by hand. */
    | { readonly kind: "adjustment"; readonly id: EntryId }
  )

type WithoutBalance<T> = T extends unknown ? Omit<T, "balance"> : never

/** An account's lines, oldest first, each with the balance after it. The opening is the first. */
export const statement = (ledger: Ledger, account: AccountId): ReadonlyArray<StatementLine> => {
  const lines: ReadonlyArray<WithoutBalance<StatementLine>> = [
    // A balance that agreed changed nothing.
    ...ledger.entries.flatMap((e) => (e.kind === "recorded" || e.account !== account || (e.kind === "adjustment" && e.amount === 0)
      ? [] : [{ kind: e.kind, id: e.id, day: e.day, amount: e.amount }])),
    ...inDayOrder(register(ledger).filter((r) => r.account === account)).map((row) => ({ kind: "row" as const, row, day: row.day, amount: row.amount }))
  ]
  const place = { opening: 0, row: 1, adjustment: 2 } as const
  let balance = Money.zero
  return lines
    .toSorted((a, b) => a.day - b.day || place[a.kind] - place[b.kind])
    .map((l): StatementLine => ({ ...l, balance: (balance = Money.add(balance, l.amount)) }))
}

/**
 * How many entries stand for each payment of a scheduled item: `settledCount(item, nominal)`. A move between two accounts
 * settles its payment once, whichever of its sides say so.
 */
export const settledCount = (ledger: Ledger) => {
  const counts = new Map<string, number>()
  for (const e of ledger.entries) {
    if (e.kind !== "recorded") continue
    const settled = new Set(accountPostings(e).flatMap(({ settles }) =>
      settles?.nominal === undefined ? [] : [`${settles.item}|${settles.nominal}`]))
    for (const key of settled) counts.set(key, (counts.get(key) ?? 0) + 1)
  }
  return (item: ScheduledItemId, nominal: Day): number => counts.get(`${item}|${nominal}`) ?? 0
}

/** The entries that stand for a scheduled item's payments, with the date each is for, in the order they were recorded. */
export const settledBy = (ledger: Ledger, item: ScheduledItemId): ReadonlyArray<{ readonly entry: EntryId; readonly nominal: Day }> =>
  ledger.entries.flatMap((e) => {
    const nominal = e.kind === "recorded" ? accountPostings(e).find((p) => p.settles?.item === item && p.settles.nominal !== undefined)?.settles?.nominal : undefined
    return nominal === undefined ? [] : [{ entry: e.id, nominal }]
  })
