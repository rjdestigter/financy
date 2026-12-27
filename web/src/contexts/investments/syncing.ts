import { type Cents, Days, type Day, type Moment, Money, nameKey } from "../../shared-kernel/index.ts"
import { heldRegistration, isCredit, isGroup, isTaxed } from "./accounts.ts"
import { type FeedItem, isBetweenOwn, useOf } from "./feed.ts"
import type { AccountHistory, HeldAccount, Holding, TaxFigures, WealthsimpleLink } from "./link.ts"

/* What a sync reads, and what's known of Wealthsimple after it. */

/** What was read at Wealthsimple. */
export interface SyncRead {
  /** Who it's of, by Wealthsimple's own id. */
  readonly whose: string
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
/** Its history and holdings are worth asking for: also when what it's worth didn't come along, as it can still hold something. */
export const isFollowed = (a: HeldAccount): boolean => a.value !== 0 && !isCredit(a) && a.currency === "CAD"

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

const hasAny = ({ year: _, ...figures }: TaxFigures): boolean => Object.values(figures).some((v) => v !== 0)
/** The years that are read from their first day. */
const yearsRead = (from: Day, through: Day): ReadonlyArray<number> => {
  const { day, month, year } = Days.civil(from), first = month === 1 && day === 1 ? year : year + 1
  return Array.from({ length: Math.max(0, Days.civil(through).year - first + 1) }, (_, i) => first + i)
}

/** What the activity in each listed account comes to for tax, in the years that have any. */
const figuresByAccount = ({ accounts, feed }: Pick<SyncRead, "accounts" | "feed">, seen: Seen, { employers, throughPayroll }: PaidThroughWork, years: ReadonlyArray<number>): ReadonlyMap<string, ReadonlyArray<TaxFigures>> => {
  const types = typesOf(accounts, seen), isEmployer = names(employers)
  const registrationOf = (id: string | undefined) => heldRegistration({ type: types.get(id ?? "") ?? unknownType })
  const counted = feed.filter((f) => useOf(f) !== "leftOut").map((item) => (
    { item, account: { id: item.accountID, type: types.get(item.accountID) ?? unknownType }, kind: registrationOf(item.accountID), other: registrationOf(item.otherAccountID), year: Days.civil(item.day).year }))
  type Counted = (typeof counted)[number]
  const intoTfsa = ({ item, kind, other }: Counted): boolean => kind === "tfsa" && item.amount > 0 && (item.type === "DEPOSIT" || item.type === "P2P_PAYMENT" || (isBetweenOwn(item) && other !== "tfsa"))
  const outOfTfsa = ({ item, kind, other }: Counted): boolean => kind === "tfsa" && item.amount < 0 && (item.type === "WITHDRAWAL" || (isBetweenOwn(item) && other !== "tfsa"))
  /** From another RRSP or an FHSA it uses no room, and off pay it's in the pays. */
  const intoRrsp = ({ account, item, kind, other }: Counted): boolean => kind === "rrsp" && item.amount > 0 && !isGroup(account) && !throughPayroll.includes(account.id) &&
    ((item.type === "DEPOSIT" && !isEmployer(item.sender ?? "")) || (isBetweenOwn(item) && item.subType !== "SOURCE" && other !== "rrsp" && other !== "fhsa"))
  const paid = (type: "INTEREST" | "DIVIDEND") => ({ account, item }: Counted): boolean => item.type === type && item.amount > 0 && isTaxed(account)
  const byAccount = Map.groupBy(counted, (c) => c.account.id)
  return new Map(accounts.map(({ id }) => [id, years.flatMap((year): ReadonlyArray<TaxFigures> => {
    const its = (byAccount.get(id) ?? []).filter((c) => c.year === year), sum = (which: (c: Counted) => boolean): Cents => Money.sum(its.filter(which).map((c) => c.item.amount))
    const figures: TaxFigures = {
      year, rrspContributions: sum(intoRrsp), interest: sum(paid("INTEREST")), dividends: sum(paid("DIVIDEND")),
      ...(its.some(intoTfsa) ? { tfsaContributions: sum(intoTfsa) } : {}), ...(its.some(outOfTfsa) ? { tfsaWithdrawals: Money.negate(sum(outOfTfsa)) } : {})
    }
    return hasAny(figures) ? [figures] : []
  })]))
}

/** A year's figures over all the accounts. */
const together = (year: number, each: ReadonlyArray<TaxFigures>): TaxFigures => {
  const its = each.filter((t) => t.year === year), sum = (of: (t: TaxFigures) => Cents | undefined): Cents | undefined => {
    const known = its.flatMap((t) => of(t) ?? [])
    return known.length === 0 ? undefined : Money.sum(known)
  }
  const tfsaContributions = sum((t) => t.tfsaContributions), tfsaWithdrawals = sum((t) => t.tfsaWithdrawals)
  return {
    year, rrspContributions: sum((t) => t.rrspContributions) ?? Money.zero, interest: sum((t) => t.interest) ?? Money.zero, dividends: sum((t) => t.dividends) ?? Money.zero,
    ...(tfsaContributions === undefined ? {} : { tfsaContributions }), ...(tfsaWithdrawals === undefined ? {} : { tfsaWithdrawals })
  }
}

// ── After it ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** Never shortened, and a type that's named isn't lost to a listing that doesn't name it. */
const everSeen = (seen: Seen, accounts: ReadonlyArray<HeldAccount>): Seen => {
  const all = new Map(seen.map((s) => [s.id, s]))
  for (const { id, type } of accounts) if (type !== unknownType || !all.has(id)) all.set(id, { ...all.get(id), id, type })
  return [...all.values()]
}

const withNewer = (known: ReadonlyArray<AccountHistory>, read: ReadonlyArray<AccountHistory>): ReadonlyArray<AccountHistory> => {
  const ids = new Set([...known, ...read].map((h) => h.accountID)), pointsOf = (all: ReadonlyArray<AccountHistory>, id: string) => all.find((h) => h.accountID === id)?.points ?? []
  return [...ids].map((accountID) => ({ accountID, points: [...new Map([...pointsOf(known, accountID), ...pointsOf(read, accountID)].map((p) => [p.date, p])).values()].toSorted((a, b) => a.date - b.date) }))
}

/** Whether it's of the same person as before. A file that doesn't say whose it was goes by whether any account from then is listed. */
const isSamePerson = ({ accounts, seen = [], whose }: WealthsimpleLink, read: SyncRead): boolean =>
  whose === undefined ? [...seen, ...accounts].some((a) => read.accounts.some((r) => r.id === a.id)) : whose === read.whose

/** What's left of older figures once these are taken off. */
const lessThese = (older: ReadonlyArray<TaxFigures>, these: ReadonlyArray<TaxFigures>): ReadonlyArray<TaxFigures> => {
  const more = (was: Cents | undefined, now: Cents | undefined): Cents => Money.cents(Math.max(0, (was ?? 0) - (now ?? 0)))
  return older.flatMap((was): ReadonlyArray<TaxFigures> => {
    const now = together(was.year, these), tfsaContributions = more(was.tfsaContributions, now.tfsaContributions), tfsaWithdrawals = more(was.tfsaWithdrawals, now.tfsaWithdrawals)
    const left: TaxFigures = {
      year: was.year, rrspContributions: more(was.rrspContributions, now.rrspContributions), interest: more(was.interest, now.interest), dividends: more(was.dividends, now.dividends),
      ...(tfsaContributions > 0 ? { tfsaContributions } : {}), ...(tfsaWithdrawals > 0 ? { tfsaWithdrawals } : {})
    }
    return hasAny(left) ? [left] : []
  })
}

/**
 * A file from before each account's figures were kept has only their total. What that has more than what's listed came to by
 * the last sync, in `figures`, was in accounts that are gone. One of those that's listed again takes its part along.
 */
const olderTotals = ({ olderTax, seen = [], tax }: WealthsimpleLink, known: Seen, figures: ReadonlyMap<string, ReadonlyArray<TaxFigures>>): ReadonlyArray<TaxFigures> => {
  if (!known.some((s) => s.tax === undefined && !figures.has(s.id))) return []
  if (olderTax === undefined) return seen.some((s) => s.tax) ? [] : lessThese(tax, [...figures.values()].flat())
  return lessThese(olderTax, seen.flatMap((s) => (s.tax ? [] : figures.get(s.id) ?? [])))
}

export const newLink: WealthsimpleLink = { accounts: [], throughPayroll: [], tax: [] }

export interface SyncedBy {
  readonly employers: ReadonlyArray<string>
  readonly now: Moment
  readonly today: Day
  /** The day here of the sync before this one. */
  readonly lastSyncedOn?: Day | undefined
}
/** What's known once a sync has been read. */
export const afterSync = (link: WealthsimpleLink, read: SyncRead, { employers, lastSyncedOn, now, today }: SyncedBy): WealthsimpleLink => {
  const known = everSeen(everSeen(link.seen ?? [], link.accounts), read.accounts)
  const isFirst = link.lastSync === undefined, isEmployer = names(employers)
  const throughPayroll = !isFirst ? link.throughPayroll
    : [...new Set([...link.throughPayroll, ...read.accounts.filter((a) => a.type.includes("RRSP") && (isGroup(a) || isEmployer(a.name))).map((a) => a.id)])]
  // Activity is only read in what's listed. What was in one that isn't any more was kept while it was, and still counts.
  const years = yearsRead(read.from, today), figures = figuresByAccount(read, known, { employers, throughPayroll }, years)
  // What somebody else paid in isn't added to this person's.
  const isSame = isSamePerson(link, read), isTheirs = (h: { readonly accountID: string }): boolean => isSame || read.accounts.some((a) => a.id === h.accountID)
  const byThen = () => figuresByAccount({ accounts: read.accounts, feed: read.feed.filter((f) => f.day <= (lastSyncedOn ?? today)) }, known, { employers, throughPayroll }, years)
  const kept: Seen = isSame ? known : known.map(({ id, type }) => ({ id, type })), olderTax = isSame ? olderTotals(link, known, byThen()) : []
  const seen = kept.map(({ tax: before = [], ...s }): Seen[number] => {
    const now = figures.get(s.id), tax = now ? [...before.filter((t) => !years.includes(t.year)), ...now] : before
    return tax.length === 0 ? s : { ...s, tax }
  })
  const { month, year } = Days.civil(today), { history: before = [], holdings: held, holdingsAsOf, olderTax: _, ...rest } = link
  const history = withNewer(before.filter(isTheirs), read.history ?? []), holdings = read.holdings ?? held?.filter(isTheirs), asOf = read.holdings ? now : holdingsAsOf
  return {
    ...rest, whose: read.whose, accounts: read.accounts.filter(isShown), seen, throughPayroll, lastSync: now, importFrom: link.importFrom ?? Days.day(year, month, 1),
    tax: [...link.tax.filter((t) => isSame && !years.includes(t.year)), ...years.map((y) => together(y, [...seen.flatMap((s) => s.tax ?? []), ...olderTax]))].toSorted((a, b) => a.year - b.year),
    ...(olderTax.length > 0 ? { olderTax } : {}),
    ...(read.history || history.length > 0 ? { history } : {}),
    ...(holdings && (read.holdings || holdings.length > 0) ? { holdings, ...(asOf === undefined ? {} : { holdingsAsOf: asOf }) } : {})
  }
}
