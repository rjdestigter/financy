import { Match, Result, Schema } from "effect"
import {
  type AccountId, type CatalogueItemId, type CategoryId, type Cents, Day, Days, type EntryId, type LineId, type Moment, Money, remembered, type RowId, type ScheduledItemId
} from "../../shared-kernel/index.ts"
import {
  Account, type AccountDetails, type CardHabit, type CardPaymentKey, type CardPaymentMove, describedAs, groupOf, isCash, type KnownBalance, problemWithDetails
} from "./account.ts"
import {
  Category, type CategoryRole, type GroupDetails, neighbourOf, type NewCategory, problemWithMerging, problemWithMoving, problemWithNewCategory, problemWithRemoving,
  problemWithRenaming, withArchived, withCategory, withCategoryMerged, withCategoryMoved, withGroup, withPlacesTraded
} from "./category.ts"
import {
  accountPostings, areLinesChanged, type AccountPosting, type AdjustmentEntry, Entry, isBalanced, isImported, movements, type OpeningEntry,
  partsAddUp, type Posting, postingFor, type RecordedEntry, refiledEntry, type RowPart, type Settles
} from "./entry.ts"
import { register, registerRows } from "./register.ts"
import { type ReviewChoice, reviewed, saidToMove } from "./review.ts"
import { billedAs, type BillSplit, type LineLink, type ReceiptSplit, relinked, splitBy, unsplit, withLinesCalled, withLinks, withoutReceipt } from "./splitting.ts"

/** The first thing that comes twice, if any. */
const repeated = (ids: ReadonlyArray<string>): string | undefined => {
  const seen = new Set<string>()
  return ids.find((id) => seen.size === seen.add(id).size)
}

/**
 * Only a move is in two accounts, the one it left and the one it came into. A purchase paid from two is an entry for each,
 * as each account's bank shows it.
 */
const isInTooMany = (e: RecordedEntry): boolean => accountPostings(e).length > (e.isMove ? 2 : 1)

/**
 * What's wrong with a ledger as a whole, in words, or undefined when it's sound. Every balance rests on this, so a file
 * is held to it as much as a command is. A row can name an account that isn't there any more: it counts nowhere.
 */
export const unsound = ({ accounts, categories, entries }: LedgerParts): string | undefined => {
  const opened = entries.flatMap((e) => (e.kind === "opening" ? [e.account] : []))
  const known = new Set(accounts.map((a) => a.id))
  return repeated(accounts.map((a) => a.id)) !== undefined ? "two accounts have the same id"
    : repeated(categories.map((c) => c.id)) !== undefined ? "two categories have the same id"
    : repeated(entries.map((e) => e.id)) !== undefined ? "two entries have the same id"
    : repeated(entries.flatMap((e) => (e.kind === "recorded" ? accountPostings(e).map((p) => p.row) : []))) !== undefined
    ? "two rows have the same id"
    : repeated(opened) !== undefined ? "an account has two openings"
    : opened.length !== known.size || opened.some((a) => !known.has(a)) ? "an account has no opening, or an opening has no account"
    : entries.some((e) => e.kind === "adjustment" && !known.has(e.account)) ? "an adjustment has no account"
    : entries.some((e) => e.kind === "recorded" && accountPostings(e).length === 0) ? "an entry is in no account"
    : entries.some((e) => e.kind === "recorded" && isInTooMany(e)) ? "an entry is in too many accounts"
    : undefined
}

const parts = {
  /** In the order shown. */
  accounts: Schema.Array(Account),
  /** In the order shown, among siblings. */
  categories: Schema.Array(Category),
  entries: Schema.Array(Entry)
}
interface LedgerParts {
  readonly accounts: ReadonlyArray<Account>
  readonly categories: ReadonlyArray<Category>
  readonly entries: ReadonlyArray<Entry>
}

/** The ledger: the household's accounts, the categories money comes from and goes to, and every entry between them. */
export const Ledger = Schema.Struct(parts).check(
  Schema.makeFilter((l: LedgerParts) => unsound(l) ?? true)
)
export type Ledger = typeof Ledger.Type

export const emptyLedger: Ledger = { accounts: [], categories: [], entries: [] }

// ── Reading ─────────────────────────────────────────────────────────────────────────────────────────────────────────

export const findAccount = (ledger: Ledger, id: AccountId): Account | undefined =>
  ledger.accounts.find((a) => a.id === id)

/** An account's balance at the end of a day: the sum of its postings up to it. The only way a balance is worked out. */
export const balanceOn = (ledger: Ledger, account: AccountId, day: Day): Cents =>
  Money.sum(
    ledger.entries.flatMap(movements).filter((m) => m.account === account && m.day <= day).map((m) => m.amount)
  )

/** Every account's balance at the end of a day, in one pass. */
export const balancesOn = (ledger: Ledger, day: Day): ReadonlyMap<AccountId, Cents> => {
  const totals = new Map(ledger.accounts.map((a) => [a.id, Money.zero]))
  for (const e of ledger.entries) {
    for (const m of movements(e)) {
      const so = totals.get(m.account)
      if (so !== undefined && m.day <= day) totals.set(m.account, Money.add(so, m.amount))
    }
  }
  return totals
}

/** What changed each account, found once for a ledger: it never changes itself. */
const movementsOf = remembered((ledger: Ledger) => Map.groupBy(ledger.entries.flatMap(movements), (m) => m.account))

/**
 * Each account's balance at the end of every day from one to another. Undefined before its first line, when nobody knows
 * what it had.
 */
export const balancesEachDay = (ledger: Ledger, from: Day, through: Day): ReadonlyMap<AccountId, ReadonlyArray<Cents | undefined>> => {
  const moved = movementsOf(ledger)
  return new Map(ledger.accounts.map(({ id }) => {
    const mine = moved.get(id) ?? [], byDay = Map.groupBy(mine, (m) => m.day)
    const first = mine.reduce((so, m) => Math.min(so, m.day), Infinity)
    let balance = Money.sum(mine.filter((m) => m.day < from).map((m) => m.amount))
    return [id, Array.from({ length: Math.max(0, through - from + 1) }, (_, i) => {
      const day = Days.addDays(from, i)
      balance = Money.sum([balance, ...(byDay.get(day) ?? []).map((m) => m.amount)])
      return day < first ? undefined : balance
    })] as const
  }))
}

/** How long before a known balance something typed in later can still count: a statement can lag a few days. */
export const typedInWindow = 7

/**
 * Whether a row moves the balance beyond what the account is known to have had. It does when it's dated after that day,
 * or was typed in since the balance was set and is dated within a week before it. Anything else was in it already.
 */
export const countsSinceKnown = (
  known: Pick<KnownBalance, "day" | "setAt">,
  row: { readonly day: Day; readonly recordedAt?: Moment }
): boolean =>
  row.day > known.day ||
  (row.recordedAt !== undefined &&
    Days.daysBetween(row.day, known.day) <= typedInWindow &&
    row.recordedAt > (known.setAt ?? -Infinity))

