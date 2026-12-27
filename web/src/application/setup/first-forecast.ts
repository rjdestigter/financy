import { itemsFor } from "../../contexts/forecast/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { type Account, balanceOn, countsSinceKnown, isCash, register } from "../../contexts/ledger/index.ts"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { householdForecast } from "../household-forecast.ts"

/* The first thing the forecast has to say: how the everyday account runs over the next six weeks. */

export interface FirstForecast {
  readonly account: Account
  readonly current: Cents
  /** Something came or went since its balance was known, so `current` is newer than that. */
  readonly hasMovedSince: boolean
  /** What's in it at the end of each day, today first. */
  readonly daily: ReadonlyArray<Cents>
  /** The lowest of them, the first when it's that low more than once. */
  readonly lowest: { readonly day: Day; readonly balance: Cents }
  /** The first day after it that there's more again. */
  readonly relief: Day | undefined
  readonly nextPay: { readonly name: string; readonly amount: Cents; readonly day: Day } | undefined
  /** What leaves it before then, and the names of the three biggest. */
  readonly goingOut: Cents
  readonly goingOutNames: ReadonlyArray<string>
  /** Nothing is scheduled on it. */
  readonly isFlat: boolean
  /** Cards that owe money, with no way of being paid in this. */
  readonly unpaidCards: ReadonlyArray<string>
}

/** The account money comes and goes through: the chequing account with the most transactions, else any bank account with the most. */
export const everydayAccount = (h: Household): Account | undefined => {
  const used = Map.groupBy(register(h.ledger), (r) => r.account), cash = h.ledger.accounts.filter(isCash), chequing = cash.filter((a) => a.kind === "chequing")
  const times = (a: Account): number => used.get(a.id)?.length ?? 0
  return (chequing.length > 0 ? chequing : cash).reduce<Account | undefined>((best, a) => (best === undefined || times(a) > times(best) ? a : best), undefined)
}

export const daysCovered = 42

/** Undefined when there's no bank account to forecast. */
export const firstForecast = (h: Household, today: Day): FirstForecast | undefined => {
  const account = everydayAccount(h)
  if (!account) return undefined
  const end = Days.addDays(today, daysCovered), f = householdForecast(h, today, { through: Days.addMonths(today, 2) }), daily = f.daily.get(account.id)!.slice(0, daysCovered + 1)
  const at = daily.reduce((low, b, i) => (b < daily[low]! ? i : low), 0), after = daily.findIndex((b, i) => i > at && b > daily[at]!)
  const mine = itemsFor(f, account.id).filter((i) => i.item.day >= today && i.item.day <= end).toSorted((a, b) => a.item.day - b.item.day)
  const incomes = new Set(h.scheduling.items.filter((i) => i.flow.kind === "income").map((i) => i.id))
  const pay = mine.find(({ amount, item: { source } }) => amount > 0 && source.kind === "scheduled" && incomes.has(source.item))
  const out = mine.filter((i) => i.amount < 0 && i.item.day < (pay?.item.day ?? Days.addDays(end, 1)))
  return {
    account, current: balanceOn(h.ledger, account.id, today),
    hasMovedSince: register(h.ledger).some((r) => r.account === account.id && r.day <= today && countsSinceKnown(account.known, { day: r.day, ...(r.posting.recordedAt === undefined ? {} : { recordedAt: r.posting.recordedAt }) })),
    daily, lowest: { day: Days.addDays(today, at), balance: daily[at]! }, relief: after < 0 ? undefined : Days.addDays(today, after),
    nextPay: pay && { name: pay.item.name, amount: pay.amount, day: pay.item.day },
    goingOut: Money.negate(Money.sum(out.map((i) => i.amount))), goingOutNames: [...new Set(out.toSorted((a, b) => a.amount - b.amount).map((i) => i.item.name))].slice(0, 3),
    isFlat: mine.length === 0, unpaidCards: h.ledger.accounts.filter((a) => a.kind === "creditCard" && (!a.cardHabit || !a.paidFrom) && balanceOn(h.ledger, a.id, today) < 0).map((a) => a.name)
  }
}
