import { type AccountId, Days, Money, type RowId } from "../../shared-kernel/index.ts"
import type { AccountKind, RegisterRow } from "../ledger/index.ts"
import { nameKey } from "./catalogue.ts"
import { addsUp, type Receipt, totalOf } from "./receipt-file.ts"
import type { StoredReceipt } from "./index.ts"

/* Which payment a receipt is of. */

/** An account as a receipt can tell it. */
export interface Payer {
  readonly id: AccountId
  readonly name: string
  readonly kind: AccountKind
  /** The last four digits of each card that pays from it. */
  readonly endings: ReadonlySet<string>
}

/** What a receipt says of the account it was paid from. */
export type PaidWith =
  | { readonly kind: "any" }
  | { readonly kind: "accounts"; readonly ids: ReadonlySet<AccountId> }
  /** A card no account carries: it waits until one does. */
  | { readonly kind: "unknownCard"; readonly ending: string }
  /** No statement has it. */
  | { readonly kind: "cash" }

const endingOf = ({ payment }: Receipt): string | undefined => {
  const digits = payment?.last4?.replace(/\D/g, "") ?? ""
  return digits.length >= 4 ? digits.slice(-4) : undefined
}
const hasWord = (text: string, word: string): boolean => ` ${nameKey(text)} `.includes(` ${word} `)
/** What one kind of card is called, on receipts and in the names of accounts. */
const brands = [["american express", "amex"], ["visa"], ["mastercard", "master card", "mc"], ["discover"]] as const

const only = (payers: ReadonlyArray<Payer>, fits: (p: Payer) => boolean): ReadonlySet<AccountId> => new Set(payers.filter(fits).map((p) => p.id))

export const paidWith = (r: Receipt, payers: ReadonlyArray<Payer>): PaidWith => {
  const ending = endingOf(r), method = r.payment?.method ?? ""
  if (ending !== undefined) {
    const ids = only(payers, (p) => p.endings.has(ending))
    return ids.size === 0 ? { kind: "unknownCard", ending } : { kind: "accounts", ids }
  }
  if (hasWord(method, "cash")) return { kind: "cash" }
  if (hasWord(method, "debit") || hasWord(method, "interac")) return { kind: "accounts", ids: only(payers, (p) => p.kind === "chequing" || p.kind === "savings") }
  const words = brands.find((b) => b.some((w) => hasWord(method, w)))
  const ids = words ? only(payers, (p) => words.some((w) => hasWord(p.name, w))) : new Set<AccountId>()
  return ids.size === 0 ? { kind: "any" } : { kind: "accounts", ids }
}

const allows = (card: PaidWith, account: AccountId): boolean => card.kind === "any" || (card.kind === "accounts" && card.ids.has(account))

/** Whether a receipt can be recorded in an account: in any, unless it gives a card, which the account has to carry. */
export const canRecordIn = (r: Receipt, { endings }: Payer): boolean => {
  const ending = endingOf(r)
  return ending === undefined || endings.has(ending)
}
/** Whether the payment it's on can be its own. One that was typed in may have been recorded from it, for cash say. */
export const belongsOn = (r: Receipt, row: RegisterRow, payers: ReadonlyArray<Payer>, isTyped: boolean): boolean => {
  const payer = payers.find((p) => p.id === row.account)
  return isTyped ? payer !== undefined && canRecordIn(r, payer) : allows(paidWith(r, payers), row.account)
}

/** Cards can post a purchase the day before its receipt, and up to five days after. */
const daysBefore = 1, daysAfter = 5

/** The payments, and which receipts have one. */
export interface Known {
  readonly rows: ReadonlyArray<RegisterRow>
  readonly payers: ReadonlyArray<Payer>
  readonly receipts: ReadonlyArray<StoredReceipt>
}

/** In lines, or in parts with categories of their own that a receipt would hide. */
const isSplit = (r: RegisterRow): boolean => r.parts.length > 1 || r.parts.some((p) => p.line)
const noteBegins = `Receipt from `
/** The note it leaves on a payment that has none. */
export const noteOf = (r: Receipt): string => `${noteBegins}${r.store}`

