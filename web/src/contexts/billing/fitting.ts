import { type Day, Days, Money, type PartId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import type { Schedule } from "../scheduling/index.ts"
import { type Bill, type Biller, type BillTemplate, type BillTemplateLine, chargedFor, daysCovered, type Meter, readingOf, toDecimals } from "./bill.ts"
import { isTaxOn } from "./estimate.ts"
import { byDate, forAWholeTerm, isForAWholeTerm, isPaidForATerm, paymentDays } from "./terms.ts"

/* The prices and the use on a template, worked out from the bills that came. */

const average = (all: ReadonlyArray<number>): number => all.reduce((a, b) => a + b, 0) / all.length

// ── What's used ─────────────────────────────────────────────────────────────────────────────────────────────────────

const inYear = (month: number): number => ((month % 12) + 12) % 12

/** Each month's average, January first. A month with none is between the nearest ones either side, round the year, more like the nearer. */
const eachMonth = (known: ReadonlyArray<number | undefined>): ReadonlyArray<number> => {
  const nearest = (from: number, step: 1 | -1) => {
    const away = Array.from({ length: 12 }, (_, i) => i + 1).find((n) => known[inYear(from + step * n)] !== undefined)!
    return { away, value: known[inYear(from + step * away)]! }
  }
  return known.map((k, month) => {
    if (k !== undefined) return k
    const before = nearest(month, -1), after = nearest(month, 1)
    return (before.value * after.away + after.value * before.away) / (before.away + after.away)
  })
}

const usedBy = (m: Meter, received: ReadonlyArray<Bill>, monthOf: (b: Bill) => number): Meter => {
  const read = received.flatMap((b) => {
    const amount = readingOf(b, m.id)
    return amount === undefined ? [] : [{ amount, month: monthOf(b) }]
  })
  if (read.length === 0) return m
  const inMonth = Map.groupBy(read, (r) => r.month)
  const known = Array.from({ length: 12 }, (_, i) => inMonth.get(i + 1)?.map((r) => r.amount)).map((all) => all && average(all))
  return { ...m, usage: eachMonth(known).map((u) => toDecimals(u, 2)) }
}

// ── What it costs ───────────────────────────────────────────────────────────────────────────────────────────────────

/** Prices per day and per unit that come nearest to what the bills charged, by least squares. Undefined when they don't say. */
const perDayAndUnit = (bills: ReadonlyArray<{ readonly days: number; readonly used: number; readonly charged: number }>): { readonly perDay: number; readonly perUnit: number } | undefined => {
  if (bills.length < 3) return undefined
  const sum = (of: (b: (typeof bills)[number]) => number) => bills.reduce((so, b) => so + of(b), 0)
  const dd = sum((b) => b.days * b.days), uu = sum((b) => b.used * b.used), du = sum((b) => b.days * b.used)
  const dy = sum((b) => b.days * b.charged), uy = sum((b) => b.used * b.charged), det = dd * uu - du * du
  if (Math.abs(det) <= 1e-9) return undefined
  const perDay = (dy * uu - uy * du) / det, perUnit = (uy * dd - dy * du) / det
  return perDay < 0 || perUnit < 0 ? undefined : { perDay, perUnit }
}

/**
 * A tax's rate from a bill: over the template's lines `alone`, or `withOneOff` ones too, whichever is nearer what it was. A bill doesn't say
 * whether a one-off fee was taxed. With no rate yet it's taken to be, as most are.
 */
export const taxRate = (was: number, alone: number | undefined, withOneOff: number | undefined): number | undefined =>
  was <= 0 ? withOneOff ?? alone
    : alone === undefined || withOneOff === undefined ? alone ?? withOneOff
    : Math.abs(withOneOff - was) < Math.abs(alone - was) ? withOneOff : alone

const taxFrom = (tax: BillTemplateLine, charged: number, bill: Bill, { lines, meters }: BillTemplate): number | undefined => {
  const on = (is: (line: PartId | undefined) => boolean) => bill.lines.filter((l) => is(l.billLineID)).reduce((sum, l) => sum + l.amount, 0)
  const base = on((id) => lines.some((l) => l.id === id && isTaxOn(tax, l)))
  const oneOff = tax.meterID !== undefined && meters.length > 1 ? 0 : on((id) => id === undefined)
  const rate = (of: number) => (of > 0 ? toDecimals(charged / of, 3) : undefined)
  return taxRate(tax.rate, rate(base), oneOff === 0 ? undefined : rate(base + oneOff))
}

/** The day of the latest bill that a price on the template is from. One with nothing but fees of its own, or a tax, says no price. */
export const pricedOn = ({ received = [], template }: Biller): Day | undefined => !template?.followsBills ? undefined
  : received.toSorted(byDate).findLast((b) => template.lines.some(({ basis, id, meterID }) =>
    basis !== "tax" && chargedFor(b, id) !== undefined && (basis !== "usage" || (meterID !== undefined && (readingOf(b, meterID) ?? 0) > 0))))?.date

const recentBills = 12

/** A biller's template as its bills have it. The same one with no bills, or when it doesn't follow them. */
export const fitted = ({ received = [], template }: Biller, s: Schedule, calendar: BusinessCalendar): BillTemplate | undefined => {
  if (!template?.followsBills || received.length === 0) return template
  // Every bill counts for the month it's paid in, also one that a later one took the payment from.
  const bills = received.toSorted(byDate), recent = bills.slice(-recentBills), paid = paymentDays(bills, s, calendar)
  const lengths = recent.filter((b) => isForAWholeTerm(s, b)).flatMap((b) => daysCovered(b) ?? [])
  const days = lengths.length > 0 ? average(lengths) : template.days, isTerm = isPaidForATerm(s)

  const usedOn = (b: Bill, { meterID }: BillTemplateLine): number | undefined => (meterID === undefined ? undefined : readingOf(b, meterID))
  const fit = (l: BillTemplateLine): BillTemplateLine => {
    const having = bills.filter((b) => chargedFor(b, l.id) !== undefined), latest = having.at(-1)
    if (!latest) return l
    const charged = chargedFor(latest, l.id)!, length = daysCovered(latest) ?? Math.round(days), used = usedOn(latest, l)
    const perDay = length > 0 ? toDecimals(charged / length, 4) : l.perDay
    if (l.basis === "usage") return used !== undefined && used > 0 ? { ...l, perUnit: toDecimals(charged / used, 4) } : l
    if (l.basis === "daily") return { ...l, perDay }
    if (l.basis === "dailyAndUsage") {
      const both = perDayAndUnit(recent.flatMap((b) => {
        const charged = chargedFor(b, l.id), used = usedOn(b, l), days = daysCovered(b)
        return charged === undefined || used === undefined || days === undefined ? [] : [{ charged, used, days }]
      }))
      return both ? { ...l, perDay: toDecimals(both.perDay, 4), perUnit: toDecimals(both.perUnit, 4) } : { ...l, perDay, perUnit: 0 }
    }
    // A renewal is a new price for the whole term, so it isn't averaged with the last one.
    if (l.basis === "fixed") return { ...l, fixed: isTerm ? forAWholeTerm(s, latest, charged) : Money.cents(Math.trunc(average(having.slice(-3).map((b) => chargedFor(b, l.id)!)))) }
    return { ...l, rate: taxFrom(l, charged, latest, template) ?? l.rate }
  }
  return { ...template, days, meters: template.meters.map((m) => usedBy(m, bills, (b) => Days.civil(paid.get(b.id) ?? b.date).month)), lines: template.lines.map(fit) }
}
