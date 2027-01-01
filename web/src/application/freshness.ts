import { Result } from "effect"
import { type Household, schedulingFacts } from "../contexts/household/index.ts"
import { downloadPage, type Freshness, freshnessOf, type ImportRecord, readDownloadPage } from "../contexts/importing/index.ts"
import { type Account, balanceOn, findAccount, isImported, register, settledCount } from "../contexts/ledger/index.ts"
import { itemOccurrences, periodDays, recognisedThrough, type ScheduledItem, settlements } from "../contexts/scheduling/index.ts"
import { type AccountId, type Day, Days, type Moment } from "../shared-kernel/index.ts"
import type { Dealt } from "./dealing.ts"

/* How far each account's statements go, and which of those the forecast rests on. */

export interface AccountFreshness extends Freshness {
  readonly account: AccountId
  readonly name: string
  /** Where its next one is downloaded. */
  readonly page: ReturnType<typeof downloadPage>
  /** "through Dec 4", "updated Dec 7", "no statements yet" */
  readonly says: string
  /** The same for a tooltip, with whether that's old. */
  readonly explains: string
}

/** A week past the next one, which reaches a payment that a weekend moved. */
const nextWithin = (item: ScheduledItem): number => Math.max(periodDays(item.schedule), 366) + 7

/** Whether the forecast still shows a payment of it: one to come, or one that's late and not dealt with. */
const hasPaymentToCome = (h: Household, item: ScheduledItem, today: Day): boolean => {
  const { recurrence: r, start } = item.schedule, set = [today, start, ...(item.moved ?? []).map((m) => m.to), ...(item.skipped ?? []), ...(r.kind === "once" ? [r.on] : r.kind === "dates" ? r.on : [])]
  const { isMatched, isSkipped } = settlements(settledCount(h.ledger), [item])
  return itemOccurrences(item, Days.addDays(today, -recognisedThrough), Days.addDays(set.reduce(Days.latest), nextWithin(item)), schedulingFacts(h).calendar)
    .some((o) => !isMatched(item.id, o) && !isSkipped(item.id, o) && !(item.isEstimate && o.actual < today))
}

/** A card with nothing owing and nothing to come on it, that day-to-day spending doesn't go on. No money moves through it, so an older statement can't change the forecast. */
export const isUnused = (h: Household, { id, kind, waitingForBalance }: Account, today: Day): boolean =>
  kind === "creditCard" && waitingForBalance !== true && h.preferences.budgetAccount !== id && balanceOn(h.ledger, id, today) === 0
  && !h.scheduling.items.some((i) => i.isActive && (i.flow.kind === "transfer" ? [i.flow.from, i.flow.to] : [i.flow.account]).includes(id) && hasPaymentToCome(h, i, today))

const getsStatements = ({ kind }: Account): boolean => kind === "chequing" || kind === "savings" || kind === "creditCard" || kind === "loan"
const isSynced = (h: Household, { id }: Account): boolean => h.investments.links.some((l) => l.account === id)
/** Its files come from a bank, by hand. */
export const downloadsStatements = (h: Household, a: Account): boolean => getsStatements(a) && !isSynced(h, a)

const wasIn = ({ accountIDs, accountNames, problem }: ImportRecord, { id, name }: Account): boolean => problem === undefined && (accountIDs?.includes(id) ?? accountNames.includes(name))

export const quietReason = "Nothing is owing on this card and nothing is scheduled on it, so an older statement doesn't change your forecast."

/** "Dec 4", with the year when it isn't this one. */
export const dayIn = (day: Day, today: Day): string => (Days.civil(day).year === Days.civil(today).year ? Days.monthDay(day) : Days.mediumDate(day))

/** The newest row that came from a file, of each account that has one. */
const newestImported = (h: Household, today: Day): ReadonlyMap<AccountId, Day> => {
  const newest = new Map<AccountId, Day>()
  for (const r of register(h.ledger)) if (isImported(r.posting) && r.day <= today) newest.set(r.account, Days.latest(newest.get(r.account) ?? r.day, r.day))
  return newest
}

/** Rows typed in for this long after the last file say the account is kept by hand now. */
const keptByHandAfter = 38

/**
 * The last day the files of each account reach, for those whose files come from a bank by hand. A balance counts when a file brought it: one
 * that was typed in says nothing of what happened before it. An account that's kept by hand isn't here: what isn't in it wasn't made.
 */
