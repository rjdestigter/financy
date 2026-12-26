import { type CategoryId } from "../../shared-kernel/index.ts"
import { type Category, lineage } from "../ledger/index.ts"
import { nameKey } from "./catalogue.ts"
import type { ItemHistory, ItemSpending } from "./history.ts"

/* Which things in the catalogue are listed, and in what order. */

export type ItemOrder =
  /** The last bought first, and what never was last. */
  | "recent"
  /** Only what was bought or returned in the period. */
  | "mostSpent"
  /** The furthest from its first price first, up or down. */
  | "priceChange"
/** Everything, what has no category, or what's under one and those inside it. */
export type ItemCategory = "all" | "none" | CategoryId
export interface ItemFilter {
  readonly search: string
  readonly category: ItemCategory
}

/** Spaces and signs alone look for nothing. */
export const isSearching = ({ search }: Pick<ItemFilter, "search">): boolean => nameKey(search) !== ""
/** The filter while its category is still there. One that's gone narrows nothing. */
export const currentFilter = (filter: ItemFilter, categories: ReadonlyArray<Category>): ItemFilter =>
  filter.category === "all" || filter.category === "none" || categories.some((c) => c.id === filter.category) ? filter : { ...filter, category: "all" }

/** What fits the search, by its name or another way it's written, and the category too. */
const fitting = ({ category, search }: ItemFilter, categories: ReadonlyArray<Category>) => {
  const key = nameKey(search), up = lineage(categories)
  return ({ item }: ItemHistory): boolean => {
    const above = item.categoryID === undefined ? [] : up(item.categoryID)
    return [item.name, ...item.aliases].some((text) => nameKey(text).includes(key)) && (category === "all" || (category === "none" ? above.length === 0 : above.some((c) => c.id === category)))
  }
}

/** Before anything can have been bought. */
const longAgo = -Number.MAX_SAFE_INTEGER
const lastBought = (a: ItemHistory, b: ItemHistory): number =>
  (b.bought.at(-1)?.day ?? longAgo) - (a.bought.at(-1)?.day ?? longAgo) || (a.item.name > b.item.name ? -1 : a.item.name < b.item.name ? 1 : 0)
const furthest = (a: ItemHistory, b: ItemHistory): number =>
  (b.change === undefined ? -1 : Math.abs(b.change)) - (a.change === undefined ? -1 : Math.abs(a.change)) || lastBought(a, b)

/** The ones to list, in order. `spending` is the period's. */
export const listItems = (
  histories: ReadonlyArray<ItemHistory>, filter: ItemFilter, order: ItemOrder, spending: ItemSpending, categories: ReadonlyArray<Category>
): ReadonlyArray<ItemHistory> => {
  const fits = histories.filter(fitting(currentFilter(filter, categories), categories))
  if (order !== "mostSpent") return fits.toSorted(order === "recent" ? lastBought : furthest)
  const byId = new Map(fits.map((x) => [x.item.id, x]))
  return spending.items.flatMap((s) => byId.get(s.item.id) ?? [])
}
