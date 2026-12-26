import { type AccountId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { Forecast } from "./forecast.ts"
import type { ForecastItem } from "./item.ts"

/* Reading a forecast. Every screen, and an assistant, asks here, so they all say the same. */

/** A movement as one account sees it. */
export interface AccountItem {
  readonly item: ForecastItem
  /** Signed for this account. */
  readonly amount: Cents
  /** The other account, when it's a move between two. */
  readonly other: AccountId | undefined
}

/** Everything that moves an account's balance, with transfers coming in from other accounts. */
export const itemsFor = (f: Forecast, account: AccountId): ReadonlyArray<AccountItem> =>
  f.items.flatMap((item): ReadonlyArray<AccountItem> =>
    item.account === account
      ? (item.hasLeft ? [] : [{ item, amount: item.amount, other: item.to }])
      : item.to === account
      // Only the principal in a mortgage payment lowers what's owed.
      ? [{ item, amount: item.split?.principal ?? Money.negate(item.amount), other: item.account }]
      : [])

/** An account's balance at the end of a day. A day outside the forecast gives its nearest one. */
export const balanceAt = (f: Forecast, account: AccountId, day: Day): Cents | undefined => {
  const daily = f.daily.get(account)
  return daily?.[Math.max(0, Math.min(day - f.today, daily.length - 1))]
}

export interface LowPoint {
  readonly day: Day
  readonly balance: Cents
  readonly isBelowAlert: boolean
  /** When the tight stretch around it starts. */
  readonly tightFrom: Day
}

/** Without an alert, a stretch is tight within this much of its lowest: $1,000. */
const tightWithin = 100_000

/** The lowest an account gets in the days ahead, and how long it's been tight by then: under twice its alert. */
export const lowPoint = (f: Forecast, account: AccountId, days: number, alert?: Cents): LowPoint | undefined => {
  const ahead = f.daily.get(account)?.slice(0, days + 1) ?? []
  if (ahead.length === 0) return undefined
  const at = ahead.reduce((low, b, i) => (b < (ahead[low] ?? Infinity) ? i : low), 0)
  const balance = ahead[at] as Cents
  const roomy = alert === undefined ? balance + tightWithin : Math.max(alert * 2, balance + 1)
  const from = ahead.slice(0, at).findLastIndex((b) => b >= roomy) + 1
  return {
    day: Days.addDays(f.today, at),
    balance,
    isBelowAlert: alert !== undefined && balance < alert,
    tightFrom: Days.addDays(f.today, from)
  }
}

/** The first day an account ends below an amount. */
export const firstDayBelow = (f: Forecast, account: AccountId, amount: Cents): Day | undefined => {
  const i = f.daily.get(account)?.findIndex((b) => b < amount) ?? -1
  return i < 0 ? undefined : Days.addDays(f.today, i)
}
