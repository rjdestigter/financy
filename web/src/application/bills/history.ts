import { type Bill, type Biller, billHistory, type BillLine, type BillTemplate, type BillTemplateLine, changeOf, chargesOn, hasTemplate, type MeterHistory, type PriceChange, totalOfCharges } from "../../contexts/billing/index.ts"
import type { ForecastItem } from "../../contexts/forecast/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import type { ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type CategoryId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { colourKey } from "../colour.ts"
import { outlook } from "../household-forecast.ts"
import { inflationOf } from "../looking-ahead.ts"
import { isOfMortgage, itemOf } from "../scheduled.ts"
import { chargedOn, likelyCharges } from "./expected-bills.ts"

/* What the Bills screen says of each utility: what its bills were made of, how prices moved, and how the next one is worked out. */

/** Something scheduled whose bills are broken down. */
export interface BillerHere {
  readonly item: ScheduledItem
  readonly biller: Biller & { readonly template: BillTemplate }
}
export const billersHere = (h: Household): ReadonlyArray<BillerHere> => {
  const billers = new Map(h.billing.map((b) => [b.item, b]))
  return h.scheduling.items.flatMap((item) => {
    const biller = billers.get(item.id)
    return item.flow.kind === "expense" && biller && hasTemplate(biller) ? [{ item, biller }] : []
  })
}
/** What could have a breakdown and hasn't. What stands for a mortgage's payment is worked out from the mortgage. */
export const withoutBreakdown = (h: Household): ReadonlyArray<ScheduledItem> => {
  const have = new Set(billersHere(h).map((b) => b.item.id))
  return h.scheduling.items.filter((i) => i.isActive && i.flow.kind === "expense" && !have.has(i.id) && !isOfMortgage(h, i)).toSorted((a, b) => a.name.localeCompare(b.name))
}

// ── The figures ─────────────────────────────────────────────────────────────────────────────────────────────────────

const comingOf = (h: Household, { id }: ScheduledItem, today: Day): ReadonlyArray<ForecastItem> => outlook(h, today).items.filter((i) => itemOf(h, i) === id)
const isBilled = (h: Household, { id }: ScheduledItem, { nominal }: ForecastItem): boolean => chargedOn(h, id, nominal) !== undefined

/** The payment the estimate is shown for: the next one that has no bill yet, else the next one. */
export const estimatedFor = (h: Household, item: ScheduledItem, today: Day): Day => {
  const coming = comingOf(h, item, today)
  return (coming.find((i) => !isBilled(h, item, i)) ?? coming[0])?.nominal ?? today
}

/** Its next payment, and whether that's from a bill that came rather than an estimate. */
export const nextOf = (h: Household, { item }: BillerHere, today: Day): { readonly day: Day; readonly amount: Cents; readonly isBilled: boolean } | undefined => {
  const next = comingOf(h, item, today)[0]
  return next && { day: next.day, amount: next.amount, isBilled: isBilled(h, item, next) }
}

const count = (n: number, one: string): string => `${n} ${n === 1 ? one : `${one}s`}`
const wholePercent = (share: number): number => Math.sign(share) * Math.round(Math.abs(share) * 100)

export interface Figure {
  readonly label: string
  readonly value: string
  readonly note: string
}
export const billFigures = (h: Household, here: BillerHere, today: Day): ReadonlyArray<Figure> => {
  const { average, bills, recent, useShare } = billHistory(here.biller), last = bills.at(-1), next = nextOf(h, here, today)
  return [
    ...(last ? [{ label: "Last bill", value: Money.formatMoney(last.total), note: Days.mediumDate(last.bill.date) }] : []),
    ...(next ? [{ label: next.isBilled ? "Next, from the bill" : "Next, estimated", value: Money.formatMoney(Money.negate(next.amount)), note: `Due ${Days.mediumDate(next.day)}` }] : []),
    ...(average === undefined ? [] : [{ label: "Average bill", value: Money.formatMoney(average), note: recent.length === 1 ? "The only bill" : `Last ${count(recent.length, "bill")}` }]),
    ...(useShare === undefined ? [] : [{ label: "Paying for what you use", value: `${wholePercent(useShare)}%`, note: "The rest is delivery, fees and tax" }])
  ]
}

// ── Prices ──────────────────────────────────────────────────────────────────────────────────────────────────────────

const cents = (c: number, digits: Intl.NumberFormatOptions): string => (Math.abs(c) >= 100 ? Money.formatMoney(Money.rounded(c)) : `${c.toLocaleString("en", digits)}¢`)
/** "15.4¢", or in dollars from a dollar up. */
export const priceOf = (c: number): string => cents(c, { maximumFractionDigits: 3 })

export interface ChangeWords {
  readonly what: string
  readonly by: string
  readonly isUp: boolean
}
export const changesShown = 4
const wordsOf = (c: PriceChange): ChangeWords => {
  const by = wholePercent(changeOf(c))
  return { what: `${c.line}: ${priceOf(c.from)}/${c.per} → ${priceOf(c.to)}/${c.per}`, by: `${by < 0 ? "−" : "+"}${Math.abs(by)}% · from the ${Days.mediumDate(c.day)} bill`, isUp: c.to > c.from }
}
export const priceChangesOf = ({ biller }: BillerHere): ReadonlyArray<ChangeWords> => billHistory(biller).changes.slice(0, changesShown).map(wordsOf)

