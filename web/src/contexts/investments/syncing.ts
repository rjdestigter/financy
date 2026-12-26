import { type Cents, Days, type Day, type Moment, Money, nameKey } from "../../shared-kernel/index.ts"
import { heldRegistration, isCredit, isGroup, isTaxed } from "./accounts.ts"
import { type FeedItem, isBetweenOwn, useOf } from "./feed.ts"
import type { AccountHistory, HeldAccount, Holding, TaxFigures, WealthsimpleLink } from "./link.ts"

/* What a sync reads, and what's known of Wealthsimple after it. */

/** What was read at Wealthsimple. */
export interface SyncRead {
  /** Every one that's listed, also closed. */
  readonly accounts: ReadonlyArray<HeldAccount>
  readonly feed: ReadonlyArray<FeedItem>
  /** The feed has everything from this day on. */
  readonly from: Day
  /** Missing when it couldn't be read, and then what's known stays. */
  readonly history?: ReadonlyArray<AccountHistory>
  readonly holdings?: ReadonlyArray<Holding>
}

export const unknownType = "UNKNOWN"

const isOpen = ({ status }: HeldAccount): boolean => status.toLowerCase() === "open"
/** Open, or worth something. What an account is worth can be missing, and that isn't nothing. */
export const isShown = (a: HeldAccount): boolean => isOpen(a) || a.value !== 0
/** Its history and holdings are worth asking for. */
export const isFollowed = (a: HeldAccount): boolean => (a.value ?? 0) !== 0 && !isCredit(a) && a.currency === "CAD"

// ── What to read ────────────────────────────────────────────────────────────────────────────────────────────────────

/** Tax returns are due when April ends. Until then the last days of the year before can still come in. */
const lastMonthOfReturns = 4
/** The first of January that the year's figures need, or the day activity is brought in from when that's earlier. */
export const readFrom = (importFrom: Day | undefined, today: Day): Day => {
  const { month, year } = Days.civil(today), january = Days.day(month <= lastMonthOfReturns ? year - 1 : year, 1, 1)
  return Days.earliest(january, importFrom ?? january)
}

/** The last weeks are read again, as what an account was worth can still change. */
const readAgain = 21
/** The day to read an account's history from. Undefined for all of it. */
export const historyFrom = (link: WealthsimpleLink | undefined, account: string): Day | undefined => {
  const last = link?.history?.find((h) => h.accountID === account)?.points.map((p) => p.date).reduce<Day | undefined>((so, d) => (so === undefined ? d : Days.latest(so, d)), undefined)
  return last === undefined ? undefined : Days.addDays(last, -readAgain)
}

/** How long what was read stays fresh, in seconds. */
const freshFor = 4 * 60 * 60
export const isDue = (link: WealthsimpleLink | undefined, now: Moment): boolean => link?.lastSync === undefined || now - link.lastSync >= freshFor

// ── The year's figures ──────────────────────────────────────────────────────────────────────────────────────────────

type Seen = NonNullable<WealthsimpleLink["seen"]>
/** An account's type: as it's listed now, or as it once was when that doesn't name one. */
const typesOf = (accounts: ReadonlyArray<HeldAccount>, seen: Seen): ReadonlyMap<string, string> =>
  new Map([...seen, ...accounts.filter((a) => a.type !== unknownType)].map(({ id, type }) => [id, type]))

export interface PaidThroughWork {
  /** The accounts whose deposits come off pay. */
  readonly throughPayroll: ReadonlyArray<string>
  readonly employers: ReadonlyArray<string>
}
const names = (employers: ReadonlyArray<string>) => { const keys = employers.map(nameKey).filter((k) => k !== ""); return (text: string): boolean => keys.some((k) => nameKey(text).includes(k)) }

