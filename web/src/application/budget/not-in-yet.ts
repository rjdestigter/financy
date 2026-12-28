import { lastDayOf, monthOf } from "../../contexts/budgeting/index.ts"
import type { ForecastItem } from "../../contexts/forecast/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { type Day, Days } from "../../shared-kernel/index.ts"
import { type AccountFreshness, dayIn, statementsThrough } from "../freshness.ts"
import { outlook, paymentsNotInYet } from "../household-forecast.ts"
import type { Said } from "./words.ts"

/*
 * A budget looks back as well as ahead, and only knows what the statements show. A payment after the last day they reach may well have been
 * made, so it still counts as expected, in the month it was due.
 */

const looked = new WeakMap<Household, { readonly today: Day; readonly items: ReadonlyArray<ForecastItem> }>()

/** What a budget still expects: what the forecast does, and what was due since each account's statements stop. */
export const budgetItems = (h: Household, today: Day): ReadonlyArray<ForecastItem> => {
  const known = looked.get(h)
  if (known?.today === today) return known.items
  const through = statementsThrough(h, today), month = monthOf(today)
  // The forecast has a late one go through today. One that was due before this month is that month's.
  const isEarlier = ({ account, lateSince }: ForecastItem): boolean => lateSince !== undefined && lateSince < month && lateSince > (through.get(account) ?? Infinity)
  const items = [...paymentsNotInYet(h, today, through), ...outlook(h, today).items.map((i) => (i.lateSince !== undefined && isEarlier(i) ? { ...i, day: i.lateSince } : i))]
  looked.set(h, { today, items })
  return items
}

// ── What a month is still without ───────────────────────────────────────────────────────────────────────────────────

/** A file from after a month has all of it when it goes to within so many days of its end: nothing need happen on the last ones. */
const quietDays = 7
/** Statements are always some days behind. More than this many in the month at hand is worth a word. */
const usuallyBehind = 7

/** The accounts whose statements don't have all of a month in them yet, of those that everyday money goes through. */
export const behindIn = (month: Day, all: ReadonlyArray<AccountFreshness>, today: Day): ReadonlyArray<AccountFreshness> => {
  const last = lastDayOf(month), isDone = today > last
  return all.filter(({ importedOn, isUnused, kind, kindOfAccount, through }) => {
    if (kind !== "statements" || through === undefined || isUnused || (kindOfAccount !== "chequing" && kindOfAccount !== "creditCard") || today < month) return false
    if (!isDone) return today - through > usuallyBehind
    return through < last && !(importedOn !== undefined && importedOn > last && last - through <= quietDays)
  })
}

const listed = new Intl.ListFormat("en")
/** "Chequing's statements stop at Dec 7 and Visa's at Dec 5" */
const stopAt = (behind: ReadonlyArray<AccountFreshness>, today: Day): string => {
  const days = [...Map.groupBy(behind, (f) => f.through!)]
  return listed.format(days.map(([day, of], i) => `${listed.format(of.map((f) => `${f.name}'s`))}${i === 0 ? " statements stop" : ""} at ${dayIn(day, today)}`))
}

/** What a month that isn't all in says in place of how it went. Undefined when everything is. */
export const notInWords = (month: Day, behind: ReadonlyArray<AccountFreshness>, today: Day): Said | undefined => {
  if (behind.length === 0) return undefined
  const name = Days.monthName(month), stops = stopAt(behind, today)
  return { isWarning: false, text: today > lastDayOf(month) ? `${name} isn't all in yet: ${stops}. Import the rest before you close it.` : `${stops}, so what you spent since isn't counted.` }
}