export const statementsThrough = (h: Household, today: Day): ReadonlyMap<AccountId, Day> => {
  const newest = newestImported(h, today), typed = new Map<AccountId, Day>(), rows = register(h.ledger)
  // The other side of a move that a file brought, such as a card's payment, wasn't typed in.
  const brought = new Set(rows.filter((r) => isImported(r.posting)).map((r) => r.entry))
  for (const r of rows) if (!brought.has(r.entry) && r.posting.settles === undefined && r.day <= today) typed.set(r.account, Days.latest(typed.get(r.account) ?? r.day, r.day))
  return new Map(h.ledger.accounts.filter((a) => downloadsStatements(h, a)).flatMap((a) => {
    const { known: { day, setAt } } = a, filed = setAt !== undefined && day <= today && h.importing.history.some((r) => r.date === setAt && wasIn(r, a)) ? day : undefined
    const last = newest.get(a.id), through = last === undefined ? filed : Days.latest(last, filed ?? last)
    return through === undefined || (typed.get(a.id) ?? through) - through > keptByHandAfter ? [] : [[a.id, through] as const]
  }))
}

/** Every account that gets statements: the one whose go the least far first, and those without any last. */
export const freshness = (h: Household, today: Day, dayOf: (at: Moment) => Day): ReadonlyArray<AccountFreshness> => {
  const newest = newestImported(h, today)
  return h.ledger.accounts.filter(getsStatements).map((a): AccountFreshness => {
    const of = freshnessOf({
      isSynced: isSynced(h, a), newest: newest.get(a.id), balanceDay: a.waitingForBalance ? undefined : a.known.day,
      importedOn: h.importing.history.filter((r) => wasIn(r, a)).map((r) => dayOf(r.date)), isUnused: isUnused(h, a, today)
    }, today)
    const on = of.through === undefined ? undefined : dayIn(of.through, today), page = downloadPage(h.importing.links.find((l) => l.account === a.id)?.downloadPage)
    return {
      ...of, account: a.id, name: a.name, page,
      says: on === undefined ? "no statements yet" : of.kind === "synced" ? `updated ${on}` : `through ${on}`,
      explains: on === undefined ? "No statements yet" : of.kind === "synced" ? `Updated ${on}` : `Statements through ${on}${of.isLate ? ", out of date" : of.isQuiet ? `. ${quietReason}` : ""}`
    }
  }).toSorted((a, b) => (a.through ?? Infinity) - (b.through ?? Infinity) || 0)
}

/** What an account's forecast rests on: itself and the cards it pays. */
const behind = (h: Household, account: AccountId, all: ReadonlyArray<AccountFreshness>): ReadonlyArray<AccountFreshness> => all.filter((f) => {
  const a = findAccount(h.ledger, f.account)
  return a !== undefined && (a.id === account || (a.kind === "creditCard" && a.paidFrom === account && a.cardHabit !== undefined))
})
/** The ones of those that are out of date. */
export const lateBehind = (h: Household, account: AccountId, all: ReadonlyArray<AccountFreshness>): ReadonlyArray<AccountFreshness> => behind(h, account, all).filter((f) => f.isLate)

/** How far what comes from the bank goes for those: of the one that goes the least far, and whose it is unless it's all of them. */
export const oldestBehind = (h: Household, account: AccountId, all: ReadonlyArray<AccountFreshness>, today: Day): { readonly says: string; readonly name: string | undefined } | undefined => {
  // A balance that was typed in says nothing of what happened before it.
  const counted = behind(h, account, all).filter((f) => !f.isQuiet), files = statementsThrough(h, today)
  const known = counted.flatMap((f) => { const through = f.kind === "synced" ? f.through : files.get(f.account); return through === undefined ? [] : [{ f, through }] }).toSorted((a, b) => a.through - b.through)
  const [oldest] = known
  return oldest && { says: `${oldest.f.kind === "synced" ? "updated" : "through"} ${dayIn(oldest.through, today)}`, name: oldest.f.account === account && known.length === counted.length ? undefined : oldest.f.name }
}

/** "This may be off: Rewards Visa only has statements up to Oct 28." */
export const mayBeOff = (late: ReadonlyArray<AccountFreshness>, today: Day): string | undefined => {
  const [one] = late
  if (!one) return undefined
  return late.length === 1 && one.through !== undefined ? `This may be off: ${one.name} only has statements up to ${dayIn(one.through, today)}.`
    : `This may be off: ${new Intl.ListFormat("en").format(late.map((f) => f.name))} are missing recent statements.`
}

/** Keeps the page an account's statements are downloaded from, or with nothing typed forgets it. */
export const setDownloadPage = (h: Household, id: AccountId, typed: string): Result.Result<Dealt | undefined, string> => {
  const name = findAccount(h.ledger, id)?.name ?? "the account", was = h.importing.links.find((l) => l.account === id)?.downloadPage
  const page = typed.trim() === "" ? Result.succeed(undefined) : readDownloadPage(typed)
  return Result.map(page, (page) => (page === was ? undefined : {
    command: { domain: "importing", command: { kind: "setDownloadPage", account: id, page } }, says: page === undefined ? `Removed ${name}'s download page.` : `Kept the page ${name}'s statements are on.`
  }))
}
