import { type AccountId, type CategoryId, type Cents, type Day, type EntryId, type Moment, Money, type RowId } from "../../shared-kernel/index.ts"
import { findAccount, isImported, type Ledger } from "./ledger.ts"
import { type AccountPosting, accountPostings, type Posting, type RecordedEntry, type Settles } from "./entry.ts"
import { registerRows } from "./register.ts"

/*
 * A transaction the way a person tells it: spending, money in, or a transfer. And the entry that comes to, both when it's
 * new and when it changes one that's there.
 */

export interface TypedIn {
  readonly kind: "spending" | "moneyIn" | "transfer"
  /** What it was paid from, or came into. */
  readonly account: AccountId
  /** Where a transfer went. Missing when that was never seen. */
  readonly to?: AccountId | undefined
  /** Never signed. */
  readonly amount: Cents
  readonly day: Day
  /** Not for a transfer. */
  readonly category?: CategoryId | undefined
  readonly payee: string
  readonly memo: string
}

/** A recorded entry told that way. */
export interface Told {
  readonly entry: RecordedEntry
  /** The row it's told from. */
  readonly row: RowId
  readonly typed: TypedIn
  /** From a statement, on either side, so what the bank said stays. */
  readonly isImported: boolean
  readonly recordedAt: Moment | undefined
  /** It's made of several parts. */
  readonly isSplit: boolean
  /** The scheduled payment it stands for. */
  readonly settles: Settles | undefined
}

export const entryWith = (ledger: Ledger, row: RowId): RecordedEntry | undefined =>
  ledger.entries.find((e): e is RecordedEntry => e.kind === "recorded" && accountPostings(e).some((p) => p.row === row))

/** The entry a row is in, told from that row. A transfer that was typed in is told from the side it left. */
export const tell = (ledger: Ledger, row: RowId): Told | undefined => {
  const entry = entryWith(ledger, row)
  if (!entry) return undefined
  const rows = registerRows(entry)
  const fromBank = rows.some((r) => isImported(r.posting))
  const it = (fromBank ? undefined : rows.find((r) => r.amount < 0)) ?? rows.find((r) => r.row === row)!
  return {
    entry,
    row: it.row,
    typed: {
      kind: entry.isMove ? "transfer" : it.amount > 0 ? "moneyIn" : "spending",
      account: it.account, to: rows.find((r) => r !== it)?.account,
      amount: Money.cents(Math.abs(it.amount)), day: it.day, category: it.category, payee: it.payee, memo: it.memo
    },
    isImported: fromBank,
    recordedAt: it.posting.recordedAt,
    isSplit: it.parts.length > 1 || it.parts.some((p) => p.line !== undefined),
    settles: accountPostings(entry).find((p) => p.settles)?.settles
  }
}

/** What it's called when nobody says. */
const usualPayee = (ledger: Ledger, { category, kind, to }: TypedIn): string => {
  if (kind === "moneyIn") return "Money in"
  if (kind === "spending") return ledger.categories.find((c) => c.id === category)?.name ?? "Spending"
  const there = to && findAccount(ledger, to)
  return there ? `Transfer to ${there.name}` : "Transfer"
}

export interface TypedIds {
  readonly entry: EntryId
  readonly left: RowId
  readonly arrived: RowId
  readonly recordedAt: Moment
}

const elsewhere = ({ postings }: RecordedEntry): ReadonlyArray<Posting> => postings.filter((p) => p.to !== "account")

/**
 * The entry for what was typed. One that changes `was` keeps when it was first recorded, so a balance set since still has
 * it or not, and what it was made of for as long as that fits.
 */
export const entryTyped = (ledger: Ledger, typed: TypedIn, ids: TypedIds, was?: Told): RecordedEntry => {
  const { account, amount, category, day, kind, to } = typed, old = was?.typed
  const signed = kind === "moneyIn" ? amount : Money.negate(amount)
  const before = was ? accountPostings(was.entry) : []
  const side = (where: AccountId, cents: Cents, id: RowId): AccountPosting => {
    const same = before.find((p) => p.account === where)
    const recordedAt = same ? same.recordedAt : was?.recordedAt ?? ids.recordedAt
    return { to: "account", account: where, amount: cents, row: same?.row ?? id, ...(recordedAt === undefined ? {} : { recordedAt }) }
  }
  const entry = (postings: ReadonlyArray<Posting>): RecordedEntry => ({
    kind: "recorded", id: ids.entry, day, payee: typed.payee.trim() || usualPayee(ledger, typed), memo: typed.memo.trim(),
    isMove: kind === "transfer", postings
  })
  const left = { ...side(account, signed, ids.left), ...(was?.settles ? { settles: was.settles } : {}) }
  const isSameAmount = old?.kind === kind && old.amount === amount

  if (kind !== "transfer") {
    if (was && isSameAmount && old.category === category) return entry([left, ...elsewhere(was.entry)])
    const other = Money.negate(signed)
    return entry([left, category === undefined ? { to: "unfiled", amount: other } : { to: "category", category, amount: other }])
  }
  const isSameMove = old?.kind === kind && old.account === account && old.to === to
  const { filedUnder, parts } = (isSameMove && before.find((p) => p.account === account)) || {}
  const from: AccountPosting = {
    ...left, ...(filedUnder === undefined ? {} : { filedUnder }), ...(parts && isSameAmount ? { parts } : {})
  }
  // Its category, where the other side was never seen, or the tax a bank kept back.
  const rest = was && isSameMove ? elsewhere(was.entry) : []
  if (to === undefined) {
    const known = rest.find((p) => p.to === "transit")
    return entry([from, { ...(known ?? { to: "transit" }), amount: Money.negate(signed) }])
  }
  const held = isSameAmount ? rest : []
  return entry([from, side(to, Money.subtract(amount, Money.sum(held.map((p) => p.amount))), ids.arrived), ...held])
}