/** Its lines came from a receipt that was removed since, so another can take their place, unless someone changed them. Older ones are known by their note. A bill's are its own. */
const isFreed = (row: RegisterRow, receipts: ReadonlyArray<StoredReceipt>): boolean =>
  !row.posting.hasOwnLines && !row.parts.some((p) => p.line?.billLine !== undefined) &&
  (row.posting.receipt !== undefined ? !receipts.some((s) => s.id === row.posting.receipt) : row.memo.startsWith(noteBegins))

const taken = ({ receipts }: Known): ReadonlySet<RowId> => new Set(receipts.flatMap((s) => (s.transactionID === undefined ? [] : [s.transactionID])))

/**
 * The payment a receipt is on. One that was moved to another account is another row, which still says whose lines it has. One that
 * became a transfer is no purchase any more.
 */
export const paymentWith = (s: StoredReceipt, { receipts, rows }: Known): RegisterRow | undefined => {
  const row = rows.find((r) => r.row === s.transactionID) ??
    (s.transactionID === undefined ? undefined : rows.find((r) => !r.isMove && r.posting.receipt === s.id && !receipts.some((o) => o.transactionID === r.row)))
  return row?.isMove === true ? undefined : row
}

/** The payments that could be this receipt's. */
const fitting = (r: Receipt, known: Known): ReadonlyArray<RegisterRow> => {
  // A file from elsewhere can hold one that was never checked.
  if (!addsUp(r)) return []
  const card = paidWith(r, known.payers), amount = Money.negate(totalOf(r)), has = taken(known)
  return known.rows.filter((row) => {
    if (row.amount !== amount) return false
    const days = Days.daysBetween(r.date, row.day)
    return !row.isMove && days >= -daysBefore && days <= daysAfter && !has.has(row.row) && allows(card, row.account) &&
      (!isSplit(row) || isFreed(row, known.receipts))
  })
}

const isOnCard = (r: Receipt, row: RegisterRow, payers: ReadonlyArray<Payer>): boolean => {
  const ending = endingOf(r)
  return ending !== undefined && payers.some((p) => p.id === row.account && p.endings.has(ending))
}
const namesStore = (r: Receipt, row: RegisterRow): boolean => {
  const said = nameKey(`${row.payee} ${row.memo}`).split(" "), store = nameKey(r.store).split(" ")
  // Banks run words together ("ACEHARDWARE") and cut them short ("HARDWAR"). A few letters say too little: "Ace" isn't in "Facebook", nor "Mark" a "Marketplace".
  return store.some((w, i) => {
    if (w.length < 3 || /^\d+$/.test(w)) return false
    const together = store.slice(i).join("")
    return said.some((x) => x === w || (w.length >= 4 && x.startsWith(w)) || (x.length >= 5 && together.startsWith(x)) || (together.length >= 5 && x.startsWith(together)))
  })
}
type Rank = readonly [onCard: number, named: number, days: number]
/** The likeliest first: on its card, then naming the store, then the nearest day. */
const rankOf = (r: Receipt, row: RegisterRow, payers: ReadonlyArray<Payer>): Rank =>
  [isOnCard(r, row, payers) ? 0 : 1, namesStore(r, row) ? 0 : 1, Math.abs(Days.daysBetween(r.date, row.day))]
const compare = (a: Rank, b: Rank): number => a[0] - b[0] || a[1] - b[1] || a[2] - b[2]

/** The payment a receipt is of. With neither its card nor its store to go by, only one that's the only one. */
export const paymentOf = (r: Receipt, known: Known): RegisterRow | undefined => {
  const all = fitting(r, known), likely = all.filter((row) => isOnCard(r, row, known.payers) || namesStore(r, row))
  const pool = likely.length > 0 ? likely : all.length === 1 ? all : []
  return pool.map((row) => ({ row, rank: rankOf(r, row, known.payers) })).toSorted((a, b) => compare(a.rank, b.rank))[0]?.row
}

