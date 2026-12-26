import { type AccountId, type CategoryId, type Cents, type Day, type EntryId, type Moment, Money, type RowId } from "../../shared-kernel/index.ts"
import type { Account } from "./account.ts"
import { findAccount, isImported, type Ledger } from "./ledger.ts"
import { type AccountPosting, accountPostings, filedAs, type Posting, postingFor, type RecordedEntry, type Settles } from "./entry.ts"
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
  /** A transfer seen only where it came in: `account` got it, and `to` is where it's from. */
  readonly isArrival?: boolean | undefined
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
      ...(entry.isMove && it.amount > 0 ? { isArrival: true } : {}),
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
const usualPayee = (ledger: Ledger, { category, isArrival, kind, to }: TypedIn): string => {
  if (kind === "moneyIn") return "Money in"
  if (kind === "spending") return ledger.categories.find((c) => c.id === category)?.name ?? "Spending"
  const there = to && findAccount(ledger, to)
  if (!there) return "Transfer"
  return isArrival ? `Transfer from ${there.name}` : `Transfer to ${there.name}`
}

/** Accounts people type in: a mortgage follows its own terms, so its payments are marked as paid instead. */
export const takesTypedIn = ({ kind }: Account): boolean => kind !== "mortgage"

export interface TypedProblem {
  readonly field: "amount" | "day" | "account" | "to"
  readonly message: string
}

const elsewhere = ({ postings }: RecordedEntry): ReadonlyArray<Posting> => postings.filter((p) => p.to !== "account")
/** What of a transfer never arrived, such as the tax a bank kept from a withdrawal. It stays when anything else changes. */
const keptBack = ({ entry }: Told): ReadonlyArray<Posting> => (entry.isMove && accountPostings(entry).length > 1 ? elsewhere(entry) : [])

/** Why it can't be recorded as it is, or undefined when it can. What it already was in `was` is no problem. */
export const problemWith = (ledger: Ledger, { account, amount, day, kind, to }: TypedIn, today: Day, was?: Told): TypedProblem | undefined => {
  const had = was ? [was.typed.account, was.typed.to] : []
  const takesIt = (id: AccountId): boolean => {
    const there = findAccount(ledger, id)
    return there !== undefined && (takesTypedIn(there) || had.includes(id))
  }
  const notHere = "Pick another account: a mortgage's payments follow its own terms, so mark them as paid instead."
  if (amount <= 0) return { field: "amount", message: "The amount should be more than zero." }
  if (day > today) return { field: "day", message: "That's in the future. Pick today or an earlier day." }
  if (!takesIt(account)) return { field: "account", message: notHere }
  if (kind !== "transfer") return undefined
  if (to === account) return { field: "to", message: "Pick two different accounts." }
  const kept = was ? Money.sum(keptBack(was).map((p) => p.amount)) : Money.zero
  if (kept > 0 && to !== undefined && amount <= kept) {
    return { field: "amount", message: `${Money.formatMoney(kept)} of it was kept back, so it should be more than that.` }
  }
  if (to !== undefined) return takesIt(to) ? undefined : { field: "to", message: notHere }
  // Where an older one went can be something nobody ever saw.
  return was?.typed.kind === "transfer" && was.typed.to === undefined ? undefined : { field: "to", message: "Pick the other account." }
}

export interface TypedIds {
  readonly entry: EntryId
  readonly left: RowId
  readonly arrived: RowId
  readonly recordedAt: Moment
}

/**
 * The entry for what was typed. One that changes `was` keeps when it was first recorded, so a balance set since still has
 * it or not, and what it was made of for as long as that fits.
 */
