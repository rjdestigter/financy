import { lastDayOf, monthOf } from "../../contexts/budgeting/index.ts"
import type { ForecastItem } from "../../contexts/forecast/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import type { Account } from "../../contexts/ledger/index.ts"
import type { Day } from "../../shared-kernel/index.ts"
import { isUnused, statementsThrough } from "../freshness.ts"
import { outlook, paymentsNotInYet } from "../household-forecast.ts"

/*
 * A budget looks back as well as ahead, and only knows what the statements show. A payment after the last day they reach may well have been
 * made, so it still counts as expected, in the month it was due.
 */

const looked = new WeakMap<Household, { readonly today: Day; readonly items: ReadonlyArray<ForecastItem> }>()

/** What a budget still expects, by day: what the forecast does, and what was due since each account's statements stop. */
export const budgetItems = (h: Household, today: Day): ReadonlyArray<ForecastItem> => {
  const known = looked.get(h)
  if (known?.today === today) return known.items
  const through = statementsThrough(h, today), month = monthOf(today)
  // The forecast has a late one go through today. One that was due before this month counts in its own.
  const isEarlier = ({ account, lateSince }: ForecastItem): boolean => lateSince !== undefined && lateSince < month && lateSince > (through.get(account) ?? Infinity)
  const ahead = outlook(h, today).items.filter((i) => !isEarlier(i)), there = new Set(ahead.flatMap((i) => (i.hasLeft ? [] : [i.id])))
  const items = [...paymentsNotInYet(h, today, through).filter((i) => !there.has(i.id)), ...ahead].toSorted((a, b) => a.day - b.day)
  looked.set(h, { today, items })
  return items
}

/** An account whose statements stop before the end of what a month is made of, and where. */
export interface Behind {
  readonly account: Account
  readonly through: Day
}

/** Statements are always some days behind. More than this many in the month at hand is worth a word. */
const usuallyBehind = 7

/** The accounts whose statements don't have all of a month in them yet, of those that everyday money goes through. */
export const behindIn = (h: Household, month: Day, today: Day): ReadonlyArray<Behind> => {
  const last = lastDayOf(month), known = statementsThrough(h, today), isBehind = (through: Day): boolean => (today > last ? through < last : today >= month && today - through > usuallyBehind)
  return h.ledger.accounts.flatMap((account) => {
    const through = known.get(account.id)
    return through === undefined || (account.kind !== "chequing" && account.kind !== "creditCard") || !isBehind(through) || isUnused(h, account, today) ? [] : [{ account, through }]
  })
}