/** What each year that's read from its first day comes to for tax. */
export const yearsFigures = ({ accounts, feed, from }: Pick<SyncRead, "accounts" | "feed" | "from">, seen: Seen, { employers, throughPayroll }: PaidThroughWork, through: Day): ReadonlyArray<TaxFigures> => {
  const listed = new Set(accounts.map((a) => a.id)), types = typesOf(accounts, seen), isEmployer = names(employers)
  const registrationOf = (id: string | undefined) => heldRegistration({ type: types.get(id ?? "") ?? unknownType })
  const start = Days.civil(from), first = start.month === 1 && start.day === 1 ? start.year : start.year + 1
  const counted = feed.filter((f) => listed.has(f.accountID) && useOf(f) !== "leftOut").map((item) => (
    { item, account: { id: item.accountID, type: types.get(item.accountID) ?? unknownType }, kind: registrationOf(item.accountID), other: registrationOf(item.otherAccountID), year: Days.civil(item.day).year }))
  type Counted = (typeof counted)[number]
  const intoTfsa = ({ item, kind, other }: Counted): boolean => kind === "tfsa" && item.amount > 0 && (item.type === "DEPOSIT" || item.type === "P2P_PAYMENT" || (isBetweenOwn(item) && other !== "tfsa"))
  const outOfTfsa = ({ item, kind, other }: Counted): boolean => kind === "tfsa" && item.amount < 0 && (item.type === "WITHDRAWAL" || (isBetweenOwn(item) && other !== "tfsa"))
  /** From another RRSP or an FHSA it uses no room, and off pay it's in the pays. */
  const intoRrsp = ({ account, item, kind, other }: Counted): boolean => kind === "rrsp" && item.amount > 0 && !isGroup(account) && !throughPayroll.includes(account.id) &&
    ((item.type === "DEPOSIT" && !isEmployer(item.sender ?? "")) || (isBetweenOwn(item) && item.subType !== "SOURCE" && other !== "rrsp" && other !== "fhsa"))
  const paid = (type: "INTEREST" | "DIVIDEND") => ({ account, item }: Counted): boolean => item.type === type && item.amount > 0 && isTaxed(account)
  return Array.from({ length: Math.max(0, Days.civil(through).year - first + 1) }, (_, i): TaxFigures => {
    const its = counted.filter((c) => c.year === first + i), sum = (which: (c: Counted) => boolean): Cents => Money.sum(its.filter(which).map((c) => c.item.amount))
    return {
      year: first + i, rrspContributions: sum(intoRrsp), interest: sum(paid("INTEREST")), dividends: sum(paid("DIVIDEND")),
      ...(its.some(intoTfsa) ? { tfsaContributions: sum(intoTfsa) } : {}), ...(its.some(outOfTfsa) ? { tfsaWithdrawals: Money.negate(sum(outOfTfsa)) } : {})
    }
  })
}

// ── After it ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** Never shortened, and a type that's named isn't lost to a listing that doesn't name it. */
const everSeen = (seen: Seen, accounts: ReadonlyArray<HeldAccount>): Seen => {
  const all = new Map(seen.map((s) => [s.id, s.type]))
  for (const { id, type } of accounts) if (type !== unknownType || !all.has(id)) all.set(id, type)
  return [...all].map(([id, type]) => ({ id, type }))
}

const withNewer = (known: ReadonlyArray<AccountHistory>, read: ReadonlyArray<AccountHistory>): ReadonlyArray<AccountHistory> => {
  const ids = new Set([...known, ...read].map((h) => h.accountID)), pointsOf = (all: ReadonlyArray<AccountHistory>, id: string) => all.find((h) => h.accountID === id)?.points ?? []
  return [...ids].map((accountID) => ({ accountID, points: [...new Map([...pointsOf(known, accountID), ...pointsOf(read, accountID)].map((p) => [p.date, p])).values()].toSorted((a, b) => a.date - b.date) }))
}

export const newLink: WealthsimpleLink = { accounts: [], throughPayroll: [], tax: [] }

/** What's known once a sync has been read. */
export const afterSync = (link: WealthsimpleLink, read: SyncRead, { employers, now, today }: { readonly employers: ReadonlyArray<string>; readonly now: Moment; readonly today: Day }): WealthsimpleLink => {
  // One that isn't listed any more was kept while it was, and its deposits this year still count.
  const every = [...read.accounts, ...link.accounts.filter((a) => !read.accounts.some((r) => r.id === a.id))], seen = everSeen(link.seen ?? [], every)
  const isFirst = link.lastSync === undefined, isEmployer = names(employers)
  const throughPayroll = !isFirst ? link.throughPayroll
    : [...new Set([...link.throughPayroll, ...read.accounts.filter((a) => a.type.includes("RRSP") && (isGroup(a) || isEmployer(a.name))).map((a) => a.id)])]
  const years = yearsFigures({ ...read, accounts: every }, seen, { employers, throughPayroll }, today)
  const { month, year } = Days.civil(today)
  return {
    ...link, accounts: read.accounts.filter(isShown), seen, throughPayroll, lastSync: now, importFrom: link.importFrom ?? Days.day(year, month, 1),
    tax: [...link.tax.filter((t) => !years.some((y) => y.year === t.year)), ...years].toSorted((a, b) => a.year - b.year),
    ...(read.history ? { history: withNewer(link.history ?? [], read.history) } : {}), ...(read.holdings ? { holdings: read.holdings, holdingsAsOf: now } : {})
  }
}
