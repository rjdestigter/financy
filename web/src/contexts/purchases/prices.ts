import type { Cents, Day, LineId, RowId } from "../../shared-kernel/index.ts"
import type { CatalogueItem } from "./catalogue.ts"

/* What one of something cost over time. Only prices for the same kind of unit say anything about each other. */

/** One time something was bought, or went back. */
export interface Purchase {
  readonly line: LineId
  readonly row: RowId
  readonly day: Day
  readonly payee: string
  /** What it added to what was spent: below zero when money came back. */
  readonly cost: Cents
  readonly quantity: number | undefined
  readonly unit: string | undefined
}
export const isReturn = ({ cost }: Purchase): boolean => cost < 0

/** In cents for one, or for all of it when nothing says how many. A return's too. */
export const unitPrice = ({ cost, quantity }: Purchase): number => Math.abs(cost) / (quantity ? Math.abs(quantity) : 1)

/** What a purchase cost for one, in the unit the latest one is priced by. */
export interface Price { readonly purchase: Purchase; readonly each: number }

/** What a unit measures, and how much of it: kilograms, or litres. Anything else is counted, by its own name. */
interface Unit { readonly of: string; readonly size: number }
const weights: Readonly<Record<string, number>> = { kg: 1, kilo: 1, kilogram: 1, g: 0.001, gram: 0.001, mg: 0.000_001, lb: 0.453_592_37, pound: 0.453_592_37, oz: 0.028_349_523_125 }
const volumes: Readonly<Record<string, number>> = { l: 1, litre: 1, liter: 1, dl: 0.1, cl: 0.01, ml: 0.001, millilitre: 0.001, milliliter: 0.001 }

const unitCalled = (text: string): Unit => {
  const said = text.trim().toLowerCase().replace(/\.$/, ""), one = said.length > 2 ? said.replace(/s$/, "") : said
  const weight = weights[one] ?? weights[said], volume = volumes[one] ?? volumes[said]
  return weight !== undefined ? { of: "weight", size: weight } : volume !== undefined ? { of: "volume", size: volume } : { of: `each ${["", "ea", "each"].includes(one) ? "" : one}`, size: 1 }
}

/** A price with no quantity is for one of what's counted, and for nobody knows how much of what's weighed. */
const unitOf = ({ quantity, unit }: Purchase, item: CatalogueItem): Unit | undefined => {
  const its = unitCalled(unit ?? item.unit ?? "")
  return quantity || its.of.startsWith("each") ? its : undefined
}

/** The prices that can be compared with the latest one, oldest first. None when it isn't known what the latest one is for. */
export const pricesOf = (item: CatalogueItem, bought: ReadonlyArray<Purchase>): ReadonlyArray<Price> => {
  const newest = bought.at(-1), last = newest && unitOf(newest, item)
  return last === undefined ? [] : bought.flatMap((purchase) => {
    const unit = unitOf(purchase, item)
    return unit?.of === last.of ? [{ purchase, each: unitPrice(purchase) * (last.size / unit.size) }] : []
  })
}

/** The last price against the first, 0.1 for 10% more. Undefined until there are two to compare. */
export const changeOf = (prices: ReadonlyArray<Price>): number | undefined => {
  const first = prices[0]?.each, last = prices.at(-1)?.each
  if (prices.length < 2 || !first || last === undefined) return undefined
  // Not last / first - 1, which rounds a rise and a drop of the same size differently.
  return (last - first) / first
}
