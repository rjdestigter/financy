import { Match, Schema } from "effect"
import {
  AccountId, CatalogueItemId, CategoryId, Cents, Day, EntryId, LineId, Moment, Money, PartId, ReceiptId, RowId,
  ScheduledItemId
} from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

/** What one part of a payment was: an item on a receipt, a charge on a bill. */
export const Line = Schema.Struct({
  id: LineId,
  name: Schema.String,
  quantity: opt(Schema.Finite),
  unit: opt(Schema.String),
  billLine: opt(PartId),
  item: opt(CatalogueItemId),
  /** It has no category of its own: it goes wherever the whole payment is filed. */
  followsPayment: opt(Schema.Boolean),
  /** The app worked out its amount, and does so again when it knows better. Gone once a person says what the payment was made of. */
  workedOut: opt(Schema.Boolean)
})
export type Line = typeof Line.Type

/** The scheduled payment a row stands for. A pay deposit that's no pay day's has no date. */
export const Settles = Schema.Struct({ item: ScheduledItemId, nominal: opt(Day) })
export type Settles = typeof Settles.Type

/** What the bank's file said, as it said it. Never changed after import. */
export const BankFacts = Schema.Struct({
  /** Fingerprint of the bank's row, so importing it again adds nothing. */
  fingerprint: opt(Schema.String),
  description: opt(Schema.String),
  /** The balance the bank printed after this row. */
  balance: opt(Cents),
  /** As printed, such as "€9.99". */
  foreignAmount: opt(Schema.String)
})
export type BankFacts = typeof BankFacts.Type

/** Where part of a row's money went, signed like the row. */
export const RowPart = Schema.Struct({ amount: Cents, category: opt(CategoryId), line: opt(Line) })
export type RowPart = typeof RowPart.Type

/** The parts of a row, where it has any, make up the whole of it. */
export const partsAddUp = ({ amount, parts }: { readonly amount: Cents; readonly parts?: ReadonlyArray<RowPart> }): boolean =>
  parts === undefined || Money.addUpTo(parts.map((x) => x.amount), amount)

/** Whether a payment that's in lines, or that was, is made of something else now. Only being filed elsewhere, with the lines that go along, is no change. */
export const areLinesChanged = (before: ReadonlyArray<RowPart>, now: ReadonlyArray<RowPart>): boolean => {
  const isSplit = [before, now].some((parts) => parts.length > 1 || parts.some((p) => p.line))
  const told = (parts: ReadonlyArray<RowPart>) => JSON.stringify(parts.map(({ amount, category, line }) =>
    [amount, line?.name, line?.quantity, line?.unit, line?.billLine, line && (line.followsPayment || category === undefined) ? "along" : category]))
  return isSplit && told(before) !== told(now)
}

/** A payment's parts, and what the whole of it is under where none of them says so. */
export interface Filing {
  readonly parts: ReadonlyArray<RowPart>
  readonly filedUnder?: CategoryId
}

/** Filed under another category: the lines with one of their own keep it, and everything else goes along. */
export const filedAs = (parts: ReadonlyArray<RowPart>, category: CategoryId | undefined): Filing => {
  const under = category === undefined ? {} : { category }
  const lines = parts.flatMap(({ amount, category: own, line }): ReadonlyArray<RowPart> =>
    line === undefined ? [] : own !== undefined && !line.followsPayment ? [{ amount, category: own, line }] : [{ amount, ...under, line: { ...line, followsPayment: true } }])
  const others = parts.filter((p) => p.line === undefined)
  return others.length > 0
    ? { parts: [...lines, { amount: Money.sum(others.map((p) => p.amount)), ...under }] }
    : { parts: lines, ...(category === undefined ? {} : { filedUnder: category }) }
}

/**
 * Money into (positive) or out of (negative) one of the household's own accounts: the row a bank shows for it. The two
 * sides of a move can carry different words and clear on different days, so each keeps its own.
 */
export const AccountPosting = Schema.Struct({
  to: Schema.Literal("account"),
  account: AccountId,
  amount: Cents,
  row: RowId,
  /** Where these differ from the entry's. */
  day: opt(Day),
  payee: opt(Schema.String),
  memo: opt(Schema.String),
  bank: opt(BankFacts),
  settles: opt(Settles),
  /** When it was typed in, or recorded by the app. */
  recordedAt: opt(Moment),
  receipt: opt(ReceiptId),
  /** The app wrote it down on its day for what was expected, and nobody has said since what it came to. */
  isEstimated: opt(Schema.Literal(true)),
  /** Someone wrote its lines, or changed what a receipt gave it, so no receipt takes their place by itself. */
  hasOwnLines: opt(Schema.Literal(true)),
  /** Where someone put it among its account's rows of a day. It says nothing once the row is on another day. */
  place: opt(Schema.Struct({ day: Day, at: Schema.Int })),
  /** Import couldn't file it. */
  needsReview: opt(Schema.Boolean),
  /** Filed by a payee rule and not looked at yet. */
  awaitingReview: opt(Schema.Boolean),
  /** What the whole payment is filed under, where the other postings don't already say: a split, or a loan payment. */
  filedUnder: opt(CategoryId),
  /** What it was made of, when the entry's other side is an account and can't say: a mortgage payment's interest, say. */
  parts: opt(Schema.Array(RowPart).check(Schema.isMinLength(1)))
}).check(Schema.makeFilter((p: { readonly amount: Cents; readonly parts?: ReadonlyArray<RowPart> }) =>
  partsAddUp(p) || "the parts of a payment should add up to it"))
export type AccountPosting = typeof AccountPosting.Type

/** From a statement, so importing that again would bring it back. */
export const isImported = ({ bank }: AccountPosting): boolean => bank?.fingerprint !== undefined

