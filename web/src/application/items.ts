import { Result } from "effect"
import { change, type Household, type HouseholdCommand } from "../contexts/household/index.ts"
import { categoryPath, lineage } from "../contexts/ledger/index.ts"
import {
  type Catalogue, type CatalogueCommand, type CatalogueItem, currentFilter, isSearching, itemCalled, type ItemCategory, type ItemFilter, type ItemHistory, itemHistories, type ItemOrder, itemSpending, type ItemSpent,
  listItems, type Purchase, type UnknownLine, unitPrice, unknownLines
} from "../contexts/purchases/index.ts"
import { type CatalogueItemId, type CategoryId, type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { colourKey } from "./colour.ts"
import { type Dealt, type Fresh, NotDealt } from "./dealing.ts"

/* What the household buys, item by item: how often, for how much, and whether the price is moving. */

type Doing = Result.Result<Dealt, NotDealt>
const catalogueOf = (h: Household): Catalogue => h.purchases.catalogue ?? []

// ── The period ──────────────────────────────────────────────────────────────────────────────────────────────────────

export type PeriodKind = "month" | "year"
export interface ItemPeriod {
  readonly kind: PeriodKind
  /** How many back from the current one. */
  readonly back: number
}
/** Its days, and what it's called: "December 2026 so far" while it's going on. */
export const periodOf = ({ back, kind }: ItemPeriod, today: Day): { readonly from: Day; readonly through: Day; readonly name: string } => {
  const { month, year } = Days.civil(today)
  const from = kind === "year" ? Days.day(year - back, 1, 1) : Days.addMonths(Days.day(year, month, 1), -back), its = Days.civil(from)
  const name = kind === "year" ? String(its.year) : `${Days.monthName(from)} ${its.year}`
  return { from, through: Days.addDays(Days.addMonths(from, kind === "year" ? 12 : 1), -1), name: back === 0 ? `${name} so far` : name }
}

// ── The list ────────────────────────────────────────────────────────────────────────────────────────────────────────

export interface ItemChoices extends ItemFilter {
  readonly order: ItemOrder
  readonly period: ItemPeriod
}

export interface ItemRow {
  readonly item: CatalogueItem
  readonly history: ItemHistory
  /** Of its category, as a dot. */
  readonly colour: string | undefined
  /** Where it's filed, and how often it was bought: in the period, when that's the order. */
  readonly detail: string
  /** "+9%", once it's 1% or more. */
  readonly change: { readonly text: string; readonly isUp: boolean } | undefined
  /** The last price: "$6.49/jug". */
  readonly price: string | undefined
  /** In the period, when that's the order, or else ever. Missing for what never was bought. */
  readonly spent: Cents | undefined
}

export interface ItemsHere {
  readonly rows: ReadonlyArray<ItemRow>
  readonly says: string
  /** The category picked, while it's still there. */
  readonly category: ItemCategory
  readonly categories: ReadonlyArray<{ readonly id: ItemCategory; readonly name: string }>
  readonly stats: ReadonlyArray<{ readonly label: string; readonly value: string; readonly note: string }>
  /** A row of its own when it's needed for the list to add up to its total. */
  readonly notInCatalogue: Cents | undefined
  /** What takes away what left nothing to list. */
  readonly clears: string | undefined
  readonly isEmpty: boolean
  readonly unknown: ReadonlyArray<UnknownLine & { readonly colour: string | undefined }>
}

const times = (n: number) => `${n}×`

/** "$6.49/jug", or what it cost when nothing says how many. */
export const priceWords = (p: Purchase, unit: string | undefined): string =>
  `${Money.formatMoney(Money.rounded(unitPrice(p)))}${p.quantity ? `/${p.unit ?? unit ?? "each"}` : ""}`

/** "1.2 kg", and nothing for one of something. */
export const quantityWords = ({ quantity, unit }: Purchase): string | undefined =>
  quantity === undefined || quantity === 0 || (quantity === 1 && unit === undefined) ? undefined : `${quantity.toLocaleString("en", { maximumFractionDigits: 3 })}${unit === undefined ? "" : ` ${unit}`}`

const everBought = ({ all, bought, returned }: ItemHistory): string => {
  const last = bought.at(-1), back = all.at(-1)
  if (!last) return back ? `Returned ${Days.mediumDate(back.day)} at ${back.payee}` : "Not bought yet"
  return `Bought ${times(bought.length)}, last ${Days.mediumDate(last.day)} at ${last.payee}${returned === 0 ? "" : ` · Returned ${times(returned)}`}`
}
const boughtIn = ({ bought, returned }: ItemSpent): string =>
  [...(bought > 0 ? [`Bought ${times(bought)}`] : []), ...(returned > 0 ? [`Returned ${times(returned)}`] : [])].join(" · ")

/** The categories worth picking: those with items in them. One that only holds another with the same items isn't. */
const categoriesOf = (h: Household, picked: ItemCategory): ItemsHere["categories"] => {
  const { categories } = h.ledger, up = lineage(categories), path = categoryPath(categories), items = catalogueOf(h)
  const held = Map.groupBy(items.flatMap((i) => (i.categoryID === undefined ? [] : up(i.categoryID).map((c) => c.id))), (c) => c)
  const count = (id: CategoryId) => held.get(id)?.length ?? 0
  const isWorth = (id: CategoryId) => count(id) > 0 && !categories.some((c) => c.kind === "inside" && c.parent === id && count(c.id) === count(id))
  return [
    { id: "all", name: "All categories" },
    ...categories.filter((c) => c.id === picked || isWorth(c.id)).map((c) => ({ id: c.id, name: path(c.id) })).toSorted((a, b) => a.name.localeCompare(b.name)),
    ...(picked === "none" || items.some((i) => i.categoryID === undefined || up(i.categoryID).length === 0) ? [{ id: "none" as const, name: "No category" }] : [])
  ]
}

const money = (c: Cents) => Money.formatMoney(c)

/** What the Items screen has. */
export const itemsHere = (h: Household, { order, period, ...asked }: ItemChoices, today: Day): ItemsHere => {
  const { categories } = h.ledger, items = catalogueOf(h), path = categoryPath(categories), colour = colourKey(categories)
  const filter = currentFilter(asked, categories), { category, search } = filter, isSought = isSearching(filter), isNarrowed = isSought || category !== "all"
  const { from, name, through } = periodOf(period, today), spending = itemSpending(h.ledger, items, from, through)
  const histories = itemHistories(h.ledger, items)
  const listed = listItems(histories, filter, order, spending, categories), inPeriod = new Map(spending.items.map((s) => [s.item.id, s])), isPeriod = order === "mostSpent"
  const rows = listed.map((history): ItemRow => {
    const { item } = history, its = isPeriod ? inPeriod.get(item.id) : undefined, last = history.bought.at(-1), change = history.change ?? 0
    return {
      item, history, colour: item.categoryID === undefined || path(item.categoryID) === "" ? undefined : colour(item.categoryID, false),
      detail: `${(item.categoryID && path(item.categoryID)) || "No category"} · ${its ? boughtIn(its) : everBought(history)}`,
      change: Math.abs(change) < 0.01 ? undefined : { text: `${change > 0 ? "+" : "−"}${Math.round(Math.abs(change) * 100)}%`, isUp: change > 0 },
      price: last && priceWords(last, item.unit), spent: its ? its.spent : history.all.length === 0 ? undefined : history.spent
    }
  })
  const unknown = unknownLines(h.ledger), purchases = spending.items.reduce((n, s) => n + s.bought, 0)

  /** "Nothing under Food › Groceries matches “pizza”". */
  const nothing = (): string => {
    const inIt = isPeriod ? ` you bought in ${name}` : "", place = category === "all" ? "" : category === "none" ? " without a category" : ` under ${path(category)}`
    if (isSought) return `Nothing${inIt}${place} matches “${search.trim()}”`
    return category === "none" ? (isPeriod ? `Everything${inIt} has a category` : "Every item has a category") : `Nothing${inIt} is${place}`
  }
  /** Whatever it's narrowed to, nothing is there. */
  const isBare = isPeriod && spending.items.length === 0
  const says = (): string => {
    if (items.length === 0) return "Items are added from receipts, or by you"
    if (isNarrowed && rows.length === 0) return isBare ? `None of your items were bought in ${name}` : nothing()
    if (order === "recent") return "Most recently bought first"
    if (order === "priceChange") return "Biggest price change first, up or down. Items bought only once are last."
    if (isNarrowed) return `Most spent in ${name} first · ${money(Money.sum(rows.flatMap((r) => r.spent ?? [])))} on these`
    return spending.items.length === 0 && spending.notInCatalogue === 0 ? `Nothing bought in ${name}` : `Most spent in ${name} first · ${money(spending.total)} in all`
  }
  return {
    rows, says: says(), category, categories: categoriesOf(h, category),
    stats: [
      { label: "Items", value: items.length.toLocaleString("en"), note: `${histories.filter((x) => x.bought.length > 0).length} bought` },
      { label: name, value: Money.formatMoney(Money.subtract(spending.total, spending.notInCatalogue), { decimals: false }), note: `${purchases} purchase${purchases === 1 ? "" : "s"} of catalogued items` },
      { label: "Not in the catalogue", value: unknown.length.toLocaleString("en"), note: "Lines on your transactions" }
    ],
    notInCatalogue: isPeriod && !isNarrowed && spending.notInCatalogue !== 0 ? spending.notInCatalogue : undefined,
    clears: items.length === 0 || !isNarrowed || isBare || rows.length > 0 ? undefined : !isSought ? "Show all categories" : category === "all" ? "Clear the search" : "Clear the search and category",
    isEmpty: items.length === 0,
    unknown: unknown.map((u) => ({ ...u, colour: u.category === undefined ? undefined : colour(u.category, false) }))
  }
}

// ── Changing it ─────────────────────────────────────────────────────────────────────────────────────────────────────
// Lines written as something in the catalogue are linked to it after any change, with the rest of what follows one.

/** Says what was done, when it can be. */
const doing = (h: Household, command: CatalogueCommand, says: (item: string) => string): Doing => {
  const whole: HouseholdCommand = { domain: "purchases", command }, name = command.kind === "addItem" ? command.item.name : nameOf(h, command.item)
  return Result.match(change(h, whole), { onFailure: ({ message }) => Result.fail(new NotDealt({ message })), onSuccess: () => Result.succeed({ command: whole, says: says(name) }) })
}
const nameOf = (h: Household, id: CatalogueItemId): string => catalogueOf(h).find((i) => i.id === id)?.name ?? ""

/** Adds something to the catalogue. What it already has under that name isn't added again: there's nothing to do then. */
export const addItem = (h: Household, called: string, category: CategoryId | undefined, { id }: Fresh): { readonly item: CatalogueItemId; readonly doing: Doing | undefined } => {
  const name = isSearching({ search: called }) ? called.trim() : "New item", had = itemCalled(catalogueOf(h), name)
  if (had) return { item: had.id, doing: undefined }
  const item: CatalogueItem = { id: id() as CatalogueItemId, name, aliases: [], note: "", ...(category === undefined ? {} : { categoryID: category }) }
  return { item: item.id, doing: doing(h, { kind: "addItem", item }, () => `Added ${name} to the catalogue.`) }
}
export const renameItem = (h: Household, item: CatalogueItemId, name: string): Doing => doing(h, { kind: "renameItem", item, name }, (was) => `Renamed ${was} to ${name.trim()}.`)
export const fileItem = (h: Household, item: CatalogueItemId, category: CategoryId | undefined): Doing =>
  doing(h, { kind: "fileItem", item, category }, (it) => (category === undefined ? `${it} has no category now.` : `${it} is under ${categoryPath(h.ledger.categories)(category)} now.`))
export const countItemIn = (h: Household, item: CatalogueItemId, unit: string): Doing =>
  doing(h, { kind: "countItemIn", item, unit }, (it) => (unit.trim() === "" ? `${it} has no unit now.` : `${it} is counted by the ${unit.trim()} now.`))
/** Lines that say so are it from now on. */
export const writeItemAs = (h: Household, item: CatalogueItemId, text: string): Doing => doing(h, { kind: "writeItemAs", item, text }, (it) => `“${text.trim()}” is ${it} now.`)
/** Lines that were written so before stay what they are. */
export const dontWriteItemAs = (h: Household, item: CatalogueItemId, text: string): Doing =>
  doing(h, { kind: "dontWriteItemAs", item, text }, (it) => `“${text}” isn't ${it} any more. Lines it already has stay.`)
export const mergeItems = (h: Household, item: CatalogueItemId, into: CatalogueItemId): Doing => doing(h, { kind: "mergeItem", item, into }, (it) => `Merged ${it} into ${nameOf(h, into)}.`)
export const deleteItem = (h: Household, item: CatalogueItemId): Doing => doing(h, { kind: "removeItem", item }, (it) => `Deleted ${it}. Its lines stay on their transactions.`)
