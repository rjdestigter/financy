import { type AccountId, type CategoryId, type Cents, type Day, type EntryId, type Moment, Money, type RowId } from "../../shared-kernel/index.ts"
import type { Account } from "./account.ts"
import { findAccount, type Ledger } from "./ledger.ts"
import { type AccountPosting, accountPostings, areLinesChanged, type Filing, isImported, type Line, type Posting, postingFor, type RecordedEntry, type RowPart, type Settles } from "./entry.ts"
import { registerRows } from "./register.ts"

/*
 * A transaction the way a person tells it: spending, money in, or a transfer. And the entry that comes to, both when it's
 * new and when it changes one that's there.
 */

/** One line of what a payment is split into. */
export interface TypedLine {
  readonly line: Omit<Line, "followsPayment">
  /** In the payment's own direction: a discount on a receipt is below zero. */
  readonly amount: Cents
  /** Missing: the same as the payment's. */
  readonly category?: CategoryId | undefined
}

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
  /** What it's split into. Not for a transfer. What they leave over goes with the payment's category. */
  readonly lines?: ReadonlyArray<TypedLine> | undefined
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
  /** It has parts that aren't lines, such as the tax a bank kept from a bill paid out of savings. Filed another way they become one. */
  readonly isInParts: boolean
  /** The scheduled payment it stands for. */
  readonly settles: Settles | undefined
}

export const entryWith = (ledger: Ledger, row: RowId): RecordedEntry | undefined =>
  ledger.entries.find((e): e is RecordedEntry => e.kind === "recorded" && accountPostings(e).some((p) => p.row === row))

const typedLine = ({ amount, category, line }: RowPart, isMoneyIn: boolean): ReadonlyArray<TypedLine> => {
  if (!line) return []
  const { followsPayment, ...said } = line
  return [{ line: said, amount: isMoneyIn ? amount : Money.negate(amount), category: followsPayment ? undefined : category }]
}

