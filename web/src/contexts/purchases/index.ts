import { Match, Result, Schema } from "effect"
import { Moment, ReceiptId, RowId } from "../../shared-kernel/index.ts"
import { type Catalogue, CatalogueItem } from "./catalogue.ts"
import { type CatalogueCommand, type CatalogueRefusal, editCatalogue } from "./editing.ts"
import { Receipt } from "./receipt-file.ts"

export { type Catalogue, CatalogueItem, itemCalled, refiledCatalogue, withItem } from "./catalogue.ts"
export { type CatalogueCommand, CatalogueRefusal } from "./editing.ts"
export * from "./history.ts"
export * from "./item-list.ts"
export * from "./matching.ts"
export { addsUp, asReceipt, checkedReceipt, isReceiptFile, readReceipt, Receipt, ReceiptRefusal, totalOf } from "./receipt-file.ts"
export * from "./prices.ts"
export { type BoughtLine, boughtLines, type CatalogueNote, mainCategory, type Naming } from "./receipt-lines.ts"

const opt = Schema.optionalKey

export const StoredReceipt = Schema.Struct({
  id: ReceiptId,
  receipt: Receipt,
  fileName: Schema.String,
  added: Moment,
  /** The row it belongs to. Missing: waiting for it. */
  transactionID: opt(RowId)
})
export type StoredReceipt = typeof StoredReceipt.Type

export const Purchases = Schema.Struct({
  catalogue: opt(Schema.Array(CatalogueItem)),
  receipts: opt(Schema.Array(StoredReceipt))
})
export type Purchases = typeof Purchases.Type

export type PurchasesCommand =
  /** Adds a receipt, or puts one in place of itself. */
  | { readonly kind: "keepReceipt"; readonly receipt: StoredReceipt }
  | { readonly kind: "removeReceipt"; readonly receipt: ReceiptId }
  /** The catalogue with what a receipt's lines did to it. */
  | { readonly kind: "keepCatalogue"; readonly catalogue: Catalogue }
  | CatalogueCommand

export const handlePurchases = (purchases: Purchases, command: PurchasesCommand): Result.Result<Purchases, CatalogueRefusal> => {
  const { catalogue = [], receipts = [] } = purchases
  return Match.value(command).pipe(
    Match.discriminators("kind")({
      keepReceipt: ({ receipt }): Result.Result<Purchases, CatalogueRefusal> =>
        Result.succeed({ ...purchases, receipts: receipts.some((r) => r.id === receipt.id) ? receipts.map((r) => (r.id === receipt.id ? receipt : r)) : [...receipts, receipt] }),
      removeReceipt: ({ receipt }) => Result.succeed({ ...purchases, receipts: receipts.filter((r) => r.id !== receipt) }),
      keepCatalogue: ({ catalogue }) => Result.succeed({ ...purchases, catalogue })
    }),
    Match.orElse((edit) => Result.map(editCatalogue(catalogue, edit), (catalogue) => ({ ...purchases, catalogue })))
  )
}