// ── Changing ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** What someone can ask of the ledger. Ids and times come from outside, so deciding is a pure function. */
export type LedgerCommand =
  | { readonly kind: "openAccount"; readonly account: Account; readonly entry: EntryId }
  | { readonly kind: "addCategory"; readonly category: NewCategory }
  /** What's filed under it, and what's inside it, stays with it. */
  | { readonly kind: "renameCategory"; readonly category: CategoryId; readonly name: string }
  /** `parent` undefined makes it a group of its own. */
  | { readonly kind: "moveCategory"; readonly category: CategoryId; readonly parent: CategoryId | undefined }
  /** What a group is: everything inside it is too. */
  | { readonly kind: "describeGroup"; readonly category: CategoryId; readonly details: GroupDetails }
  /** Puts one away with everything inside it, or brings it back with what it's in. What's filed there stays. */
  | { readonly kind: "archiveCategory"; readonly category: CategoryId; readonly isArchived: boolean }
  /** Trades places with the one above (-1) or below (1) it. */
  | { readonly kind: "nudgeCategory"; readonly category: CategoryId; readonly by: -1 | 1 }
  /** Everything under one goes under another, with what's inside it, and the first is gone. */
  | { readonly kind: "mergeCategory"; readonly category: CategoryId; readonly into: CategoryId }
  /** Only one that nothing is filed under. */
  | { readonly kind: "removeCategory"; readonly category: CategoryId }
  /** Files what the app works out under one that's here. No other has that job by then. */
  | { readonly kind: "giveRole"; readonly category: CategoryId; readonly role: CategoryRole }
  | { readonly kind: "recordEntry"; readonly entry: RecordedEntry; readonly adjustments: ReadonlyArray<EntryId> }
  /**
   * Records what a statement has, all of it or nothing: entries that weren't here, ones that are something else now that the
   * bank has said its part, and ones another has in it since. `adjustments` has an id for each account of each of those, and
   * for what each was before.
   */
  | {
    readonly kind: "recordStatement"
    readonly added: ReadonlyArray<RecordedEntry>
    readonly revised: ReadonlyArray<RecordedEntry>
    readonly removed: ReadonlyArray<EntryId>
    readonly adjustments: ReadonlyArray<EntryId>
  }
  | { readonly kind: "setKnownBalance"; readonly account: AccountId; readonly known: KnownBalance; readonly adjustment: EntryId; readonly today: Day }
  /**
   * Takes a row out, and the other side of its move when that was typed in too: a side that came from a statement stays, on
   * its way to or from somewhere. `adjustments` has an id for each account it's in.
   */
  | { readonly kind: "removeRow"; readonly row: RowId; readonly adjustments: ReadonlyArray<EntryId> }
  /** Says what a row was for, in other words or under other categories. What the bank said of it stays. */
  | {
    readonly kind: "fileRow"
    readonly row: RowId
    readonly payee: string
    readonly memo: string
    /** What it was for, signed like the row. Missing: as it was. */
    readonly parts?: ReadonlyArray<RowPart>
    /** What the whole of it is under, where the parts don't say. */
    readonly filedUnder?: CategoryId
  }
  /** Says that a row a bank reported is one side of a move between the household's own accounts, or that it isn't. */
  | { readonly kind: "sayMove"; readonly row: RowId; readonly isMove: boolean }
  /** Puts an account's rows of one day in the order its bank has them. All of them are named. */
  | { readonly kind: "orderDay"; readonly account: AccountId; readonly day: Day; readonly rows: ReadonlyArray<RowId> }
  /** Other words for rows. Nothing else about them changes: one that waits to be looked at still does. */
  | { readonly kind: "renameRows"; readonly rows: ReadonlyArray<{ readonly row: RowId; readonly payee: string; readonly memo: string }> }
  /** Takes rows off the list to review, each group as chosen. What doesn't wait is left alone. */
  | { readonly kind: "reviewRows"; readonly rows: ReadonlyArray<RowId>; readonly choice: ReviewChoice }
  /** Puts a payment in the lines of its receipt. They make up the whole of it, or it's refused. */
  | { readonly kind: "splitRow" } & ReceiptSplit
  /** Takes a receipt off a payment: the lines it gave, unless they're to stay, and its note. A bill's lines stay. */
  | { readonly kind: "unsplitRow"; readonly row: RowId; readonly note: string; readonly keepsLines?: boolean }
  /** Says what a payment was for, as its bill has it. `adjustments` has two ids, for when its amount changes. */
  | { readonly kind: "billRow"; readonly adjustments: ReadonlyArray<EntryId> } & BillSplit
  /** Says what lines are. One that had no category of its own gets the item's. */
  | { readonly kind: "linkLines"; readonly links: ReadonlyArray<LineLink> }
  /** Lines that were one thing are another, or nothing known. Where they're filed stays. */
  | { readonly kind: "relinkLines"; readonly from: CatalogueItemId; readonly to: CatalogueItemId | undefined }
  /** Gives lines a name, such as what the item they are is called. */
  | { readonly kind: "renameLines"; readonly lines: ReadonlyArray<LineId>; readonly name: string }
  /** Entries that stood for an item's payment stand for the one due on another date now. */
  | { readonly kind: "restateSettled"; readonly item: ScheduledItemId; readonly entries: ReadonlyArray<{ readonly entry: EntryId; readonly nominal: Day }> }
  /** These items are gone: what stood for their payments stays, and stands for nothing. */
  | { readonly kind: "freeSettled"; readonly items: ReadonlyArray<ScheduledItemId> }
  /** What entries stood for before a change that's taken back. */
  | { readonly kind: "settleAgain"; readonly settled: ReadonlyArray<SettledRow> }
  /** Takes another account's place in the list, within its group. */
  | { readonly kind: "moveAccount"; readonly account: AccountId; readonly onto: AccountId }
  | { readonly kind: "describeAccount"; readonly account: AccountId; readonly details: AccountDetails }
  /** Only one that nothing went through. */
  | { readonly kind: "removeAccount"; readonly account: AccountId }
  /** How a card is paid, and from where. Without either, its payments aren't forecast. */
  | { readonly kind: "setCardPayment"; readonly card: AccountId; readonly habit: CardHabit | undefined; readonly from: AccountId | undefined }
  /** Whether the day fits is for whoever works the card's payments out. No day puts the payment back on its own. */
  | {
    readonly kind: "moveCardPayment"
    readonly card: AccountId
    readonly payment: CardPaymentKey
    readonly to: Day | undefined
    readonly today: Day
  }

