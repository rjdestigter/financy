import { Schema } from "effect"
import { CatalogueItemId, CategoryId, Day, Moment, ReceiptId, RowId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

export const CatalogueItem = Schema.Struct({
  id: CatalogueItemId,
  name: Schema.String,
  aliases: Schema.Array(Schema.String),
  note: Schema.String,
  categoryID: opt(CategoryId),
  unit: opt(Schema.String)
})

/** A receipt as its file gave it. Amounts here are dollars with decimals, not cents. */
export const Receipt = Schema.Struct({
  format: Schema.String,
  version: Schema.Int,
  store: Schema.String,
  date: Day,
  time: opt(Schema.String),
  lines: Schema.Array(
    Schema.Struct({
      text: Schema.String,
      amount: Schema.Finite,
      name: opt(Schema.String),
      quantity: opt(Schema.Finite),
      unit: opt(Schema.String),
      unitPrice: opt(Schema.Finite),
      category: opt(Schema.String)
    })
  ),
  taxes: opt(Schema.Array(Schema.Struct({ name: Schema.String, amount: Schema.Finite }))),
  subtotal: opt(Schema.Finite),
  total: Schema.Finite,
  payment: opt(Schema.Struct({ method: opt(Schema.String), last4: opt(Schema.String) })),
  source: opt(Schema.String),
  note: opt(Schema.String)
})

export const StoredReceipt = Schema.Struct({
  id: ReceiptId,
  receipt: Receipt,
  fileName: Schema.String,
  added: Moment,
  /** The row it belongs to. Missing: waiting for it. */
  transactionID: opt(RowId)
})

export const Purchases = Schema.Struct({
  catalogue: opt(Schema.Array(CatalogueItem)),
  receipts: opt(Schema.Array(StoredReceipt))
})
export type Purchases = typeof Purchases.Type