/** "14.5¢ → 15.4¢ per kWh". */
export const meterPrices = ({ meter, prices }: MeterHistory): string | undefined => {
  const one = { minimumFractionDigits: 1, maximumFractionDigits: 1 }
  return prices && `${cents(prices.first, one)} → ${cents(prices.last, one)} per ${meter.unit}`
}
/** What was used, as short as it can be under a bar. */
export const usedShort = (n: number): string => n.toLocaleString("en", { maximumFractionDigits: Math.abs(n) < 20 ? 1 : 0 })
export const meterTotal = ({ meter, points, total }: MeterHistory): string => `${usedShort(total)} ${meter.unit} over ${count(points.length, "bill")}`
export const readingWords = (n: number): string => n.toLocaleString("en", { maximumFractionDigits: 2 })

/** What a line charged for: "640 kWh @ 15.4¢". */
export const quantityOf = ({ amount, quantity, unit }: BillLine): string | undefined => {
  if (quantity === undefined) return undefined
  const many = `${quantity.toLocaleString("en", { maximumFractionDigits: 3, useGrouping: false })}${unit ? ` ${unit}` : ""}`
  return quantity > 0 ? `${many} @ ${priceOf(amount / quantity)}` : many
}

/** "12.39¢/kWh + 33¢/day". */
export const rateWords = ({ basis, fixed, meterID, perDay, perUnit, rate }: BillTemplateLine, { meters }: BillTemplate): string => {
  const price = (c: number) => cents(c, { maximumSignificantDigits: 4 }), unit = meters.find((m) => m.id === meterID)?.unit ?? "unit"
  switch (basis) {
    case "usage": return `${price(perUnit)}/${unit}`
    case "daily": return `${price(perDay)}/day`
    case "dailyAndUsage": return `${price(perDay)}/day + ${price(perUnit)}/${unit}`
    case "fixed": return Money.formatMoney(fixed)
    case "tax": return `${(rate * 100).toLocaleString("en", { maximumFractionDigits: 2 })}%`
  }
}

// ── The names under the bars ────────────────────────────────────────────────────────────────────────────────────────

export interface BarLabel {
  readonly month: string
  readonly year?: string
}
/** The narrowest a bar's place can be for "Nov ’26", and for "Nov", without touching the next. */
const roomForBoth = 44, roomForMonth = 26

/** A name for every bar, as long as there's room for: the year moves to a second line, under the first bar and where it changes. */
export const barLabels = (days: ReadonlyArray<Day>, room: number): ReadonlyArray<BarLabel> => days.map((day, i) => {
  const { month: m, year } = Days.civil(day), month = Days.monthNames[m - 1]!.slice(0, 3), short = `’${String(year % 100).padStart(2, "0")}`
  if (room >= roomForBoth) return { month: `${month} ${short}` }
  return { month: room < roomForMonth ? month.slice(0, 1) : month, ...(i === 0 || Days.civil(days[i - 1]!).year !== year ? { year: short } : {}) }
})

// ── The table ───────────────────────────────────────────────────────────────────────────────────────────────────────

export interface LineSaid {
  readonly line: BillLine
  /** Of its category's colour, or of the item's own. */
  readonly colour: string | undefined
  readonly quantity: string | undefined
}
export const linesOf = (h: Household, { biller: { template }, item }: BillerHere, bill: Bill): ReadonlyArray<LineSaid> => {
  const colour = colourKey(h.ledger.categories), charges = chargesOn(bill, template)
  return bill.lines.map((line, i) => ({ line, colour: colour(charges[i]!.category ?? item.category, false), quantity: quantityOf(line) }))
}
/** "Oct 13 – Nov 12". */
export const periodOf = ({ from, to }: Bill): string | undefined => (from === undefined || to === undefined ? undefined : `${Days.monthDay(from)} – ${Days.monthDay(to)}`)

// ── The estimate ────────────────────────────────────────────────────────────────────────────────────────────────────

export interface EstimateLine {
  readonly line: BillTemplateLine
  readonly colour: string | undefined
  readonly rate: string
  readonly counts: "Tax" | "Use" | "Delivery & fees"
  readonly amount: Cents
  readonly ends?: { readonly says: string; readonly isOver: boolean }
}
export interface EstimateSaid {
  readonly about: string
  readonly day: Day
  readonly total: Cents
  readonly lines: ReadonlyArray<EstimateLine>
}
export const estimateOf = (h: Household, { biller: { received = [], template }, item }: BillerHere, today: Day): EstimateSaid => {
  const day = estimatedFor(h, item, today), charges = likelyCharges(h, item, template, day, inflationOf(h)), colour = colourKey(h.ledger.categories)
  return {
    day, total: totalOfCharges(charges),
    about: `${template.followsBills && received.length > 0 ? "Rates and seasonal use are worked out from your bills each time you add one. " : ""}Payments with a bill use the bill's amount; later ones use this.`,
    lines: template.lines.map((line) => ({
      line, colour: colour(line.categoryID ?? item.category, false), rate: rateWords(line, template),
      counts: line.basis === "tax" ? "Tax" : line.isUsage ? "Use" : "Delivery & fees", amount: charges.find((c) => c.billLine === line.id)?.amount ?? Money.zero,
      ...(line.ends === undefined ? {} : { ends: { isOver: day > line.ends, says: `${day > line.ends ? "Ended" : "Until"} ${Days.mediumDate(line.ends)}` } })
    }))
  }
}

/** How its item's own category reads as a choice: "Same as Enmax (Utilities)". */
export const sameAsItem = (h: Household, { category, name }: ScheduledItem): string =>
  `Same as ${name} (${h.ledger.categories.find((c): boolean => c.id === (category as CategoryId | undefined))?.name ?? "none"})`