/** What happened, in the ledger's words. */
export type LedgerEvent =
  | { readonly kind: "accountOpened"; readonly account: Account; readonly opening: OpeningEntry }
  | { readonly kind: "categoryAdded"; readonly category: NewCategory }
  | { readonly kind: "categoryRenamed"; readonly category: CategoryId; readonly name: string }
  | { readonly kind: "categoryMoved"; readonly category: CategoryId; readonly parent: CategoryId | undefined }
  | { readonly kind: "groupDescribed"; readonly category: CategoryId; readonly details: GroupDetails }
  | { readonly kind: "categoryArchived"; readonly category: CategoryId; readonly isArchived: boolean }
  | { readonly kind: "placesTraded"; readonly category: CategoryId; readonly with: CategoryId }
  | { readonly kind: "categoryMerged"; readonly category: CategoryId; readonly into: CategoryId }
  | { readonly kind: "categoryRemoved"; readonly category: CategoryId }
  | { readonly kind: "roleGiven"; readonly category: CategoryId; readonly role: CategoryRole }
  | { readonly kind: "entryRecorded"; readonly entry: RecordedEntry }
  | { readonly kind: "entryRemoved"; readonly entry: EntryId }
  /** The entry is this now, in the same place. */
  | { readonly kind: "entryRestated"; readonly entry: RecordedEntry }
  | { readonly kind: "balanceKnown"; readonly account: AccountId; readonly known: KnownBalance }
  /** The account's opening is this now. */
  | { readonly kind: "openingRestated"; readonly opening: OpeningEntry }
  /** The account's adjustment for that day is this now. */
  | { readonly kind: "balanceAdjusted"; readonly adjustment: AdjustmentEntry }
  | { readonly kind: "adjustmentsDropped"; readonly account: AccountId; readonly after: Day }
  | { readonly kind: "accountDescribed"; readonly account: AccountId; readonly details: AccountDetails }
  | { readonly kind: "accountRemoved"; readonly account: AccountId }
  | { readonly kind: "accountsOrdered"; readonly accounts: ReadonlyArray<AccountId> }
  | { readonly kind: "cardPaymentSet"; readonly card: AccountId; readonly pays: { readonly habit: CardHabit; readonly from: AccountId } | undefined }
  /** The card's moved payments are these now. */
  | { readonly kind: "cardPaymentsMoved"; readonly card: AccountId; readonly moves: ReadonlyArray<CardPaymentMove> }

export class LedgerRefusal extends Schema.TaggedError<LedgerRefusal>()("LedgerRefusal", {
  reason: Schema.Literals([
    "unbalanced", "tooManyAccounts", "noAccount", "unknownRow", "isMove", "unknownAccount", "unknownCategory", "alreadyThere", "missingId", "sameAccount", "otherGroup",
    "notYet", "isImported", "badName", "cannotMove", "notEstimated", "badDetails", "inUse"
  ]),
  message: Schema.String
}) {}

type Decision = Result.Result<ReadonlyArray<LedgerEvent>, LedgerRefusal>

const refuse = (reason: LedgerRefusal["reason"], message: string): Decision =>
  Result.fail(new LedgerRefusal({ reason, message }))

const openingOf = (ledger: Ledger, account: AccountId): OpeningEntry | undefined =>
  ledger.entries.find((e): e is OpeningEntry => e.kind === "opening" && e.account === account)

const adjustmentOn = (ledger: Ledger, account: AccountId, day: Day): AdjustmentEntry | undefined =>
  ledger.entries.find((e): e is AdjustmentEntry => e.kind === "adjustment" && e.account === account && e.day === day)

/** Adds `amount` to what the account's adjustment for a day makes up. `setAt` is for a balance that was set just now. */
const adjust = (ledger: Ledger, account: AccountId, day: Day, amount: Cents, id: EntryId, setAt?: Moment): ReadonlyArray<LedgerEvent> => {
  const now = adjustmentOn(ledger, account, day), at = setAt ?? now?.setAt
  return [{
    kind: "balanceAdjusted",
    adjustment: {
      kind: "adjustment", id: now?.id ?? id, day, account, amount: Money.add(now?.amount ?? Money.zero, amount),
      ...(at === undefined ? {} : { setAt: at })
    }
  }]
}

const whenKnown = ({ day, setAt }: Pick<KnownBalance, "day" | "setAt">) => (setAt === undefined ? { day } : { day, setAt })

const decideOpenAccount = (
  ledger: Ledger,
  { account, entry }: Extract<LedgerCommand, { kind: "openAccount" }>
): Decision =>
  findAccount(ledger, account.id)
    ? refuse("alreadyThere", "That account is already there.")
    : Result.succeed([{
      kind: "accountOpened",
      account,
      opening: {
        kind: "opening", id: entry, day: account.known.day, account: account.id, amount: account.known.amount, workedBackFrom: whenKnown(account.known)
      }
    }])

/**
 * Where a row that a known balance already has in it is made up, so that it doesn't move that balance or any after it: in
 * the opening when that was worked back from a balance with the row in it, else on the day of the first one that has it.
 * Undefined when none has.
 */
const madeUpIn = (ledger: Ledger, { id, known }: Account, entry: RecordedEntry, posting: AccountPosting): "opening" | Day | undefined => {
  const day = posting.day ?? entry.day, opening = openingOf(ledger, id)
  const row = posting.recordedAt === undefined ? { day } : { day, recordedAt: posting.recordedAt }
  if (opening && !countsSinceKnown(opening.workedBackFrom ?? { day: opening.day }, row)) return "opening"
  const adjusted = ledger.entries
    .flatMap((e) => (e.kind === "adjustment" && e.account === id && e.day < known.day ? [whenKnown(e)] : []))
    .toSorted((a, b) => a.day - b.day)
  return [...adjusted, known].find((k) => !countsSinceKnown(k, row))?.day
}

/**
 * A ledger saved before openings said what they were worked back from. That's the known balance, as far as nothing had to
 * be made up since; with an adjustment there's no telling, so only what comes before the opening goes into it.
 * One saved a little later can still name a balance that a back-dated one has replaced: it's from that one since.
 */
export const withOpeningsExplained = (ledger: Ledger): Ledger => {
  const adjustments = Map.groupBy(ledger.entries.filter((e) => e.kind === "adjustment"), (e) => e.account)
  return {
    ...ledger,
    entries: ledger.entries.map((e) => {
      const known = e.kind === "opening" ? findAccount(ledger, e.account)?.known : undefined
      if (e.kind !== "opening" || !known) return e
      const adjusted = adjustments.get(e.account) ?? []
      const from = e.workedBackFrom ?? (adjusted.length > 0 ? { day: e.day } : whenKnown(known))
      const first = [...adjusted, known].reduce<Pick<KnownBalance, "day" | "setAt">>((so, k) => (k.day < so.day ? k : so), from)
      return { ...e, workedBackFrom: whenKnown(first) }
    })
  }
}

