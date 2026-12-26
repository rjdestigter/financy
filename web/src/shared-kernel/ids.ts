import { type Brand, Schema, SchemaTransformation } from "effect"

const guid = /^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$/

/** An id as written in the household's file: a UUID in capitals. Each kind of thing has its own type of id. */
const id = <const B extends string>(_name: B) =>
  Schema.String.check(Schema.isPattern(guid)).pipe(
    Schema.decodeTo(
      Schema.String,
      SchemaTransformation.transform({ decode: (s: string) => s.toUpperCase(), encode: (s: string) => s })
    )
  ) as unknown as Schema.Codec<string & Brand.Brand<B>, string>

export const AccountId = id("AccountId")
export type AccountId = typeof AccountId.Type
export const CategoryId = id("CategoryId")
export type CategoryId = typeof CategoryId.Type
export const EntryId = id("EntryId")
export type EntryId = typeof EntryId.Type
/** One account's side of an entry: what a bank shows as a transaction. Receipts point at it. */
export const RowId = id("RowId")
export type RowId = typeof RowId.Type
export const LineId = id("LineId")
export type LineId = typeof LineId.Type
export const ScheduledItemId = id("ScheduledItemId")
export type ScheduledItemId = typeof ScheduledItemId.Type
export const CatalogueItemId = id("CatalogueItemId")
export type CatalogueItemId = typeof CatalogueItemId.Type
export const ReceiptId = id("ReceiptId")
export type ReceiptId = typeof ReceiptId.Type
/** Things only ever looked up beside their owner: a pay item, a meter, an import. */
export const PartId = id("PartId")
export type PartId = typeof PartId.Type