/** Receipts with no payment here: it isn't in a statement yet, or was deleted. The earliest added first. */
export const waitingReceipts = (known: Known): ReadonlyArray<StoredReceipt> => {
  const here = new Set(known.rows.filter((r) => !r.isMove).map((r) => r.row))
  return known.receipts.filter((s) => s.transactionID === undefined || (!here.has(s.transactionID) && paymentWith(s, known) === undefined)).toSorted((a, b) => a.added - b.added)
}

/** The waiting receipts with the rows among these that they fit: the likeliest pairs first, then by the order of the rows. */
const pairsAmong = (rows: ReadonlyArray<RegisterRow>, known: Known): ReadonlyArray<{ readonly row: RegisterRow; readonly s: StoredReceipt }> => {
  const at = new Map(rows.map((r, i) => [r.row, i]))
  return waitingReceipts(known).flatMap((s) => fitting(s.receipt, known).flatMap((row) => {
    const place = at.get(row.row)
    return place === undefined ? [] : [{ row, s, place, rank: rankOf(s.receipt, row, known.payers) }]
  })).toSorted((a, b) => compare(a.rank, b.rank) || a.place - b.place || a.s.added - b.s.added)
}

/** Which receipt splits each of these rows, so two never share one. */
export const receiptsFor = (rows: ReadonlyArray<RegisterRow>, known: Known): ReadonlyMap<RowId, StoredReceipt> => {
  const used = new Set<string>(), found = new Map<RowId, StoredReceipt>()
  for (const { row, s } of pairsAmong(rows, known)) {
    if (found.has(row.row) || used.has(s.id)) continue
    used.add(s.id)
    found.set(row.row, s)
  }
  return found
}

/** The receipt each of these could be split with. One can fit several. */
export const receiptsFitting = (rows: ReadonlyArray<RegisterRow>, known: Known): ReadonlyMap<RowId, StoredReceipt> =>
  // The likeliest is set last, so it's the one that stays.
  new Map(pairsAmong(rows, known).toReversed().map(({ row, s }) => [row.row, s]))

/** Why it can't find a payment by itself, when what it was paid with is why. */
export const whyWaiting = (r: Receipt, payers: ReadonlyArray<Payer>): string | undefined => {
  const card = paidWith(r, payers)
  return !addsUp(r) ? "Its lines and taxes don't add up to its total, so it can't be matched. Add it again once they do."
    : card.kind === "unknownCard" ? `No account has a card ending ${card.ending}, so it can't be matched until one does.`
    : card.kind === "cash" ? "It was paid in cash, so no statement will have it."
    : card.kind === "accounts" && card.ids.size === 0 ? "It was paid by debit, and there's no chequing or savings account to match it in." : undefined
}

/** The copy that's here of a receipt that's read again. The same printed time says so first, then the lines, which a misread can make alike. */
export const copyOf = (r: Receipt, receipts: ReadonlyArray<StoredReceipt>): StoredReceipt | undefined => {
  const same = receipts.filter((s) => isSameReceipt(s.receipt, r))
  return same.find((s) => r.time !== undefined && s.receipt.time === r.time) ?? same[0]
}

/** The same receipt read again: the same store, day and total, on no other card, and the same time where both have one, else the same printed lines. */
export const isSameReceipt = (a: Receipt, b: Receipt): boolean => {
  if (nameKey(a.store) !== nameKey(b.store) || a.date !== b.date || totalOf(a) !== totalOf(b)) return false
  // A bill that two people share is paid by two cards in one minute.
  const [one, other] = [endingOf(a), endingOf(b)]
  if (one !== undefined && other !== undefined && one !== other) return false
  if (a.time !== undefined && b.time !== undefined) return a.time === b.time
  const printed = (r: Receipt) => r.lines.map((l) => nameKey(l.text)).toSorted().join("\n")
  return printed(a) === printed(b)
}