/** What a row in an account asks for besides itself. The opening is always from before the first row. */
const absorb = (ledger: Ledger, entry: RecordedEntry, posting: AccountPosting, id: EntryId): ReadonlyArray<LedgerEvent> => {
  const account = findAccount(ledger, posting.account)
  if (!account) return []
  const opening = openingOf(ledger, posting.account), where = madeUpIn(ledger, account, entry, posting)
  const day = Days.earliest(opening?.day ?? Infinity as Day, Days.addDays(posting.day ?? entry.day, -1))
  // Its day can change here; what it was worked back from can't.
  const restated = opening && { ...opening, workedBackFrom: opening.workedBackFrom ?? { day: opening.day }, day, amount: where === "opening" ? Money.subtract(opening.amount, posting.amount) : opening.amount }
  return [
    ...(restated && (restated.day !== opening.day || restated.amount !== opening.amount) ? [{ kind: "openingRestated", opening: restated } as const] : []),
    ...(typeof where === "number" ? adjust(ledger, posting.account, where, Money.negate(posting.amount), id) : [])
  ]
}

/** Why an entry can't be in the ledger, whatever else is. */
const problemWithEntry = (ledger: Ledger, categories: ReadonlySet<CategoryId>, entry: RecordedEntry): readonly [LedgerRefusal["reason"], string] | undefined => {
  const rows = accountPostings(entry)
  return rows.length === 0 ? ["noAccount", "Pick the account it's in."]
    : new Set(rows.map((r) => r.account)).size < rows.length ? ["sameAccount", "A move needs two different accounts."]
    : isInTooMany(entry) ? ["tooManyAccounts", "Record what each account paid by itself."]
    : !isBalanced(entry.postings) ? ["unbalanced", "The two sides don't add up to the same amount."]
    : !rows.every(partsAddUp) ? ["unbalanced", "The parts of a payment don't add up to it."]
    : rows.some((r) => !findAccount(ledger, r.account)) ? ["unknownAccount", "That account isn't there any more."]
    : entry.postings.some((p) => p.to === "category" && !categories.has(p.category)) ? ["unknownCategory", "That category isn't there any more."]
    : undefined
}

const decideRecordStatement = (
  ledger: Ledger,
  { added, adjustments, removed, revised }: Omit<Extract<LedgerCommand, { kind: "recordStatement" }>, "kind">
): Decision => {
  const recorded = new Map(recordedIn(ledger).map((e) => [e.id, e])), going = new Set([...removed, ...revised.map((e) => e.id)])
  const before = [...going].map((id) => recorded.get(id)).filter((e) => e !== undefined)
  if (before.length < going.size || going.size < removed.length + revised.length) return notThere()
  const now = [...revised, ...added], categories = new Set(ledger.categories.map((c) => c.id))
  for (const entry of now) {
    const wrong = problemWithEntry(ledger, categories, entry)
    if (wrong) return refuse(...wrong)
  }
  const stays = ledger.entries.filter((e) => !going.has(e.id as EntryId))
  if (repeated([...stays, ...now].map((e) => e.id)) || repeated([...stays, ...now].flatMap((e) => (e.kind === "recorded" ? accountPostings(e).map((p) => p.row) : [])))) {
    return refuse("alreadyThere", "That's already recorded.")
  }
  if (repeated([...adjustments, ...ledger.entries.map((e) => e.id), ...added.map((e) => e.id)])) return refuse("alreadyThere", "The id for an adjustment is taken.")
  const sides = (some: ReadonlyArray<RecordedEntry>) => some.flatMap((entry) => accountPostings(entry).map((posting) => ({ entry, posting })))
  if (adjustments.length < sides([...before, ...now]).length) return refuse("missingId", "Each account in the entry needs an id for its adjustment.")
  const ids = adjustments.values(), next = () => ids.next().value as EntryId
  // What one side asks for can depend on what the one before it did, so each is worked out from there.
  const events: Array<LedgerEvent> = []
  let so = ledger
  const carryOut = (some: ReadonlyArray<LedgerEvent>) => {
    for (const e of some) {
      events.push(e)
      so = evolve(so, e)
    }
  }
  carryOut(removed.map((entry) => ({ kind: "entryRemoved", entry })))
  carryOut(revised.map((entry) => ({ kind: "entryRestated", entry })))
  for (const { entry, posting } of sides(before)) carryOut(release(so, entry, posting, next()))
  carryOut(added.map((entry) => ({ kind: "entryRecorded", entry })))
  for (const { entry, posting } of sides(now)) carryOut(absorb(so, entry, posting, next()))
  return Result.succeed(events)
}

const decideRecordEntry = (ledger: Ledger, { adjustments, entry }: Extract<LedgerCommand, { kind: "recordEntry" }>): Decision =>
  decideRecordStatement(ledger, { added: [entry], revised: [], removed: [], adjustments })

const decideSetKnownBalance = (
  ledger: Ledger,
  { account, adjustment, known, today }: Extract<LedgerCommand, { kind: "setKnownBalance" }>
): Decision => {
  if (!findAccount(ledger, account)) return refuse("unknownAccount", "That account isn't there any more.")
  if (known.day > today) return refuse("notYet", "Pick today or an earlier day: a balance is one the account has had.")
  if (ledger.entries.some((e) => e.id === adjustment)) return refuse("alreadyThere", "The id for an adjustment is taken.")
  const opening = openingOf(ledger, account)
  const settled: ReadonlyArray<LedgerEvent> = [
    { kind: "balanceKnown", account, known },
    // What made up a later difference was measured from the balance this one replaces.
    { kind: "adjustmentsDropped", account, after: known.day },
    // It's worked back from this one too when the balance it came from was a later one.
    ...(opening && (opening.day > known.day || (opening.workedBackFrom ?? opening).day > known.day)
      ? [{ kind: "openingRestated", opening: { ...opening, day: Days.earliest(opening.day, known.day), workedBackFrom: whenKnown(known) } } as const]
      : [])
  ]
  const after = settled.reduce(evolve, ledger)
  const difference = Money.subtract(known.amount, balanceOn(after, account, known.day))
  return Result.succeed([...settled, ...adjust(after, account, known.day, difference, adjustment, known.setAt)])
}

const findRow = (ledger: Ledger, row: RowId) => {
  for (const entry of ledger.entries) {
    const posting = entry.kind === "recorded" ? accountPostings(entry).find((p) => p.row === row) : undefined
    if (entry.kind === "recorded" && posting) return { entry, posting }
  }
  return undefined
}
const notThere = () => refuse("unknownRow", "That transaction isn't there any more.")

/** What taking a row out asks for besides that. A balance known to have been there, with the row in it, still was. */
const release = (ledger: Ledger, entry: RecordedEntry, posting: AccountPosting, id: EntryId): ReadonlyArray<LedgerEvent> => {
  const account = findAccount(ledger, posting.account), opening = openingOf(ledger, posting.account)
  if (!account) return []
  const where = madeUpIn(ledger, account, entry, posting)
  return typeof where === "number" ? adjust(ledger, posting.account, where, posting.amount, id)
    : where === "opening" && opening ? [{ kind: "openingRestated", opening: { ...opening, amount: Money.add(opening.amount, posting.amount) } }]
    : []
}

