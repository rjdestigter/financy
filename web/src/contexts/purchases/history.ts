import { type AccountId, type CatalogueItemId, type CategoryId, type Cents, type Day, Money, nameKey, remembered } from "../../shared-kernel/index.ts"
import { type Category, type Ledger, register } from "../ledger/index.ts"
import { type Catalogue, type CatalogueItem } from "./catalogue.ts"
import { changeOf, isReturn, type Price, pricesOf, type Purchase } from "./prices.ts"

/* What was paid for the things in the catalogue, and for what isn't in it, from the lines payments are in. */

export interface ItemHistory {
  readonly item: CatalogueItem
  /** Bought and returned, oldest first. */
  readonly all: ReadonlyArray<Purchase>
  readonly bought: ReadonlyArray<Purchase>
  readonly returned: number
  /** Less what came back. */
  readonly spent: Cents
  /** What one cost each time, where the units can be compared with the latest. */
  readonly prices: ReadonlyArray<Price>
  /** The last of those against the first, 0.1 for 10% more. Missing until there are two. */
  readonly change: number | undefined
}

interface LineBought extends Purchase {
  readonly account: AccountId
  readonly name: string
  readonly item: CatalogueItemId | undefined
  readonly isBill: boolean
  /** Where it goes: its own, or the payment's. */
  readonly filed: CategoryId | undefined
}

const taxNames: ReadonlySet<string> = new Set(["gst", "pst", "hst", "qst", "tax", "taxes", "sales tax", "gst hst", "gst pst"])

/** Whether a line could be a thing that was bought: not a bill's, a tax, or a part of a pay or mortgage payment. */
const couldBeItem = (categories: ReadonlyArray<Category>) => {
  const parts = new Set(categories.filter((c) => c.role !== undefined).map((c) => c.id))
  return ({ filed, isBill, name }: LineBought): boolean => !isBill && !(filed !== undefined && parts.has(filed)) && !taxNames.has(nameKey(name))
}

/** What's moved between the household's own accounts buys nothing. A tax isn't a thing that was bought, also when something in the catalogue is called that. */
const linesIn = remembered((ledger: Ledger): ReadonlyArray<LineBought> => {
  const could = couldBeItem(ledger.categories)
  return register(ledger).filter((r) => !r.isMove).flatMap((r) => r.parts.flatMap(({ amount, category, line }) => {
    if (!line) return []
    const its = {
      line: line.id, row: r.row, account: r.account, day: r.day, payee: r.payee, name: line.name, cost: Money.negate(amount), quantity: line.quantity, unit: line.unit,
      item: line.item, isBill: line.billLine !== undefined, filed: category ?? r.category
    }
    return [could(its) ? its : { ...its, item: undefined }]
  }))
})

const byItem = remembered((ledger: Ledger) => Map.groupBy(linesIn(ledger).toSorted((a, b) => a.day - b.day), (l) => l.item))

/** Everything in the catalogue with what was paid for it, in the catalogue's order. */
export const itemHistories = (ledger: Ledger, catalogue: Catalogue): ReadonlyArray<ItemHistory> => {
  const lines = byItem(ledger)
  return catalogue.map((item) => {
    const all = lines.get(item.id) ?? [], bought = all.filter((p) => !isReturn(p)), prices = pricesOf(item, bought)
    return { item, all, bought, returned: all.length - bought.length, spent: Money.sum(all.map((p) => p.cost)), prices, change: changeOf(prices) }
  })
}

// ── Not in the catalogue ────────────────────────────────────────────────────────────────────────────────────────────

/** Lines written alike that aren't anything in the catalogue. */
export interface UnknownLine {
  readonly key: string
  readonly name: string
  readonly count: number
  readonly total: Cents
  readonly last: Day
  readonly category: CategoryId | undefined
}

/** The lines to put in the catalogue, the latest first. Coupons and what came back aren't things to buy, and nor is what has no name. */
export const unknownLines = (ledger: Ledger): ReadonlyArray<UnknownLine> => {
  const could = couldBeItem(ledger.categories), lines = linesIn(ledger).filter((l) => l.item === undefined && l.cost > 0 && nameKey(l.name) !== "" && could(l))
  return [...Map.groupBy(lines, (l) => nameKey(l.name))].map(([key, all]) => {
    const last = all.reduce((so, l) => (l.day >= so.day ? l : so))
    return { key, name: last.name, count: all.length, total: Money.sum(all.map((l) => l.cost)), last: last.day, category: all[0]!.filed }
  }).toSorted((a, b) => b.last - a.last || b.count - a.count)
}

// ── A period ────────────────────────────────────────────────────────────────────────────────────────────────────────

export interface ItemSpent {
  readonly item: CatalogueItem
  /** Less what came back in it. */
  readonly spent: Cents
  readonly bought: number
  readonly returned: number
}
export interface ItemSpending {
  /** Bought or returned in it, the most spent first. */
  readonly items: ReadonlyArray<ItemSpent>
  readonly notInCatalogue: Cents
  readonly total: Cents
}

/** What the lines of a period came to, before tax: item by item, and one figure for what isn't in the catalogue. */
export const itemSpending = (ledger: Ledger, catalogue: Catalogue, from: Day, through: Day, account?: AccountId): ItemSpending => {
  const could = couldBeItem(ledger.categories), items = new Map(catalogue.map((i) => [i.id, i]))
  // One known as something that's gone isn't in the catalogue.
  const lines = Map.groupBy(linesIn(ledger).filter((l) => l.day >= from && l.day <= through && (account === undefined || l.account === account)), (l) => (l.item === undefined ? undefined : items.get(l.item)))
  const spent = [...lines].flatMap(([item, all]): ReadonlyArray<ItemSpent> => {
    const returned = all.filter(isReturn).length
    return item ? [{ item, spent: Money.sum(all.map((l) => l.cost)), bought: all.length - returned, returned }] : []
  }).toSorted((a, b) => b.spent - a.spent || (a.item.name < b.item.name ? -1 : 1))
  const notInCatalogue = Money.sum((lines.get(undefined) ?? []).filter(could).map((l) => l.cost))
  return { items: spent, notInCatalogue, total: Money.sum([notInCatalogue, ...spent.map((s) => s.spent)]) }
}