export const entryTyped = (ledger: Ledger, given: TypedIn, ids: TypedIds, was?: Told): RecordedEntry => {
  // With both sides known it's told from the one that was left.
  const typed: TypedIn = given.kind === "transfer" && given.isArrival && given.to !== undefined
    ? { ...given, account: given.to, to: given.account, isArrival: false, payee: given.payee.trim() || usualPayee(ledger, given) } : given
  const { account, amount, category, day, kind, to } = typed, old = was?.typed
  const signed = kind === "moneyIn" || (kind === "transfer" && typed.isArrival) ? amount : Money.negate(amount)
  const before = was ? accountPostings(was.entry) : []
  const side = (where: AccountId, cents: Cents, id: RowId): AccountPosting => {
    const same = before.find((p) => p.account === where)
    const recordedAt = same ? same.recordedAt : was?.recordedAt ?? ids.recordedAt
    // What the other side said in its own way stays, for as long as nobody says otherwise.
    const said = was && same && where !== old?.account ? { day: same.day ?? was.entry.day, payee: same.payee ?? was.entry.payee, memo: same.memo ?? was.entry.memo } : undefined
    const own = same && old ? {
      ...(said && old.day === day && said.day !== day ? { day: said.day } : {}),
      ...(said && old.payee === typed.payee && said.payee !== typed.payee ? { payee: said.payee } : {}),
      ...(said && old.memo === typed.memo && said.memo !== typed.memo ? { memo: said.memo } : {}),
      ...(same.receipt === undefined ? {} : { receipt: same.receipt }),
      ...(same.bank !== undefined && same.amount === cents ? { bank: same.bank } : {})
    } : {}
    return { to: "account", account: where, amount: cents, row: same?.row ?? id, ...(recordedAt === undefined ? {} : { recordedAt }), ...own }
  }
  const entry = (postings: ReadonlyArray<Posting>): RecordedEntry => ({
    kind: "recorded", id: ids.entry, day, payee: typed.payee.trim() || usualPayee(ledger, typed), memo: typed.memo.trim(),
    isMove: kind === "transfer", postings
  })
  const first = before.find((p) => p.account === old?.account)
  const left: AccountPosting = {
    ...side(account, signed, ids.left),
    // It moves along to an account that had no side of its own, unless its own account is still there as the other side.
    ...(first?.receipt === undefined || first.account === to || before.some((p) => p.account === account) ? {} : { receipt: first.receipt }), ...(was?.settles ? { settles: was.settles } : {})
  }
  const isSameAmount = old?.kind === kind && old.amount === amount

  if (kind !== "transfer") {
    const told = was && registerRows(was.entry).find((r) => r.row === was.row)
    if (was && isSameAmount && old.category === category) {
      const { filedUnder, parts } = first ?? {}
      return entry([{ ...left, ...(filedUnder === undefined ? {} : { filedUnder }), ...(parts ? { parts } : {}) }, ...elsewhere(was.entry)])
    }
    if (isSameAmount && told) {
      const { filedUnder, parts } = filedAs(told.parts, category)
      return entry([{ ...left, ...(filedUnder === undefined ? {} : { filedUnder }) }, ...parts.map(postingFor)])
    }
    const other = Money.negate(signed)
    return entry([left, category === undefined ? { to: "unfiled", amount: other } : { to: "category", category, amount: other }])
  }
  const isSameMove = old?.kind === kind && old.account === account && old.to === to
  const { filedUnder, parts } = (isSameMove && first) || {}
  const from: AccountPosting = {
    ...left, ...(filedUnder === undefined ? {} : { filedUnder }), ...(parts && isSameAmount ? { parts } : {})
  }
  // Its category, where the other side was never seen, or the tax a bank kept back.
  const rest = was && isSameMove ? elsewhere(was.entry) : []
  if (to === undefined) {
    if (isSameAmount && signed === first?.amount && rest.length > 0) return entry([from, ...rest])
    const known = rest.find((p) => p.to === "transit")
    return entry([from, { ...(known ?? { to: "transit" }), amount: Money.negate(signed) }])
  }
  const held = was ? keptBack(was) : []
  const arrived = side(to, Money.subtract(amount, Money.sum(held.map((p) => p.amount))), ids.arrived)
  // What the side it arrives on was filed under stays with it, and what it was made of while that still fits.
  const there = isSameMove ? before.find((p) => p.account === to) : undefined
  return entry([from, {
    ...arrived, ...(there?.filedUnder === undefined ? {} : { filedUnder: there.filedUnder }),
    ...(there?.parts && there.amount === arrived.amount ? { parts: there.parts } : {})
  }, ...held])
}