/** What's left of a transfer when its other side is taken out: what it was for stays with it. */
export const withoutOtherSide = (entry: RecordedEntry, kept: AccountPosting): RecordedEntry => {
  const { parts: _, ...mine } = kept, was = registerRows(entry).find((r) => r.row === kept.row)
  return {
    ...entry,
    postings: [mine, ...(was?.parts ?? [{ amount: kept.amount }]).map(({ amount, ...forWhat }: RowPart): Posting => ({ to: "transit", amount: Money.negate(amount), ...forWhat }))]
  }
}

/** The entry with other words for what its sides settle. The same one when none of them says. */
const settling = (entry: RecordedEntry, as: (settles: Settles) => Settles | undefined): ReadonlyArray<LedgerEvent> => {
  const postings = entry.postings.map((p): Posting => {
    if (p.to !== "account" || !p.settles) return p
    const { settles, ...posting } = p, now = as(settles)
    return now === settles ? p : now ? { ...posting, settles: now } : posting
  })
  return postings.every((p, i) => p === entry.postings[i]) ? [] : [{ kind: "entryRestated", entry: { ...entry, postings } }]
}

const recordedIn = (ledger: Ledger): ReadonlyArray<RecordedEntry> => ledger.entries.filter((e) => e.kind === "recorded")

const decideRestateSettled = (ledger: Ledger, { entries, item }: Extract<LedgerCommand, { kind: "restateSettled" }>): Decision => {
  const to = new Map(entries.map((e) => [e.entry, e.nominal]))
  return Result.succeed(recordedIn(ledger).flatMap((e) => {
    const nominal = to.get(e.id)
    return nominal === undefined ? [] : settling(e, (s) => (s.item === item && s.nominal !== undefined ? { ...s, nominal } : s))
  }))
}

const decideFreeSettled = (ledger: Ledger, { items }: Extract<LedgerCommand, { kind: "freeSettled" }>): Decision => {
  const gone = new Set(items)
  return Result.succeed(recordedIn(ledger).flatMap((e) => settling(e, (s) => (gone.has(s.item) ? undefined : s))))
}

/** What a side of an entry stands for. */
export interface SettledRow { readonly row: RowId; readonly settles: Settles }
export const settledRows = (ledger: Ledger): ReadonlyArray<SettledRow> =>
  recordedIn(ledger).flatMap((e) => accountPostings(e).flatMap(({ row, settles }) => (settles ? [{ row, settles }] : [])))

const isSame = (a: Settles | undefined, b: Settles): boolean => a?.item === b.item && a.nominal === b.nominal

const decideSettleAgain = (ledger: Ledger, { settled }: Extract<LedgerCommand, { kind: "settleAgain" }>): Decision => {
  const was = new Map(settled.map((s) => [s.row, s.settles]))
  return Result.succeed(recordedIn(ledger).flatMap((entry): ReadonlyArray<LedgerEvent> => {
    const isOther = (p: Posting): p is AccountPosting => p.to === "account" && was.has(p.row) && !isSame(p.settles, was.get(p.row)!)
    return entry.postings.some(isOther) ? [{ kind: "entryRestated", entry: { ...entry, postings: entry.postings.map((p) => (isOther(p) ? { ...p, settles: was.get(p.row)! } : p)) } }] : []
  }))
}

const decideRemoveRow = (ledger: Ledger, { adjustments, row }: Extract<LedgerCommand, { kind: "removeRow" }>): Decision => {
  const found = findRow(ledger, row)
  if (!found) return notThere()
  const { entry } = found
  const kept = accountPostings(entry).find((p) => p.row !== row && isImported(p))
  const gone = accountPostings(entry).filter((p) => p !== kept)
  if (adjustments.length < gone.length) return refuse("missingId", "Each account in the entry needs an id for its adjustment.")
  if (repeated([...adjustments, ...ledger.entries.map((e) => e.id)])) return refuse("alreadyThere", "The id for an adjustment is taken.")
  return Result.succeed([
    kept ? { kind: "entryRestated", entry: withoutOtherSide(entry, kept) } : { kind: "entryRemoved", entry: entry.id },
    ...gone.flatMap((p, i) => release(ledger, entry, p, adjustments[i] as EntryId))
  ])
}

/** An entry's own words are its row's, unless it's in two accounts: then each side has its own where they differ. */
const worded = (entry: RecordedEntry, posting: AccountPosting, { memo, payee }: Pick<RecordedEntry, "memo" | "payee">): { readonly entry: RecordedEntry; readonly posting: AccountPosting } => {
  const { memo: _, payee: __, ...rest } = posting
  if (accountPostings(entry).length === 1) return { entry: { ...entry, payee, memo }, posting: rest }
  return { entry, posting: { ...rest, ...(payee === entry.payee ? {} : { payee }), ...(memo === entry.memo ? {} : { memo }) } }
}

const decideRenameRows = (ledger: Ledger, { rows }: Extract<LedgerCommand, { kind: "renameRows" }>): Decision => {
  const renamed = rows.reduce<ReadonlyMap<EntryId, RecordedEntry> | undefined>((so, { row, ...words }) => {
    const found = findRow(ledger, row)
    if (!so || !found) return undefined
    const before = so.get(found.entry.id) ?? found.entry, { entry, posting } = worded(before, accountPostings(before).find((p) => p.row === row)!, words)
    return new Map([...so, [entry.id, { ...entry, postings: entry.postings.map((p) => (p.to === "account" && p.row === row ? posting : p)) }]])
  }, new Map())
  return renamed ? Result.succeed([...renamed.values()].map((entry): LedgerEvent => ({ kind: "entryRestated", entry }))) : notThere()
}

const decideOrderDay = (ledger: Ledger, { account, day, rows }: Extract<LedgerCommand, { kind: "orderDay" }>): Decision => {
  const there = register(ledger).filter((r) => r.account === account && r.day === day), at = new Map(rows.map((r, i) => [r, i]))
  if (at.size !== rows.length || there.length !== rows.length || !there.every((r) => at.has(r.row))) {
    return refuse("unknownRow", "The transactions of that day changed in the meantime. Try again.")
  }
  const isElsewhere = (p: Posting): p is AccountPosting => p.to === "account" && at.has(p.row) && !(p.place?.day === day && p.place.at === at.get(p.row))
  return Result.succeed(recordedIn(ledger).flatMap((entry): ReadonlyArray<LedgerEvent> => (entry.postings.some(isElsewhere)
    ? [{ kind: "entryRestated", entry: { ...entry, postings: entry.postings.map((p) => (isElsewhere(p) ? { ...p, place: { day, at: at.get(p.row)! } } : p)) } }]
    : [])))
}

