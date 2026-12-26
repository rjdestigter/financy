import { type CategoryId, type Cents, type Day, Days, Money, type PartId } from "../../shared-kernel/index.ts"
import type { Bill, BillTemplate, BillTemplateLine } from "./bill.ts"

/* What a bill comes to: the lines of one that came, or what they're likely to be. */

/** One line of what a payment is for. Below zero for a credit. */
export interface Charge {
  readonly name: string
  readonly amount: Cents
  readonly category?: CategoryId | undefined
  readonly quantity?: number | undefined
  readonly unit?: string | undefined
  /** The template's line it is. */
  readonly billLine?: PartId | undefined
}

export const totalOfCharges = (charges: ReadonlyArray<Charge>): Cents => Money.sum(charges.map((c) => c.amount))

export const isMetered = ({ basis }: Pick<BillTemplateLine, "basis">): boolean => basis === "usage" || basis === "dailyAndUsage"
export const isTaxed = ({ basis, untaxed }: Pick<BillTemplateLine, "basis" | "untaxed">): boolean => untaxed !== true && basis !== "tax"
/** Whether a tax is on another line. */
export const isTaxOn = (tax: BillTemplateLine, line: BillTemplateLine): boolean => isTaxed(line) && (tax.meterID === undefined || line.meterID === tax.meterID)

const usedIn = ({ meters }: BillTemplate, l: BillTemplateLine, month: number): number => meters.find((m) => m.id === l.meterID)?.usage[month - 1] ?? 0
/** What a line that's no tax comes to in a month, before it's rounded. */
const exactly = (t: BillTemplate, l: BillTemplateLine, month: number): number =>
  l.basis === "usage" ? l.perUnit * usedIn(t, l, month) : l.basis === "daily" ? l.perDay * t.days
    : l.basis === "dailyAndUsage" ? l.perDay * t.days + l.perUnit * usedIn(t, l, month) : l.fixed
const taxOn = (t: BillTemplate, tax: BillTemplateLine, others: ReadonlyArray<BillTemplateLine>, month: number): number =>
  others.filter((l) => isTaxOn(tax, l)).reduce((sum, l) => sum + exactly(t, l, month), 0) * tax.rate

/** Whether its estimates are amounts at all. A reading that's far off can put them past any bill. */
export const isEstimable = (t: BillTemplate): boolean => {
  const others = t.lines.filter((l) => l.basis !== "tax"), most = Money.largestDollars * 100
  return Array.from({ length: 12 }, (_, i) => i + 1).every((month) =>
    t.lines.reduce((sum, l) => sum + Math.abs(l.basis === "tax" ? taxOn(t, l, others, month) : exactly(t, l, month)), 0) <= most)
}

/** What each line of the bill paid on a day is likely to be. A tax is on the others before they're rounded. */
export const estimate = (t: BillTemplate, on: Day): ReadonlyArray<Charge> => {
  const { lines, meters } = t, month = Days.civil(on).month, isOn = (l: BillTemplateLine) => l.ends === undefined || on <= l.ends
  const meterOf = (l: BillTemplateLine) => meters.find((m) => m.id === l.meterID)
  const charge = (l: BillTemplateLine, cents: number): Charge => {
    const meter = isMetered(l) ? meterOf(l) : undefined
    return { name: l.name, amount: Money.rounded(cents), category: l.categoryID, billLine: l.id, ...(meter ? { quantity: usedIn(t, l, month), unit: meter.unit } : {}) }
  }
  const others = lines.filter((l) => l.basis !== "tax" && isOn(l))
  return [
    ...others.map((l) => charge(l, exactly(t, l, month))),
    ...lines.filter((l) => l.basis === "tax" && isOn(l)).map((tax) => charge(tax, taxOn(t, tax, others, month)))
  ]
}

/** Grown with prices, each line to the cent. */
export const grownBy = (factor: number, charges: ReadonlyArray<Charge>): ReadonlyArray<Charge> =>
  factor === 1 ? charges : charges.map((c) => ({ ...c, amount: Money.rounded(c.amount * factor) }))

/** The lines of a bill that came. One with no category of its own goes where the template's line does. */
export const chargesOn = (bill: Bill, template: BillTemplate): ReadonlyArray<Charge> => bill.lines.map(({ amount, billLineID, categoryID, name, quantity, unit }) => ({
  name, amount, quantity, unit, billLine: billLineID, category: categoryID ?? template.lines.find((l) => l.id === billLineID)?.categoryID
}))

/** What a payment usually comes to: the average of the year ahead, paid once a month. */
export const typicalBill = (template: BillTemplate, today: Day): Cents =>
  Money.cents(Math.trunc(Money.sum(Array.from({ length: 12 }, (_, i) => totalOfCharges(estimate(template, Days.addMonths(today, i))))) / 12))
