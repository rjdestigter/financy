import { createHash } from "node:crypto"
import type { Forecast, ForecastItem } from "../../src/contexts/forecast/index.ts"
import type { Household } from "../../src/contexts/household/index.ts"
import { Days } from "../../src/shared-kernel/index.ts"

/* A forecast said the way the Mac app's engine was asked to say its own, so the two can be compared whole. */

const iso = Days.toIso

const floors = { charge: "charge", close: "close", previousPayment: "previous" }

const item = (i: ForecastItem) => JSON.parse(JSON.stringify({
  id: i.source.kind === "taxHeldBack" ? `retire|${i.id}` : i.id,
  date: iso(i.day), nominal: iso(i.nominal), name: i.name, detail: i.detail, account: i.account, amount: i.amount,
  to: i.to, category: i.category, estimate: i.isEstimate, transfer: i.isTransfer, late: i.isLate, reason: i.movedReason,
  // The Mac app doesn't split an extra payment.
  lines: i.source.kind === "mortgageExtra" || !i.split ? undefined : [i.split.interest, i.split.principal, i.split.tax].filter((n) => n !== 0),
  slot: i.slot && [iso(i.slot.planned), iso(i.slot.earliest), iso(i.slot.latest), floors[i.slot.earliestIs], i.slot.latestIs]
}))

export const asMacForecast = (f: Forecast) => ({
  items: f.items.map(item),
  skipped: f.skipped.map(item),
  inBalance: f.inBalance.map(item),
  daily: Object.fromEntries(f.daily),
  short: f.shortDays.map(iso),
  ...(f.payoff?.payoffDay === undefined ? {} : { payoff: iso(f.payoff.payoffDay) }),
  ...(f.payoff === undefined ? {} : { totalInterest: f.payoff.totalInterest })
})
export type MacForecast = ReturnType<typeof asMacForecast>

/** Without what later phases bring: pay from a job, the retirement plan, a budget and bills that came. */
export const withoutLaterPhases = (h: Household): Household => {
  const { retirement: _, ...rest } = h
  return { ...rest, payroll: {}, billing: [], budget: { plans: [] } }
}

/**
 * What the two have to agree on. Two things are the same by meaning, not by the letter: which of two items on one day
 * with one name is listed first, and what a transfer of a whole balance into a loan says when the loan needs less.
 */
export const canonical = (f: MacForecast) => {
  const sorted = (items: MacForecast["items"], order: (i: MacForecast["items"][number]) => string) =>
    items
      .map((i) => ({ ...i, detail: String(i.detail).replace(/^What's left (on |of .*'s yearly maximum).*/, "What's left on the loan") }))
      .map((i) => [`${order(i)}\0${i.id}`, Object.fromEntries(Object.entries(i).toSorted(([a], [b]) => (a < b ? -1 : 1)))] as const)
      .toSorted(([a], [b]) => (a < b ? -1 : 1))
      .map(([, i]) => i)
  return {
    items: sorted(f.items, (i) => `${i.date}${i.amount > 0 ? 0 : 1}${i.name}`),
    skipped: sorted(f.skipped, (i) => `${i.date}${i.name}`),
    // The Mac app doesn't split a mortgage payment the balance already has.
    inBalance: sorted(f.inBalance.map(({ lines: _, ...i }) => i), (i) => i.date),
    daily: Object.fromEntries(Object.entries(f.daily).toSorted(([a], [b]) => (a < b ? -1 : 1))),
    short: f.short, payoff: f.payoff, totalInterest: f.totalInterest
  }
}

export const fingerprint = (f: MacForecast): string =>
  createHash("sha256").update(JSON.stringify(canonical(f))).digest("base64url").slice(0, 22)
