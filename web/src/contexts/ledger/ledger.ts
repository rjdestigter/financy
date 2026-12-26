import { Match, Result, Schema } from "effect"
import {
  type AccountId, type Cents, Day, Days, type EntryId, type Moment, Money
} from "../../shared-kernel/index.ts"
import { Account, type KnownBalance } from "./account.ts"
import { Category } from "./category.ts"
import {
  accountPostings, type AccountPosting, type AdjustmentEntry, Entry, isBalanced, movements, type OpeningEntry,
  type RecordedEntry
} from "./entry.ts"

/** The ledger: the household's accounts, the categories money comes from and goes to, and every entry between them. */
export const Ledger = Schema.Struct({
  /** In the order shown. */
  accounts: Schema.Array(Account),
  /** In the order shown, among siblings. */
  categories: Schema.Array(Category),
  entries: Schema.Array(Entry)
})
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

/** How long before a known balance something typed in later can still count: a statement can lag a few days. */
export const typedInWindow = 7

/**
 * Whether a row moves the balance beyond what the account is known to have had. It does when it's dated after that day,
 * or was typed in since the balance was set and is dated within a week before it. Anything else was in it already.
 */
export const countsSinceKnown = (
  known: KnownBalance,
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
  | { readonly kind: "recordEntry"; readonly entry: RecordedEntry; readonly adjustments: ReadonlyArray<EntryId> }
  | { readonly kind: "setKnownBalance"; readonly account: AccountId; readonly known: KnownBalance; readonly adjustment: EntryId }

/** What happened, in the ledger's words. */
export type LedgerEvent =
  | { readonly kind: "accountOpened"; readonly account: Account; readonly opening: OpeningEntry }
  | { readonly kind: "entryRecorded"; readonly entry: RecordedEntry }
  | { readonly kind: "balanceKnown"; readonly account: AccountId; readonly known: KnownBalance }
  /** The account's opening is this now. */
  | { readonly kind: "openingRestated"; readonly opening: OpeningEntry }
  /** The account's adjustment for that day is this now; an adjustment of nothing goes away. */
  | { readonly kind: "balanceAdjusted"; readonly adjustment: AdjustmentEntry }
  | { readonly kind: "adjustmentsDropped"; readonly account: AccountId; readonly after: Day }

export class LedgerRefusal extends Schema.TaggedError<LedgerRefusal>()("LedgerRefusal", {
  reason: Schema.Literals([
    "unbalanced", "noAccount", "unknownAccount", "unknownCategory", "alreadyThere", "missingId", "sameAccount"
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

/** Adds `amount` to what the account's adjustment for a day makes up. */
const adjust = (ledger: Ledger, account: AccountId, day: Day, amount: Cents, id: EntryId): ReadonlyArray<LedgerEvent> => {
  if (amount === 0) return []
  const now = adjustmentOn(ledger, account, day)
  return [{
    kind: "balanceAdjusted",
    adjustment: {
      kind: "adjustment", id: now?.id ?? id, day, account, amount: Money.add(now?.amount ?? Money.zero, amount)
    }
  }]
}

const decideOpenAccount = (
  ledger: Ledger,
  { account, entry }: Extract<LedgerCommand, { kind: "openAccount" }>
): Decision =>
  findAccount(ledger, account.id)
    ? refuse("alreadyThere", "That account is already there.")
    : Result.succeed([{
      kind: "accountOpened",
      account,
      opening: { kind: "opening", id: entry, day: account.known.day, account: account.id, amount: account.known.amount }
    }])

/**
 * What a row in an account asks for besides itself. A row the known balance already had in it mustn't move that balance:
 * something before the account's opening comes out of the opening, anything later out of the adjustment for that day.
 */
const absorb = (ledger: Ledger, entry: RecordedEntry, posting: AccountPosting, id: EntryId): ReadonlyArray<LedgerEvent> => {
  const account = findAccount(ledger, posting.account)
  if (!account) return []
  const day = posting.day ?? entry.day
  const row = posting.recordedAt === undefined ? { day } : { day, recordedAt: posting.recordedAt }
  const counts = countsSinceKnown(account.known, row)
  const opening = openingOf(ledger, posting.account)
  if (opening && day <= opening.day) {
    const amount = counts ? opening.amount : Money.subtract(opening.amount, posting.amount)
    return [{ kind: "openingRestated", opening: { ...opening, day: Days.addDays(day, -1), amount } }]
  }
  return counts ? [] : adjust(ledger, posting.account, account.known.day, Money.negate(posting.amount), id)
}

const decideRecordEntry = (
  ledger: Ledger,
  { adjustments, entry }: Extract<LedgerCommand, { kind: "recordEntry" }>
): Decision => {
  const rows = accountPostings(entry)
  const categories = new Set(ledger.categories.map((c) => c.id))
  if (ledger.entries.some((e) => e.id === entry.id)) return refuse("alreadyThere", "That's already recorded.")
  if (rows.length === 0) return refuse("noAccount", "Pick the account it's in.")
  if (new Set(rows.map((r) => r.account)).size < rows.length) {
    return refuse("sameAccount", "A move needs two different accounts.")
  }
  if (!isBalanced(entry.postings)) return refuse("unbalanced", "The two sides don't add up to the same amount.")
  if (rows.some((r) => !findAccount(ledger, r.account))) return refuse("unknownAccount", "That account isn't there any more.")
  if (entry.postings.some((p) => p.to === "category" && !categories.has(p.category))) {
    return refuse("unknownCategory", "That category isn't there any more.")
  }
  if (adjustments.length < rows.length) return refuse("missingId", "Each account in the entry needs an id for its adjustment.")
  return Result.succeed([
    { kind: "entryRecorded", entry },
    ...rows.flatMap((row, i) => absorb(ledger, entry, row, adjustments[i] as EntryId))
  ])
}

const decideSetKnownBalance = (
  ledger: Ledger,
  { account, adjustment, known }: Extract<LedgerCommand, { kind: "setKnownBalance" }>
): Decision => {
  if (!findAccount(ledger, account)) return refuse("unknownAccount", "That account isn't there any more.")
  const opening = openingOf(ledger, account)
  const settled: ReadonlyArray<LedgerEvent> = [
    { kind: "balanceKnown", account, known },
    // What made up a later difference was measured from the balance this one replaces.
    { kind: "adjustmentsDropped", account, after: known.day },
    ...(opening && opening.day > known.day
      ? [{ kind: "openingRestated", opening: { ...opening, day: known.day } } as const]
      : [])
  ]
  const after = settled.reduce(evolve, ledger)
  const difference = Money.subtract(known.amount, balanceOn(after, account, known.day))
  return Result.succeed([...settled, ...adjust(after, account, known.day, difference, adjustment)])
}

/** What a command comes to: the events that carry it out, or why it's refused. Changes nothing itself. */
export const decide = (ledger: Ledger, command: LedgerCommand): Decision =>
  Match.value(command).pipe(
    Match.discriminatorsExhaustive("kind")({
      openAccount: (c) => decideOpenAccount(ledger, c),
      recordEntry: (c) => decideRecordEntry(ledger, c),
      setKnownBalance: (c) => decideSetKnownBalance(ledger, c)
    })
  )

/** The ledger after one event. */
export const evolve = (ledger: Ledger, event: LedgerEvent): Ledger =>
  Match.value(event).pipe(
    Match.discriminatorsExhaustive("kind")({
      accountOpened: (e): Ledger => ({
        ...ledger,
        accounts: [...ledger.accounts, e.account],
        entries: [...ledger.entries, e.opening]
      }),
      entryRecorded: (e) => ({ ...ledger, entries: [...ledger.entries, e.entry] }),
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
        return { ...ledger, entries: e.adjustment.amount === 0 ? others : [...others, e.adjustment] }
      },
      adjustmentsDropped: (e) => ({
        ...ledger,
        entries: ledger.entries.filter((x) => !(x.kind === "adjustment" && x.account === e.account && x.day > e.after))
      })
    })
  )

/** Decides a command and carries it out. */
export const handle = (ledger: Ledger, command: LedgerCommand): Result.Result<Ledger, LedgerRefusal> =>
  Result.map(decide(ledger, command), (events) => events.reduce(evolve, ledger))
