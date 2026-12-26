import { Schema } from "effect"
import { AccountId, CategoryId, Day, Moment, PartId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey
const Column = Schema.Int

/** How a bank lays out its CSV. Columns count from 0. */
export const CsvLayout = Schema.Struct({
  separator: Schema.String,
  header: opt(Schema.Array(Schema.String)),
  width: Schema.Int,
  date: Column,
  dateOrder: Schema.String,
  description: Schema.Array(Column),
  amount: opt(Column),
  debit: opt(Column),
  credit: opt(Column),
  balance: opt(Column),
  account: opt(Column),
  amountFlipped: opt(Schema.Boolean),
  balanceFlipped: opt(Schema.Boolean)
})

/** How an account is known to its bank's files. */
export const BankLink = Schema.Struct({
  account: AccountId,
  importKey: opt(Schema.String),
  /** Card endings that belong to it. */
  cardNumbers: opt(Schema.Array(Schema.String)),
  csv: opt(CsvLayout),
  downloadPage: opt(Schema.String)
})
export type BankLink = typeof BankLink.Type

/** "When the description contains, or is exactly, … file it as …" */
export const PayeeRule = Schema.Struct({
  id: PartId,
  contains: Schema.Array(Schema.String),
  isTransfer: Schema.Boolean,
  categoryID: opt(CategoryId),
  renameTo: opt(Schema.String),
  accountID: opt(AccountId),
  /** It must be the entire description. Missing: any part of it. */
  whole: opt(Schema.Boolean)
})
export type PayeeRule = typeof PayeeRule.Type

export const ImportRecord = Schema.Struct({
  id: PartId,
  date: Moment,
  fileName: Schema.String,
  accountNames: Schema.Array(Schema.String),
  added: Schema.Int,
  duplicates: Schema.Int,
  matched: Schema.Int,
  needsReview: Schema.Int,
  accountIDs: opt(Schema.Array(AccountId)),
  firstDay: opt(Day),
  lastDay: opt(Day),
  problem: opt(Schema.String),
  replacedManual: opt(Schema.Int),
  receiptsMatched: opt(Schema.Int)
})

export const Importing = Schema.Struct({
  links: Schema.Array(BankLink),
  payeeRules: Schema.Array(PayeeRule),
  /** Newest first. */
  history: Schema.Array(ImportRecord)
})
export type Importing = typeof Importing.Type
