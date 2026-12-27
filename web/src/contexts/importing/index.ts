import { Match, Schema } from "effect"
import { CsvLayout } from "./csv-layout.ts"
import { PayeeRule } from "./payee-rule.ts"
import { AccountId, type CategoryId, Day, Moment, PartId } from "../../shared-kernel/index.ts"

export * from "./bank-file.ts"
export { CsvLayout } from "./csv-layout.ts"
export { type CsvGuess, guessLayout, readingPositiveAs } from "./csv-guess.ts"
export * from "./already-here.ts"
export * from "./download-page.ts"
export * from "./filing.ts"
export * from "./freshness.ts"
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

/** The last four digits of each card that pays from an account: the ones it's said to have, and the numbers in what its files call it. */
export const cardEndings = ({ cardNumbers = [], importKey = "" }: Partial<Pick<BankLink, "cardNumbers" | "importKey">>): ReadonlySet<string> =>
  new Set([...cardNumbers.map((n) => n.replace(/\D/g, "")), ...importKey.split(/\D+/)].filter((digits) => digits.length >= 4).map((digits) => digits.slice(-4)))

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
  /** The page its statements are downloaded from, or that there's none. */
  | { readonly kind: "setDownloadPage"; readonly account: AccountId; readonly page: string | undefined }
  /** The text its files know an account by, or that there's none. */
  | { readonly kind: "setImportKey"; readonly account: AccountId; readonly importKey: string | undefined }
  /** The endings of the cards that pay from an account, all of them. */
  | { readonly kind: "setCardNumbers"; readonly account: AccountId; readonly cardNumbers: ReadonlyArray<string> }
  | { readonly kind: "keepRecord"; readonly record: ImportRecord }
  /** Rules are looked at from the first to the last. */
  | { readonly kind: "addRule"; readonly rule: PayeeRule; readonly at: "first" | "last" }
  | { readonly kind: "changeRule"; readonly rule: PayeeRule }
  | { readonly kind: "removeRule"; readonly rule: PartId }

const linked = (links: ReadonlyArray<BankLink>, link: BankLink): ReadonlyArray<BankLink> => {
  const isIts = (l: BankLink) => l.account === link.account
  return links.some(isIts) ? links.map((l) => (isIts(l) ? { ...l, ...link } : l)) : [...links, link]
}

const withoutKey = ({ importKey: _, ...link }: BankLink): BankLink => link
const withoutCards = ({ cardNumbers: _, ...link }: BankLink): BankLink => link
const withoutPage = ({ downloadPage: _, ...link }: BankLink): BankLink => link

export const handleImporting = (importing: Importing, command: ImportingCommand): Importing => {
  const { history, links, payeeRules } = importing, ruled = (rules: ReadonlyArray<PayeeRule>): Importing => ({ ...importing, payeeRules: rules })
  return Match.value(command).pipe(Match.discriminatorsExhaustive("kind")({
    keepRecord: ({ record }) => ({ ...importing, history: [record, ...history] }),
    setDownloadPage: ({ account, page }) => ({ ...importing, links: page === undefined ? links.map((l) => (l.account === account ? withoutPage(l) : l)) : linked(links, { account, downloadPage: page }) }),
    setImportKey: ({ account, importKey }) => ({
      ...importing, links: importKey === undefined ? links.map((l) => (l.account === account ? withoutKey(l) : l)) : linked(links, { account, importKey })
    }),
    setCardNumbers: ({ account, cardNumbers }) => ({ ...importing, links: linked(links, { account, cardNumbers }).map((l) => (l.account === account && cardNumbers.length === 0 ? withoutCards(l) : l)) }),
    link: ({ link }) => ({ ...importing, links: linked(links, link) }),
    addRule: ({ at, rule }) => ruled(at === "first" ? [rule, ...payeeRules] : [...payeeRules, rule]),
    changeRule: ({ rule }) => ruled(payeeRules.map((r) => (r.id === rule.id ? rule : r))),
    removeRule: ({ rule }) => ruled(payeeRules.filter((r) => r.id !== rule))
  }))
}

/** Payees that rules file under one category, under another. */
export const refiledRules = (importing: Importing, from: CategoryId, into: CategoryId): Importing => ({
  ...importing, payeeRules: importing.payeeRules.map((r) => (r.categoryID === from ? { ...r, categoryID: into } : r))
})
/** What it knew an account's files by goes with the account, and so do the rules for that account alone: they'd never fit again. */
export const withoutAccountIn = (importing: Importing, account: AccountId): Importing => ({
  ...importing, links: importing.links.filter((l) => l.account !== account), payeeRules: importing.payeeRules.filter((r) => r.accountID !== account)
})