const decideFileRow = (ledger: Ledger, { filedUnder: under, memo, parts, payee, row }: Extract<LedgerCommand, { kind: "fileRow" }>): Decision => {
  const found = findRow(ledger, row)
  if (!found) return notThere()
  const { entry, posting } = found
  const own = accountPostings(entry)
  const categories = new Set(ledger.categories.map((c) => c.id))
  if (parts && (entry.isMove || own.length > 1)) return refuse("isMove", "Money between your own accounts isn't filed under a category.")
  if (parts && (parts.length === 0 || !partsAddUp({ amount: posting.amount, parts }))) {
    return refuse("unbalanced", "The parts of a payment don't add up to it.")
  }
  if (parts && [under, ...parts.map((p) => p.category)].some((c) => c !== undefined && !categories.has(c))) {
    return refuse("unknownCategory", "That category isn't there any more.")
  }
  const said = worded(entry, posting, { memo, payee }), { awaitingReview: _, filedUnder, isEstimated, needsReview, ...rest } = said.posting
  const whole = parts ? under : filedUnder
  const isEdited = parts !== undefined && areLinesChanged(registerRows(entry).find((r) => r.row === row)!.parts, parts)
  const mine: AccountPosting = { ...rest, ...(whole === undefined ? {} : { filedUnder: whole }), ...(isEdited ? { hasOwnLines: true } : isEstimated ? { isEstimated } : {}) }
  const filed = (one: AccountPosting): RecordedEntry =>
    ({ ...said.entry, postings: parts ? [one, ...parts.map(postingFor)] : entry.postings.map((p) => (p === posting ? one : p)) })
  // Looked at, but still without a category: it goes on waiting for one.
  const isFiled = entry.isMove || (registerRows(filed(mine)).find((r) => r.row === row)?.parts.every((p) => p.category !== undefined) ?? true)
  return Result.succeed([{ kind: "entryRestated", entry: filed(needsReview && !isFiled ? { ...mine, needsReview } : mine) }])
}

const decideSayMove = (ledger: Ledger, { isMove, row }: Extract<LedgerCommand, { kind: "sayMove" }>): Decision => {
  const found = findRow(ledger, row)
  if (!found) return notThere()
  const { entry } = found
  if (entry.isMove === isMove) return Result.succeed([])
  if (accountPostings(entry).length > 1) return refuse("isMove", "Its other side is in another of your accounts, so it's a move between them.")
  if (registerRows(entry)[0]!.parts.some((p) => p.line)) return refuse("isMove", "It's split into lines, each with its own category, so it can't be a transfer.")
  return Result.succeed([{ kind: "entryRestated", entry: saidToMove(entry, row, isMove) }])
}

const decideSplitRow = (ledger: Ledger, { kind: _, ...split }: Extract<LedgerCommand, { kind: "splitRow" }>): Decision => {
  const found = findRow(ledger, split.row)
  if (!found) return notThere()
  const { entry, posting } = found
  if (entry.isMove || accountPostings(entry).length > 1) return refuse("isMove", "Money between your own accounts has no receipt.")
  if (!Money.addUpTo(split.lines.map((l) => l.amount), Money.cents(Math.abs(posting.amount)))) return refuse("unbalanced", "The receipt's lines don't add up to the payment.")
  const now = splitBy(entry, posting, split), wrong = problemWithEntry(ledger, new Set(ledger.categories.map((c) => c.id)), now)
  return wrong ? refuse(...wrong) : Result.succeed([{ kind: "entryRestated", entry: now }])
}

const decideBillRow = (ledger: Ledger, { adjustments, kind: _, replaces, row, ...split }: Extract<LedgerCommand, { kind: "billRow" }>): Decision => {
  const found = findRow(ledger, row), estimate = replaces === undefined ? undefined : findRow(ledger, replaces)
  if (!found || (replaces !== undefined && !estimate)) return notThere()
  const { entry, posting } = found
  if (entry.isMove || accountPostings(entry).length > 1) return refuse("isMove", "Money between your own accounts isn't a bill's payment.")
  if (estimate && (isImported(estimate.posting) || estimate.entry.id === entry.id)) return refuse("isImported", "That payment is from a statement, so it stays.")
  if (estimate && !estimate.posting.isEstimated) return refuse("notEstimated", "That payment wasn't recorded from an estimate, so it stays.")
  if (split.lines && !Money.addUpTo(split.lines.map((l) => l.amount), split.amount ?? Money.negate(posting.amount))) return refuse("unbalanced", "The bill's lines don't add up to the payment.")
  return decideRecordStatement(ledger, { added: [], revised: [billedAs(entry, posting, split)], removed: estimate ? [estimate.entry.id] : [], adjustments })
}

const decideUnsplitRow = (ledger: Ledger, { keepsLines = false, note, row }: Extract<LedgerCommand, { kind: "unsplitRow" }>): Decision => {
  const found = findRow(ledger, row)
  if (!found) return notThere()
  if (accountPostings(found.entry).length > 1) return refuse("isMove", "Money between your own accounts has no receipt.")
  return Result.succeed([{ kind: "entryRestated", entry: keepsLines ? withoutReceipt(found.entry, note) : unsplit(found.entry, found.posting, note) }])
}

const decideLinkLines = (ledger: Ledger, { links }: Extract<LedgerCommand, { kind: "linkLines" }>): Decision => {
  const categories = new Set(ledger.categories.map((c) => c.id)), byLine = new Map(links.map((l) => [l.line, l]))
  if (links.some((l) => l.category !== undefined && !categories.has(l.category))) return refuse("unknownCategory", "That category isn't there any more.")
  return Result.succeed(recordedIn(ledger).flatMap((e): ReadonlyArray<LedgerEvent> => {
    const now = withLinks(e, byLine)
    return now === e ? [] : [{ kind: "entryRestated", entry: now }]
  }))
}

const decideRelinkLines = (ledger: Ledger, { from, to }: Extract<LedgerCommand, { kind: "relinkLines" }>): Decision =>
  Result.succeed(recordedIn(ledger).flatMap((e): ReadonlyArray<LedgerEvent> => {
    const now = relinked(e, from, to)
    return now === e ? [] : [{ kind: "entryRestated", entry: now }]
  }))

const decideRenameLines = (ledger: Ledger, { lines, name }: Extract<LedgerCommand, { kind: "renameLines" }>): Decision => {
  const wanted = new Set(lines), called = name.trim()
  return called === "" ? refuse("badName", "Give it a name.") : Result.succeed(recordedIn(ledger).flatMap((e): ReadonlyArray<LedgerEvent> => {
    const now = withLinesCalled(e, wanted, called)
    return now === e ? [] : [{ kind: "entryRestated", entry: now }]
  }))
}

const decideSetCardPayment = (ledger: Ledger, { card, from, habit }: Extract<LedgerCommand, { kind: "setCardPayment" }>): Decision => {
  const payer = from === undefined ? undefined : findAccount(ledger, from)
  if (findAccount(ledger, card)?.kind !== "creditCard" || (from !== undefined && !payer)) return refuse("unknownAccount", "That account isn't there any more.")
  if (payer && !isCash(payer)) return refuse("unknownAccount", "A card is paid from a bank account.")
  return Result.succeed([{ kind: "cardPaymentSet", card, pays: habit && payer ? { habit, from: payer.id } : undefined }])
}

