import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { isInvested } from "./accounts.ts"
import type { AccountHistory, HeldAccount, HistoryPoint, WealthsimpleLink } from "./link.ts"
import { addedUp, inOrder, type PeriodReturn, reportYear, returnOver } from "./returns.ts"

/* How each account has done, and all of them together. */

export interface Performance {
  readonly value: Cents
  /** Missing where Wealthsimple hasn't said what was put in, and so is the growth. */
  readonly netDeposits: Cents | undefined
  readonly growth: Cents | undefined
  /** Against what's been put in. Missing once as much was taken out. */
  readonly growthRate: number | undefined
  readonly thisYear: PeriodReturn | undefined
  readonly lastYear: PeriodReturn | undefined
}
export interface AccountPerformance extends Performance { readonly account: HeldAccount }

export interface Performances {
  /** Missing with one account, which is all there is. */
  readonly together: Performance | undefined
  /** Each account worth something, the largest first. */
  readonly each: ReadonlyArray<AccountPerformance>
  /** Those whose value isn't known, which nothing here counts. */
  readonly untold: ReadonlyArray<HeldAccount>
  /** Those in the whole that have no weeks yet. The whole has no returns until they do, and its history is without them. */
  readonly withoutHistory: ReadonlyArray<HeldAccount>
}

/** What an account emptied since its last point must have had put in: as if everything that was in it then was taken out. */
const netDepositsOnceEmpty = (last: HistoryPoint): Cents => Money.subtract(last.netDeposits, last.value)

/**
 * Every account's weeks. Wealthsimple sends none once an account is empty or gone, so its own end at nothing: on the
 * latest day any account has, or else on the day of the sync. One whose value isn't known isn't empty.
 */
export const histories = ({ accounts, history = [] }: WealthsimpleLink, syncedOn: Day | undefined): ReadonlyArray<AccountHistory> => {
  const latest = history.flatMap((h) => h.points.map((p) => p.date)).reduce<Day | undefined>((so, d) => (so === undefined ? d : Days.latest(so, d)), undefined)
  return history.map(({ accountID, points: unordered }) => {
    const account = accounts.find((a) => a.id === accountID), points = inOrder(unordered), last = points.at(-1)
    if (latest === undefined || !last || last.value === 0 || (account !== undefined && account.value !== 0)) return { accountID, points }
    const date = last.date < latest ? latest : Days.latest(syncedOn ?? last.date, Days.addDays(last.date, 1))
    return { accountID, points: [...points, { date, value: Money.zero, netDeposits: account?.netDeposits ?? netDepositsOnceEmpty(last) }] }
  })
}

/** The link with accounts that Wealthsimple gave no value for this time at what they were last worth, and the days that was. */
export const withLastWorth = (link: WealthsimpleLink): { readonly link: WealthsimpleLink; readonly asOf: ReadonlyMap<string, Day> } => {
  const last = new Map((link.history ?? []).flatMap(({ accountID, points }) => { const p = inOrder(points).at(-1); return p ? [[accountID, p] as const] : [] }))
  const old = link.accounts.filter((a) => a.value === undefined && last.has(a.id))
  return {
    link: { ...link, accounts: link.accounts.map((a) => (old.includes(a) ? { ...a, value: last.get(a.id)!.value } : a)) },
    asOf: new Map(old.map((a) => [a.id, last.get(a.id)!.date]))
  }
}

/** Everything's worth and what was put in, over time. */
export const wholeHistory = (link: WealthsimpleLink, syncedOn: Day | undefined): ReadonlyArray<HistoryPoint> => addedUp(histories(link, syncedOn).map((h) => h.points))

/** What all of them come to. One that isn't known leaves the whole unknown. */
const allKnown = (amounts: ReadonlyArray<Cents | undefined>): Cents | undefined => {
  const known = amounts.filter((c) => c !== undefined)
  return known.length === amounts.length ? Money.sum(known) : undefined
}

const performance = (value: Cents, netDeposits: Cents | undefined, points: ReadonlyArray<HistoryPoint>, today: Day): Performance => {
  const growth = netDeposits === undefined ? undefined : Money.subtract(value, netDeposits)
  return {
    value, netDeposits, growth, growthRate: growth !== undefined && netDeposits !== undefined && netDeposits > 0 ? growth / netDeposits : undefined,
    thisYear: returnOver(points, Days.day(Days.civil(today).year, 1, 1), today), lastYear: returnOver(points, Days.addDays(today, -reportYear), today)
  }
}

/** An account that's empty now, or gone, still counts in the whole: what it made or lost is the household's. */
export const performances = (link: WealthsimpleLink, today: Day, syncedOn: Day | undefined): Performances => {
  const weeks = new Map(histories(link, syncedOn).map((h) => [h.accountID, h.points])), pointsOf = (a: HeldAccount) => weeks.get(a.id) ?? []
  const putIn = (a: HeldAccount): Cents | undefined => a.netDeposits ?? pointsOf(a).at(-1)?.netDeposits
  const counted = link.accounts.filter(isInvested), open = counted.filter((a) => (a.value ?? 0) !== 0), emptied = counted.filter((a) => a.value === 0 && (weeks.has(a.id) || (a.netDeposits ?? 0) !== 0))
  const gone = [...weeks].filter(([id]) => !link.accounts.some((a) => a.id === id)).map(([, points]) => points)
  const each = open.map((account) => ({ account, ...performance(account.value ?? Money.zero, putIn(account), pointsOf(account), today) })).toSorted((a, b) => b.value - a.value)
  const withoutHistory = open.filter((a) => pointsOf(a).length === 0)
  const isOne = open.length < 2 && emptied.length === 0 && gone.length === 0
  return {
    each, untold: counted.filter((a) => a.value === undefined), withoutHistory: isOne ? [] : withoutHistory,
    together: isOne ? undefined : performance(
      Money.sum(each.map((p) => p.value)), allKnown([...[...open, ...emptied].map(putIn), ...gone.map((points) => points.at(-1)?.netDeposits ?? Money.zero)]),
      withoutHistory.length > 0 ? [] : addedUp([...[...open, ...emptied].map(pointsOf), ...gone]), today
    )
  }
}

/** One worth less isn't shown on its own, where its percentages would say nothing. */
const leastListed = Money.cents(100_00)
export const isListed = ({ value }: Pick<Performance, "value">): boolean => value >= leastListed

/** The weeks of so many years back, or all of them. */
export const weeksOf = (history: ReadonlyArray<HistoryPoint>, years: number | undefined, today: Day): ReadonlyArray<HistoryPoint> =>
  years === undefined ? history : history.filter((p) => p.date >= Days.addDays(today, -reportYear * years))
