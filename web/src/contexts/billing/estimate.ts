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

/** What each line of the bill paid on a day is likely to be. A tax is on the others before they're rounded. */
export const estimate = ({ days, lines, meters }: BillTemplate, on: Day): ReadonlyArray<Charge> => {
  const month = Days.civil(on).month, isOn = (l: BillTemplateLine) => l.ends === undefined || on <= l.ends
  const meterOf = (l: BillTemplateLine) => meters.find((m) => m.id === l.meterID)
  const usedBy = (l: BillTemplateLine): number => meterOf(l)?.usage[month - 1] ?? 0
  const exactly = (l: BillTemplateLine): number =>
    l.basis === "usage" ? l.perUnit * usedBy(l) : l.basis === "daily" ? l.perDay * days
      : l.basis === "dailyAndUsage" ? l.perDay * days + l.perUnit * usedBy(l) : l.fixed
  const charge = (l: BillTemplateLine, cents: number): Charge => {
    const meter = isMetered(l) ? meterOf(l) : undefined
    return { name: l.name, amount: Money.rounded(cents), category: l.categoryID, billLine: l.id, ...(meter ? { quantity: usedBy(l), unit: meter.unit } : {}) }
  }
  const others = lines.filter((l) => l.basis !== "tax" && isOn(l))
  return [
    ...others.map((l) => charge(l, exactly(l))),
    ...lines.filter((l) => l.basis === "tax" && isOn(l)).map((tax) => charge(tax, others.filter((l) => isTaxOn(tax, l)).reduce((sum, l) => sum + exactly(l), 0) * tax.rate))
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