const isFor = (move: CardPaymentMove, key: CardPaymentKey): boolean =>
  key.kind === "statement"
    ? move.kind === "statement" && move.closing === key.closing
    : move.kind === "charge" && move.item === key.item && move.nominal === key.nominal

/**
 * How long a move is kept after the day it's to, in days. Until the statement it was for is behind us, it still says that a
 * balance as of that day has the payment.
 */
const movesKept = 62

const decideMoveCardPayment = (
  ledger: Ledger,
  { card, payment, to, today }: Extract<LedgerCommand, { kind: "moveCardPayment" }>
): Decision => {
  const account = findAccount(ledger, card)
  if (!account) return refuse("unknownAccount", "That card isn't there any more.")
  const others = (account.movedPayments ?? []).filter((m) => m.to >= Days.addDays(today, -movesKept) && !isFor(m, payment))
  return Result.succeed([{ kind: "cardPaymentsMoved", card, moves: to === undefined ? others : [...others, { ...payment, to }] }])
}

/** Only the group's own places change hands, so every other account keeps its place. */
const decideMoveAccount = (ledger: Ledger, { account, onto }: Extract<LedgerCommand, { kind: "moveAccount" }>): Decision => {
  const it = findAccount(ledger, account), other = findAccount(ledger, onto)
  if (!it || !other) return refuse("unknownAccount", "That account isn't there any more.")
  if (groupOf(it).id !== groupOf(other).id) return refuse("otherGroup", "An account stays in the group its kind belongs to.")
  const isMate = (a: Account): boolean => groupOf(a).id === groupOf(it).id
  const mates = ledger.accounts.filter(isMate), rest = mates.filter((a) => a !== it).toSpliced(mates.indexOf(other), 0, it).values()
  return Result.succeed([{ kind: "accountsOrdered", accounts: ledger.accounts.map((a) => (isMate(a) ? rest.next().value! : a).id) }])
}

const decideAddCategory = (ledger: Ledger, { category }: Extract<LedgerCommand, { kind: "addCategory" }>): Decision => {
  if (ledger.categories.some((c) => c.id === category.id)) return refuse("alreadyThere", "That category is already there.")
  const problem = problemWithNewCategory(ledger.categories, category)
  return problem === undefined ? Result.succeed([{ kind: "categoryAdded", category }]) : refuse("badName", problem)
}

const decideRenameCategory = (ledger: Ledger, { category, name }: Extract<LedgerCommand, { kind: "renameCategory" }>): Decision => {
  const problem = problemWithRenaming(ledger.categories, category, name)
  return problem === undefined ? Result.succeed([{ kind: "categoryRenamed", category, name: name.trim() }]) : refuse("badName", problem)
}

const decideMoveCategory = (ledger: Ledger, { category, parent }: Extract<LedgerCommand, { kind: "moveCategory" }>): Decision => {
  const problem = problemWithMoving(ledger.categories, category, parent)
  return problem === undefined ? Result.succeed([{ kind: "categoryMoved", category, parent }]) : refuse("cannotMove", problem)
}

const decideDescribeGroup = (ledger: Ledger, { category, details }: Extract<LedgerCommand, { kind: "describeGroup" }>): Decision =>
  ledger.categories.some((c) => c.id === category && c.kind === "top") ? Result.succeed([{ kind: "groupDescribed", category, details }])
    : refuse("unknownCategory", "That group isn't there any more.")

const decideArchiveCategory = (ledger: Ledger, { category, isArchived }: Extract<LedgerCommand, { kind: "archiveCategory" }>): Decision =>
  ledger.categories.some((c) => c.id === category) ? Result.succeed([{ kind: "categoryArchived", category, isArchived }]) : refuse("unknownCategory", "That category isn't there any more.")

const decideNudgeCategory = (ledger: Ledger, { by, category }: Extract<LedgerCommand, { kind: "nudgeCategory" }>): Decision => {
  const other = neighbourOf(ledger.categories, category, by)
  return Result.succeed(other === undefined ? [] : [{ kind: "placesTraded", category, with: other }])
}

const decideMergeCategory = (ledger: Ledger, { category, into }: Extract<LedgerCommand, { kind: "mergeCategory" }>): Decision => {
  const problem = problemWithMerging(ledger.categories, category, into)
  return problem === undefined ? Result.succeed([{ kind: "categoryMerged", category, into }]) : refuse("cannotMove", problem)
}

/** How many transactions have something under a category. One counts once, whatever of it is there. */
export const filedUnder = (ledger: Ledger, category: CategoryId): number =>
  register(ledger).filter((r) => r.posting.filedUnder === category || r.parts.some((p) => p.category === category)).length

const decideRemoveCategory = (ledger: Ledger, { category }: Extract<LedgerCommand, { kind: "removeCategory" }>): Decision => {
  const problem = problemWithRemoving(ledger.categories, category)
  return problem !== undefined ? refuse("inUse", problem)
    : filedUnder(ledger, category) > 0 ? refuse("inUse", "Something is filed under it: merge or archive it instead.") : Result.succeed([{ kind: "categoryRemoved", category }])
}

const decideDescribeAccount = (ledger: Ledger, { account, details }: Extract<LedgerCommand, { kind: "describeAccount" }>): Decision => {
  if (!findAccount(ledger, account)) return refuse("unknownAccount", "That account isn't there any more.")
  const problem = problemWithDetails(ledger.accounts, account, details), { name } = details
  return problem === undefined ? Result.succeed([{ kind: "accountDescribed", account, details: name === undefined ? details : { ...details, name: name.trim() } }]) : refuse("badDetails", problem)
}

const decideRemoveAccount = (ledger: Ledger, { account }: Extract<LedgerCommand, { kind: "removeAccount" }>): Decision => {
  const pays = ledger.accounts.find((a) => a.paidFrom === account)
  return !findAccount(ledger, account) ? refuse("unknownAccount", "That account isn't there any more.")
    : register(ledger).some((r) => r.account === account) ? refuse("inUse", "This account has transactions.")
    : pays ? refuse("inUse", `${pays.name} is paid from this account.`) : Result.succeed([{ kind: "accountRemoved", account }])
}

const decideGiveRole = (ledger: Ledger, { category, role }: Extract<LedgerCommand, { kind: "giveRole" }>): Decision =>
  !ledger.categories.some((c) => c.id === category) ? refuse("unknownCategory", "That category isn't there any more.")
    : ledger.categories.some((c) => c.role === role) ? refuse("alreadyThere", "Another category does that already.")
    : Result.succeed([{ kind: "roleGiven", category, role }])

