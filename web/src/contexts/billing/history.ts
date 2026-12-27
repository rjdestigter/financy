import { type Cents, type Day, Money, type PartId, remembered } from "../../shared-kernel/index.ts"
import { type Bill, type Biller, type BillTemplate, type Meter, readingOf, toDecimals, totalOfBill } from "./bill.ts"
import { isMetered } from "./estimate.ts"
import { byDate } from "./terms.ts"

/* What the bills that came were made of, and how use and prices moved from one to the next. */

export interface MeterUse {
  readonly meter: PartId
  readonly used: number
  /** Cents for one unit, by the lines for what's used. Undefined when they charged nothing for it. */
  readonly price: number | undefined
}

/** What one bill paid for. A line the template doesn't have is with the fees. */
export interface BillParts {
  readonly bill: Bill
  readonly use: Cents
  readonly fees: Cents
  readonly tax: Cents
  readonly total: Cents
  readonly meters: ReadonlyArray<MeterUse>
}

const partsOf = ({ lines, meters }: BillTemplate) => {
  const known = new Map(lines.map((l) => [l.id, l]))
  return (bill: Bill): BillParts => {
    const all = bill.lines.map((l) => ({ amount: l.amount, line: l.billLineID === undefined ? undefined : known.get(l.billLineID) }))
    const sumOf = (is: (l: (typeof all)[number]) => boolean) => Money.sum(all.filter(is).map((l) => l.amount))
    const tax = sumOf(({ line }) => line?.basis === "tax"), use = sumOf(({ line }) => line !== undefined && line.basis !== "tax" && line.isUsage), total = totalOfBill(bill)
    return {
      bill, use, tax, total, fees: Money.subtract(total, Money.add(use, tax)),
      meters: meters.flatMap(({ id }): ReadonlyArray<MeterUse> => {
        const used = readingOf(bill, id), cost = sumOf(({ line }) => line !== undefined && line.basis !== "tax" && line.isUsage && line.meterID === id)
        return used === undefined ? [] : [{ meter: id, used, price: used > 0 && cost > 0 ? cost / used : undefined }]
      })
    }
  }
}

export interface PriceChange {
  readonly line: string
  /** On the bill it first showed on. */
  readonly day: Day
  /** Cents, with decimals. */
  readonly from: number
  readonly to: number
  /** What it's the price of, such as "kWh" or "day". */
  readonly per: string
}
/** How much it went up, 0.05 for 5%. Below zero when it went down. */
export const changeOf = ({ from, to }: PriceChange): number => (from === 0 ? 0 : (to - from) / Math.abs(from))

/** Under this a line is too small for its price: it's rounded to the cent. */
const leastCompared = 500, leastChange = 0.01

/** Prices that moved between one bill and the next that has that line, the newest first. Two lines of one name, as for two meters, are told apart by the template's. */
const priceChanges = (bills: ReadonlyArray<Bill>): ReadonlyArray<PriceChange> => {
  const priced = bills.flatMap((b) => b.lines.flatMap(({ amount, billLineID, name, quantity, unit }) =>
    (quantity === undefined || quantity <= 0 || !unit || Math.abs(amount) < leastCompared ? [] : [{ of: billLineID, line: name, day: b.date, per: unit, price: toDecimals(amount / quantity, 4) }])))
  return [...Map.groupBy(priced, (p) => `${p.of ?? ""}|${p.line}|${p.per}`).values()].flatMap((all) => all.slice(1).flatMap((now, i): ReadonlyArray<PriceChange> => {
    const before = all[i]!
    return Math.abs(now.price - before.price) / Math.max(Math.abs(before.price), 0.0001) > leastChange ? [{ line: now.line, day: now.day, per: now.per, from: before.price, to: now.price }] : []
  })).toSorted((a, b) => b.day - a.day)
}

/** One meter over the recent bills, the oldest first. */
export interface MeterHistory {
  readonly meter: Meter
  readonly points: ReadonlyArray<MeterUse & { readonly bill: Bill }>
  readonly total: number
  /** The first and the last price known. */
  readonly prices: { readonly first: number; readonly last: number } | undefined
}

export interface BillHistory {
  /** All of them, the oldest first. */
  readonly bills: ReadonlyArray<BillParts>
  /** The latest ones, which the averages and the charts are of. */
  readonly recent: ReadonlyArray<BillParts>
  readonly average: Cents | undefined
  /** The part of the recent ones that paid for what was used. Undefined when nothing is metered. */
  readonly useShare: number | undefined
  readonly changes: ReadonlyArray<PriceChange>
  readonly meters: ReadonlyArray<MeterHistory>
}

const recentBills = 12

const historyOf = ({ received = [], template }: Biller): BillHistory => {
  const none: BillTemplate = { meters: [], lines: [], days: 0, followsBills: false }, { lines, meters } = template ?? none
  const sorted = received.toSorted(byDate), bills = sorted.map(partsOf(template ?? none)), recent = bills.slice(-recentBills), all = Money.sum(recent.map((b) => b.total))
  return {
    bills, recent, changes: priceChanges(sorted),
    average: recent.length === 0 ? undefined : Money.cents(Math.trunc(all / recent.length)),
    useShare: all > 0 && lines.some((l) => l.isUsage && l.meterID !== undefined && isMetered(l)) ? Money.sum(recent.map((b) => b.use)) / all : undefined,
    meters: meters.map((meter): MeterHistory => {
      const points = recent.flatMap(({ bill, meters }) => meters.filter((m) => m.meter === meter.id).map((m) => ({ ...m, bill }))), prices = points.flatMap((p) => p.price ?? [])
      return { meter, points, total: points.reduce((sum, p) => sum + p.used, 0), prices: prices.length === 0 ? undefined : { first: prices[0]!, last: prices.at(-1)! } }
    })
  }
}
export const billHistory = remembered(historyOf)
