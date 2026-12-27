import { Schema } from "effect"
import { CatalogueItemId, CategoryId, nameKey, remembered } from "../../shared-kernel/index.ts"

/* The things the household buys, each with the ways it's written on receipts. */

const opt = Schema.optionalKey

export const CatalogueItem = Schema.Struct({
  id: CatalogueItemId,
  name: Schema.String,
  /** Other ways it's written. */
  aliases: Schema.Array(Schema.String),
  note: Schema.String,
  /** Where its lines go when they don't say. */
  categoryID: opt(CategoryId),
  /** What a quantity of it counts, such as "jug" or "kg". */
  unit: opt(Schema.String)
})
export type CatalogueItem = typeof CatalogueItem.Type
export type Catalogue = ReadonlyArray<CatalogueItem>

/** Each item by what it's called and written as. The first one listed has a name that two share. */
const byKey = remembered((catalogue: Catalogue): ReadonlyMap<string, CatalogueItem> =>
  new Map(catalogue.flatMap((i) => [i.name, ...i.aliases].map((text) => [nameKey(text), i] as const)).toReversed()))
/** The item something is called by, by its name or another way it's written. */
export const itemCalled = (catalogue: Catalogue, text: string): CatalogueItem | undefined => {
  const key = nameKey(text)
  return key === "" ? undefined : byKey(catalogue).get(key)
}

export const withItem = (catalogue: Catalogue, id: CatalogueItemId, change: (i: CatalogueItem) => CatalogueItem): Catalogue =>
  catalogue.map((i) => (i.id === id ? change(i) : i))

const isWritten = (i: CatalogueItem, text: string): boolean => [i.name, ...i.aliases].some((a) => nameKey(a) === nameKey(text))
/** Another way an item is written. Its own name isn't one. */
export const alsoWritten = (catalogue: Catalogue, id: CatalogueItemId, text: string): Catalogue =>
  withItem(catalogue, id, (i) => (nameKey(text) === "" || isWritten(i, text) ? i : { ...i, aliases: [...i.aliases, text] }))
/** Lists an item ahead of another, so that it's the one a name they share means. */
export const aheadOf = (catalogue: Catalogue, id: CatalogueItemId, other: CatalogueItemId): Catalogue => {
  const at = catalogue.findIndex((i) => i.id === id), before = catalogue.findIndex((i) => i.id === other)
  return before < at ? [...catalogue.slice(0, before), catalogue[at]!, ...catalogue.slice(before, at), ...catalogue.slice(at + 1)] : catalogue
}
export const notWritten = (catalogue: Catalogue, id: CatalogueItemId, text: string): Catalogue =>
  withItem(catalogue, id, (i) => ({ ...i, aliases: i.aliases.filter((a) => nameKey(a) !== nameKey(text)) }))

export const withoutItem = (catalogue: Catalogue, id: CatalogueItemId): Catalogue => catalogue.filter((i) => i.id !== id)

/** One thing that was kept under two names: the first one's name and spellings are other ways the second is written. What something else is called stays with that. */
export const mergedInto = (catalogue: Catalogue, from: CatalogueItem, into: CatalogueItemId): Catalogue => {
  const left = withoutItem(catalogue, from.id), others = left.filter((i) => i.id !== into)
  return [from.name, ...from.aliases].filter((text) => !itemCalled(others, text)).reduce((so, text) => alsoWritten(so, into, text), left)
}

/** What's filed under one category, under another. */
export const refiledCatalogue = (catalogue: Catalogue, from: CategoryId, into: CategoryId): Catalogue => catalogue.map((i) => (i.categoryID === from ? { ...i, categoryID: into } : i))