/** What a command comes to: the events that carry it out, or why it's refused. Changes nothing itself. */
export const decide = (ledger: Ledger, command: LedgerCommand): Decision =>
  Match.value(command).pipe(
    Match.discriminatorsExhaustive("kind")({
      openAccount: (c) => decideOpenAccount(ledger, c),
      addCategory: (c) => decideAddCategory(ledger, c),
      renameCategory: (c) => decideRenameCategory(ledger, c),
      moveCategory: (c) => decideMoveCategory(ledger, c),
      describeGroup: (c) => decideDescribeGroup(ledger, c),
      archiveCategory: (c) => decideArchiveCategory(ledger, c),
      nudgeCategory: (c) => decideNudgeCategory(ledger, c),
      mergeCategory: (c) => decideMergeCategory(ledger, c),
      removeCategory: (c) => decideRemoveCategory(ledger, c),
      giveRole: (c) => decideGiveRole(ledger, c),
      recordEntry: (c) => decideRecordEntry(ledger, c),
      recordStatement: (c) => decideRecordStatement(ledger, c),
      removeRow: (c) => decideRemoveRow(ledger, c),
      fileRow: (c) => decideFileRow(ledger, c),
      renameRows: (c) => decideRenameRows(ledger, c),
      sayMove: (c) => decideSayMove(ledger, c),
      splitRow: (c) => decideSplitRow(ledger, c),
      billRow: (c) => decideBillRow(ledger, c),
      unsplitRow: (c) => decideUnsplitRow(ledger, c),
      linkLines: (c) => decideLinkLines(ledger, c),
      relinkLines: (c) => decideRelinkLines(ledger, c),
      renameLines: (c) => decideRenameLines(ledger, c),
      reviewRows: ({ choice, rows }) => (choice.kind === "category" && !ledger.categories.some((c) => c.id === choice.category)
        ? refuse("unknownCategory", "That category isn't there any more.")
        : Result.succeed(reviewed(ledger, new Set(rows), choice).map((entry): LedgerEvent => ({ kind: "entryRestated", entry })))),
      restateSettled: (c) => decideRestateSettled(ledger, c),
      freeSettled: (c) => decideFreeSettled(ledger, c),
      settleAgain: (c) => decideSettleAgain(ledger, c),
      setKnownBalance: (c) => decideSetKnownBalance(ledger, c),
      orderDay: (c) => decideOrderDay(ledger, c),
      moveAccount: (c) => decideMoveAccount(ledger, c),
      describeAccount: (c) => decideDescribeAccount(ledger, c),
      removeAccount: (c) => decideRemoveAccount(ledger, c),
      setCardPayment: (c) => decideSetCardPayment(ledger, c),
      moveCardPayment: (c) => decideMoveCardPayment(ledger, c)
    })
  )

/** The ledger after one event. Only for events a command came to: it doesn't ask whether they're allowed. */
const evolve = (ledger: Ledger, event: LedgerEvent): Ledger =>
  Match.value(event).pipe(
    Match.discriminatorsExhaustive("kind")({
      accountOpened: (e): Ledger => ({
        ...ledger,
        accounts: [...ledger.accounts, e.account],
        entries: [...ledger.entries, e.opening]
      }),
      categoryAdded: (e) => ({ ...ledger, categories: withCategory(ledger.categories, e.category) }),
      categoryRenamed: ({ category, name }) => ({ ...ledger, categories: ledger.categories.map((c) => (c.id === category ? { ...c, name } : c)) }),
      categoryMoved: ({ category, parent }) => ({ ...ledger, categories: withCategoryMoved(ledger.categories, category, parent) }),
      groupDescribed: ({ category, details }) => ({ ...ledger, categories: withGroup(ledger.categories, category, details) }),
      categoryArchived: ({ category, isArchived }) => ({ ...ledger, categories: withArchived(ledger.categories, category, isArchived) }),
      placesTraded: (e) => ({ ...ledger, categories: withPlacesTraded(ledger.categories, e.category, e.with) }),
      categoryMerged: ({ category, into }) => ({
        ...ledger, categories: withCategoryMerged(ledger.categories, category, into), entries: ledger.entries.map((e) => (e.kind === "recorded" ? refiledEntry(e, category, into) : e))
      }),
      categoryRemoved: ({ category }) => ({ ...ledger, categories: ledger.categories.filter((c) => c.id !== category) }),
      roleGiven: ({ category, role }) => ({ ...ledger, categories: ledger.categories.map((c) => (c.id === category ? { ...c, role } : c)) }),
      entryRecorded: (e) => ({ ...ledger, entries: [...ledger.entries, e.entry] }),
      entryRemoved: (e) => ({ ...ledger, entries: ledger.entries.filter((x) => x.id !== e.entry) }),
      entryRestated: (e) => ({ ...ledger, entries: ledger.entries.map((x) => (x.id === e.entry.id ? e.entry : x)) }),
      balanceKnown: (e) => ({
        ...ledger,
        accounts: ledger.accounts.map((a) => {
          if (a.id !== e.account) return a
          const { waitingForBalance: _, ...account } = a
          return { ...account, known: e.known }
        })
      }),
      openingRestated: (e) => ({
        ...ledger,
        entries: ledger.entries.map((x) => (x.id === e.opening.id && x.kind === "opening" ? e.opening : x))
      }),
      balanceAdjusted: (e) => {
        const others = ledger.entries.filter((x) => !(x.kind === "adjustment" && x.id === e.adjustment.id))
        return { ...ledger, entries: [...others, e.adjustment] }
      },
      adjustmentsDropped: (e) => ({
        ...ledger,
        entries: ledger.entries.filter((x) => !(x.kind === "adjustment" && x.account === e.account && x.day > e.after))
      }),
      accountDescribed: ({ account, details }) => ({ ...ledger, accounts: ledger.accounts.map((a) => (a.id === account ? describedAs(a, details) : a)) }),
      accountRemoved: ({ account }) => ({
        ...ledger, accounts: ledger.accounts.filter((a) => a.id !== account),
        entries: ledger.entries.filter((e) => e.kind === "recorded" || e.account !== account)
      }),
      accountsOrdered: (e) => ({ ...ledger, accounts: ledger.accounts.toSorted((a, b) => e.accounts.indexOf(a.id) - e.accounts.indexOf(b.id)) }),
      cardPaymentSet: (e) => ({
        ...ledger,
        accounts: ledger.accounts.map((a) => {
          if (a.id !== e.card) return a
          const { cardHabit: _, paidFrom: __, ...account } = a
          return e.pays ? { ...account, cardHabit: e.pays.habit, paidFrom: e.pays.from } : account
        })
      }),
      cardPaymentsMoved: (e) => ({
        ...ledger,
        accounts: ledger.accounts.map((a) => {
          if (a.id !== e.card) return a
          const { movedPayments: _, ...account } = a
          return e.moves.length === 0 ? account : { ...account, movedPayments: e.moves }
        })
      })
    })
  )

/** Decides a command and carries it out. */
export const handle = (ledger: Ledger, command: LedgerCommand): Result.Result<Ledger, LedgerRefusal> =>
  Result.map(decide(ledger, command), (events) => events.reduce(evolve, ledger))
