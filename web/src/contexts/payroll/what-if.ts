import { incomeTax, inDollars } from "./income-tax.ts"
import { employerRRSPOf, grossOf, totalOf } from "./pay.ts"
import type { PayTables } from "./tables/index.ts"
import type { PayAhead } from "./years-pays.ts"

/*
 * What more RRSP or a raise would do to a year of pays like this one, the way payroll sees the year. All of it is in dollars a
 * year, not rounded.
 */

/** Federal and provincial tax on a year with this much taxable income, and the contributions that earn a credit. */
const taxOn = (t: PayTables, taxable: number, credits: { readonly base: number; readonly ei: number }): number => {
  const { federal, provincial } = incomeTax(t, { taxable, baseContributions: credits.base, ei: credits.ei, employment: taxable })
  return federal + provincial
}

/** The tax on another taxable income with the same credits. */
export const yearsTaxAt = ({ working: { tables, withholding } }: PayAhead, taxable: number): number => taxOn(tables, taxable, withholding.credits)

const yearsContributions = ({ ceiling, contributions: c, exemption, secondCeiling }: PayTables, pensionable: number, insurable: number) => ({
  cpp: Math.min(Math.max(0, c.rate * (pensionable - exemption)), c.most),
  cpp2: Math.min(Math.max(0, (Math.min(pensionable, secondCeiling) - ceiling) * c.secondRate), c.secondMost),
  ei: Math.min(Math.max(0, c.eiRate * insurable), c.eiMost)
})

export interface Effect {
  /** What the year's income changes by: a raise, or less than nothing for more RRSP. */
  readonly change: number
  readonly tax: number
  readonly contributions: number
  /** What more is deposited with a raise. With more RRSP, what less is. */
  readonly net: number
  /** What more of a raise goes into the RRSP, and what the employer adds. */
  readonly rrsp: number
  readonly matched: number
}
export const noEffect: Effect = { change: 0, tax: 0, contributions: 0, net: 0, rrsp: 0, matched: 0 }

/** A raise brings CPP and EI, with their credits, and RRSP at this pay's rates. The employer's part is pay that goes straight off again. */
const withRaise = ({ pay, working: { tables: t, withholding: w } }: PayAhead, change: number): Effect => {
  const gross = grossOf(pay), c = t.contributions, share = (of: number): number => (gross > 0 ? change * of / gross : 0)
  const rrsp = share(totalOf(pay, "rrsp")), matched = share(employerRRSPOf(pay)), more = change + matched
  const now = yearsContributions(t, w.pensionable * w.periods, w.insurable * w.periods)
  const then = yearsContributions(t, w.pensionable * w.periods + more, w.insurable * w.periods + more)
  const cpp = then.cpp - now.cpp, cpp2 = then.cpp2 - now.cpp2, ei = then.ei - now.ei
  const enhanced = cpp * (c.rate - c.baseRate) / c.rate + cpp2
  const tax = taxOn(t, w.taxable + change - rrsp - enhanced, {
    base: Math.min(w.credits.base + cpp * c.baseRate / c.rate, c.baseMost), ei: Math.min(w.credits.ei + ei, c.eiMost)
  }) - taxOn(t, w.taxable, w.credits)
  const contributions = cpp + cpp2 + ei
  return { change, tax, contributions, net: change - tax - contributions - rrsp, rrsp, matched }
}

export const whatIf = (it: PayAhead, change: number): Effect => {
  const { taxable } = it.working.withholding
  if (change === 0 || taxable <= 0) return noEffect
  if (change > 0) return withRaise(it, change)
  const more = Math.min(-change, taxable), saved = yearsTaxAt(it, taxable) - yearsTaxAt(it, taxable - more)
  return { ...noEffect, change: -more, tax: -saved, net: more - saved }
}

// ── How far it goes ─────────────────────────────────────────────────────────────────────────────────────────────────

export interface Reach {
  readonly raise: number
  readonly rrsp: number
}

/** A raise up to a round amount within a quarter of the year's income, and as much RRSP as there's room for. `room` is undefined when it isn't known. */
export const reachOf = ({ working: { withholding: { taxable } } }: PayAhead, room: number | undefined): Reach => {
  const raise = [50_000, 25_000, 20_000, 10_000, 5_000].find((r) => r <= taxable / 4) ?? 2_000
  return { raise, rrsp: room === undefined ? raise : Math.min(Math.max(0, Math.floor(room)), Math.max(0, Math.floor(taxable))) }
}

/** Where a slider stops: at round amounts, and at each end exactly. */
export const settledAt = ({ raise, rrsp }: Reach, at: number): number => {
  if (at <= -rrsp) return rrsp === 0 ? 0 : -rrsp
  if (at >= raise) return raise
  const step = (at < 0 ? rrsp : raise) >= 10_000 ? 500 : 100, near = Math.sign(at) * Math.round(Math.abs(at) / step) * step
  return Math.min(Math.max(near, -rrsp), raise) || 0
}

/** The year's pay that isn't taxed, mostly RRSP. Below zero when taxed benefits come to more. */
export const untaxed = ({ pay, working: { withholding: w } }: PayAhead): number => inDollars(grossOf(pay)) * w.periods - w.taxable
