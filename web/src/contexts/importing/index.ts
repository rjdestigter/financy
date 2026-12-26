import { Schema } from "effect"
import { CsvLayout } from "./csv-layout.ts"
import { PayeeRule } from "./payee-rule.ts"
import { AccountId, Day, Moment, PartId } from "../../shared-kernel/index.ts"

export * from "./bank-file.ts"
export { CsvLayout } from "./csv-layout.ts"
export { type CsvGuess, guessLayout, readingPositiveAs } from "./csv-guess.ts"
export * from "./already-here.ts"
export * from "./pairing.ts"
export * from "./payee-rule.ts"
export * from "./placement.ts"
export * from "./whose.ts"
export { type Doubt, FileRefusal, type FileRow, type Read, unsure } from "./file-row.ts"

const opt = Schema.optionalKey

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
export type ImportRecord = typeof ImportRecord.Type

export const Importing = Schema.Struct({
  links: Schema.Array(BankLink),
  payeeRules: Schema.Array(PayeeRule),
  /** Newest first. */
  history: Schema.Array(ImportRecord)
})
export type Importing = typeof Importing.Type

/** What someone can ask of it. */
export type ImportingCommand =
  /** What an account's files are known by, from now on. What isn't said stays. */
  | { readonly kind: "link"; readonly link: BankLink }
  | { readonly kind: "keepRecord"; readonly record: ImportRecord }

export const handleImporting = (importing: Importing, c: ImportingCommand): Importing => {
  if (c.kind === "keepRecord") return { ...importing, history: [c.record, ...importing.history] }
  const { links } = importing, isIts = (l: BankLink) => l.account === c.link.account
  return { ...importing, links: links.some(isIts) ? links.map((l) => (isIts(l) ? { ...l, ...c.link } : l)) : [...links, c.link] }
}