/** Spending (positive) or income (negative) under a category. */
export const CategoryPosting = Schema.Struct({
  to: Schema.Literal("category"),
  category: CategoryId,
  amount: Cents,
  line: opt(Line)
})
export type CategoryPosting = typeof CategoryPosting.Type

/** The other side isn't known yet: it waits to be filed. */
export const UnfiledPosting = Schema.Struct({ to: Schema.Literal("unfiled"), amount: Cents, line: opt(Line) })
export type UnfiledPosting = typeof UnfiledPosting.Type

/** On its way between the household's accounts: a move whose other side hasn't been seen. */
export const TransitPosting = Schema.Struct({
  to: Schema.Literal("transit"),
  amount: Cents,
  /** What the budget counts it under: a loan payment, say. */
  category: opt(CategoryId),
  line: opt(Line)
})
export type TransitPosting = typeof TransitPosting.Type

/** What was there before the ledger began, or what makes up a difference with a known balance. */
export const EquityPosting = Schema.Struct({ to: Schema.Literal("equity"), amount: Cents })
export type EquityPosting = typeof EquityPosting.Type

export const Posting = Schema.Union([AccountPosting, CategoryPosting, UnfiledPosting, TransitPosting, EquityPosting])
export type Posting = typeof Posting.Type

/** The other side of a part of a row. */
export const postingFor = ({ amount, category, line }: RowPart): Posting =>
  category === undefined
    ? { to: "unfiled", amount: Money.negate(amount), ...(line && { line }) }
    : { to: "category", category, amount: Money.negate(amount), ...(line && { line }) }

/** The one rule of the ledger: money put somewhere came from somewhere, so an entry's postings add up to zero. */
export const isBalanced = (postings: ReadonlyArray<Posting>): boolean =>
  Money.addUpTo(postings.map((p) => p.amount), Money.zero)

const Postings = Schema.Array(Posting).check(
  Schema.makeFilter((all: ReadonlyArray<Posting>) => isBalanced(all) || "the sides of an entry should add up to zero")
)

/** Something that happened. */
export const RecordedEntry = Schema.Struct({
  kind: Schema.Literal("recorded"),
  id: EntryId,
  day: Day,
  payee: Schema.String,
  memo: Schema.String,
  /** Between the household's own accounts. */
  isMove: Schema.Boolean,
  postings: Postings
})
export type RecordedEntry = typeof RecordedEntry.Type

const accountAgainstEquity = {
  id: EntryId,
  day: Day,
  account: AccountId,
  amount: Cents
}

/** What an account held before its first entry. Each account has one. */
export const OpeningEntry = Schema.Struct({
  kind: Schema.Literal("opening"),
  ...accountAgainstEquity,
  /**
   * The known balance it was worked back from. What that balance had in it comes out of the opening, whenever it's
   * recorded, and goes back there when it's taken out. Missing: the opening's own day.
   */
  workedBackFrom: opt(Schema.Struct({ day: Day, setAt: opt(Moment) }))
})
export type OpeningEntry = typeof OpeningEntry.Type

/**
 * What makes an account agree with a balance it's known to have had, for as far as its entries don't. One of nothing says
 * that they do. What's recorded or taken out later, and was in that balance already, is made up here.
 */
export const AdjustmentEntry = Schema.Struct({
  kind: Schema.Literal("adjustment"),
  ...accountAgainstEquity,
  /** When that balance was set. */
  setAt: opt(Moment)
})
export type AdjustmentEntry = typeof AdjustmentEntry.Type

export const Entry = Schema.Union([RecordedEntry, OpeningEntry, AdjustmentEntry])
export type Entry = typeof Entry.Type

/** A movement in one account, whatever kind of entry made it. */
export interface Movement {
  readonly account: AccountId
  readonly day: Day
  readonly amount: Cents
}

export const accountPostings = (e: RecordedEntry): ReadonlyArray<AccountPosting> =>
  e.postings.filter((p) => p.to === "account")

export const movements = (e: Entry): ReadonlyArray<Movement> =>
  Match.value(e).pipe(
    Match.discriminatorsExhaustive("kind")({
      recorded: (r) =>
        accountPostings(r).map((p) => ({ account: p.account, day: p.day ?? r.day, amount: p.amount })),
      opening: (o) => [{ account: o.account, day: o.day, amount: o.amount }],
      adjustment: (a) => [{ account: a.account, day: a.day, amount: a.amount }]
    })
  )

/** An entry's postings, its equity side included: what adds up to zero. */
export const postingsOf = (
  e: Entry
): ReadonlyArray<Posting | { readonly to: "account"; readonly account: AccountId; readonly amount: Cents }> =>
  e.kind === "recorded"
    ? e.postings
    : [{ to: "account", account: e.account, amount: e.amount }, { to: "equity", amount: Money.negate(e.amount) }]

/** The entry with what's under one category under another. The same one when nothing is. */
export const refiledEntry = (e: RecordedEntry, from: CategoryId, into: CategoryId): RecordedEntry => {
  const isIts = (x: { readonly category?: CategoryId }): boolean => x.category === from
  const postings = e.postings.map((p): Posting => {
    if (p.to === "category" || p.to === "transit") return isIts(p) ? { ...p, category: into } : p
    if (p.to !== "account" || (p.filedUnder !== from && !p.parts?.some(isIts))) return p
    return { ...p, ...(p.filedUnder === from ? { filedUnder: into } : {}), ...(p.parts ? { parts: p.parts.map((x) => (isIts(x) ? { ...x, category: into } : x)) } : {}) }
  })
  return postings.every((p, i) => p === e.postings[i]) ? e : { ...e, postings }
}