/** The entry a row is in, told from that row. A transfer that was typed in is told from the side it left. */
export const tell = (ledger: Ledger, row: RowId): Told | undefined => {
  const entry = entryWith(ledger, row)
  if (!entry) return undefined
  const rows = registerRows(entry)
  const fromBank = rows.some((r) => isImported(r.posting))
  const it = (fromBank ? undefined : rows.find((r) => r.amount < 0)) ?? rows.find((r) => r.row === row)!
  const lines = entry.isMove ? [] : it.parts.flatMap((p) => typedLine(p, it.amount > 0))
  return {
    entry,
    row: it.row,
    typed: {
      kind: entry.isMove ? "transfer" : it.amount > 0 ? "moneyIn" : "spending",
      ...(entry.isMove && it.amount > 0 ? { isArrival: true } : {}),
      account: it.account, to: rows.find((r) => r !== it)?.account,
      amount: Money.cents(Math.abs(it.amount)), day: it.day, category: it.category, payee: it.payee, memo: it.memo,
      ...(lines.length > 0 ? { lines } : {})
    },
    isImported: fromBank,
    recordedAt: it.posting.recordedAt,
    isInParts: !entry.isMove && it.parts.filter((p) => p.line === undefined).length > 1,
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
  readonly field: "amount" | "day" | "account" | "to" | "lines"
  readonly message: string
}

const elsewhere = ({ postings }: RecordedEntry): ReadonlyArray<Posting> => postings.filter((p) => p.to !== "account")
/** What of a transfer never arrived, such as the tax a bank kept from a withdrawal. It stays when anything else changes. */
const keptBack = ({ entry }: Told): ReadonlyArray<Posting> => (entry.isMove && accountPostings(entry).length > 1 ? elsewhere(entry) : [])
/** How much of it that was. */
export const amountKeptBack = (was: Told): Cents => Money.sum(keptBack(was).map((p) => p.amount))

const plain = (name: string) => name.trim().replace(/\s+/g, " ").toLowerCase()
/** A line by another name is something else than the item it was. */
export const lineCalled = <L extends TypedLine["line"]>({ item, ...line }: L, name: string) =>
  ({ ...line, name: name.trim(), ...(item !== undefined && plain(name) === plain(line.name) ? { item } : {}) })

/** What the lines leave of the whole. Below zero when they come to more. */
export const leftOver = ({ amount, lines = [] }: Pick<TypedIn, "amount" | "lines">): Cents => Money.subtract(amount, Money.sum(lines.map((l) => l.amount)))

/** Lines that come to more than the payment itself. */
export const problemWithLines = (typed: TypedIn): TypedProblem | undefined => {
  const over = Money.negate(leftOver(typed)), total = Money.formatMoney(typed.amount)
  return typed.kind === "transfer" || over <= 0 ? undefined
    : { field: "lines", message: `The lines add up to ${Money.formatMoney(Money.add(typed.amount, over))}, ${Money.formatMoney(over)} more than the ${total} total.` }
}

/** Where all of a payment went: its lines, and what they leave over. */
export const filingOf = ({ amount, category, kind, lines = [] }: TypedIn): Filing => {
  const signed = (cents: Cents) => (kind === "moneyIn" ? cents : Money.negate(cents)), under = category === undefined ? {} : { category }
  const parts = lines.map(({ amount, category: own, line: { workedOut: _, ...line } }): RowPart =>
    own === undefined ? { amount: signed(amount), ...under, line: { ...line, followsPayment: true } } : { amount: signed(amount), category: own, line })
  const rest = leftOver({ amount, lines })
  return rest !== 0 || parts.length === 0
    ? { parts: [...parts, { amount: signed(rest), ...under }] }
    : { parts, ...(category === undefined ? {} : { filedUnder: category }) }
}

/** Filed the same: under the same category, with the same lines. */
export const isFiledAlike = (a: TypedIn, b: TypedIn): boolean =>
  a.category === b.category && JSON.stringify(lineFacts(a)) === JSON.stringify(lineFacts(b))
const lineFacts = ({ lines = [] }: TypedIn) =>
  lines.map(({ amount, category, line: { billLine, id, item, name, quantity, unit } }) => [amount, category, billLine, id, item, name, quantity, unit])

/** Why it can't be recorded as it is, or undefined when it can. What it already was in `was` is no problem. */
export const problemWith = (ledger: Ledger, typed: TypedIn, today: Day, was?: Told): TypedProblem | undefined => {
  const { account, amount, day, kind, to } = typed
  const had = was ? [was.typed.account, was.typed.to] : []
  const takesIt = (id: AccountId): boolean => {
    const there = findAccount(ledger, id)
    return there !== undefined && (takesTypedIn(there) || had.includes(id))
  }
  const notHere = "Pick another account: a mortgage's payments follow its own terms, so mark them as paid instead."
  if (amount <= 0) return { field: "amount", message: "The amount should be more than zero." }
  if (day > today) return { field: "day", message: "That's in the future. For something coming up, add it in Scheduled." }
  const over = problemWithLines(typed)
  if (over) return over
  if (!takesIt(account)) return { field: "account", message: notHere }
  if (kind !== "transfer") return undefined
  if (to === account) return { field: "to", message: "Pick two different accounts." }
  const kept = was ? amountKeptBack(was) : Money.zero
  if (kept > 0 && to !== undefined && amount <= kept) {
    return { field: "amount", message: `${Money.formatMoney(kept)} of it was kept back, so it should be more than that.` }
  }
  if (to !== undefined) return takesIt(to) ? undefined : { field: "to", message: notHere }
  // Where an older one went can be something nobody ever saw.
  return was?.typed.kind === "transfer" && was.typed.to === undefined ? undefined : { field: "to", message: "Pick the other account." }
}

const ofReceipt = ({ hasOwnLines, receipt }: AccountPosting): Pick<AccountPosting, "hasOwnLines" | "receipt"> =>
  ({ ...(receipt === undefined ? {} : { receipt }), ...(hasOwnLines ? { hasOwnLines } : {}) })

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
  const { account, amount, day, kind, to } = typed, old = was?.typed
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
      ...(same.place ? { place: same.place } : {}),
      ...ofReceipt(same),
      ...(same.bank !== undefined && same.amount === cents ? { bank: same.bank } : {})
    } : {}
    return { to: "account", account: where, amount: cents, row: same?.row ?? id, ...(recordedAt === undefined ? {} : { recordedAt }), ...own }
  }
  const entry = (postings: ReadonlyArray<Posting>): RecordedEntry => ({
    kind: "recorded", id: ids.entry, day, payee: typed.payee.trim() || usualPayee(ledger, typed), memo: typed.memo.trim(),
    isMove: kind === "transfer", postings
  })
  const first = before.find((p) => p.account === old?.account)
  // What it says of its receipt moves along to an account that had no side of its own, unless its own account is still there as the other side.
  const left: AccountPosting = {
    ...side(account, signed, ids.left),
    ...(first && first.account !== to && !before.some((p) => p.account === account) ? ofReceipt(first) : {}), ...(was?.settles ? { settles: was.settles } : {})
  }
  const isSameAmount = old?.kind === kind && old.amount === amount
  // Only what it's called or filed under is said otherwise.
  const stillEstimated = first?.isEstimated && isSameAmount && old.day === day && old.account === account && old.to === to ? { isEstimated: true } as const : {}

  if (kind !== "transfer") {
    if (was && isSameAmount && isFiledAlike(old, typed)) {
      const { filedUnder, parts } = first ?? {}
      return entry([{ ...left, ...stillEstimated, ...(filedUnder === undefined ? {} : { filedUnder }), ...(parts ? { parts } : {}) }, ...elsewhere(was.entry)])
    }
    const { filedUnder, parts } = filingOf(typed)
    const isEdited = areLinesChanged(was ? registerRows(was.entry)[0]!.parts : [], parts)
    return entry([{ ...left, ...(filedUnder === undefined ? {} : { filedUnder }), ...(isEdited ? { hasOwnLines: true } : stillEstimated) }, ...parts.map(postingFor)])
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
