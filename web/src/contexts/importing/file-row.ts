import { Result, Schema } from "effect"
import type { AccountId, CategoryId, Cents, Day } from "../../shared-kernel/index.ts"

/** One transaction as a bank's file has it, before it's in an account here. Money in is above zero. */
export interface FileRow {
  /** What the file calls the account. Empty when it doesn't say. */
  readonly accountText: string
  /** The account here, when the way the file was read says so. */
  readonly account?: AccountId
  readonly day: Day
  readonly description: string
  readonly amount: Cents
  /** What was in the account after it. */
  readonly balance?: Cents
  /** The day that balance is of, when it's its own: a statement can close after its last transaction. */
  readonly balanceDay?: Day
  /** Its place in the file, newest first, to put those of one day in order. */
  readonly index: number
  /** The bank's own id for it. */
  readonly externalId?: string
  /** A statement of a quiet month: a closing balance and no transaction. */
  readonly isBalanceOnly?: true
  /** Someone read it off a page, so its words aren't the bank's. */
  readonly isReadOff?: true
  /** What it is by itself, whatever it's called. What the household says of it goes before this. */
  readonly filedAs?: { readonly kind: "move" } | { readonly kind: "category"; readonly category: CategoryId }
  /** The account here that a move went to or came from, when what was read says so. */
  readonly otherAccount?: AccountId
}

/** What a file's columns leave open. */
export const doubts = ["dateOrder", "sign", "columns"] as const
export type Doubt = (typeof doubts)[number]

/** A file that isn't read, and why. Nothing of it is taken. */
export class FileRefusal extends Schema.TaggedError<FileRefusal>()("FileRefusal", {
  reason: Schema.Literals(["unrecognised", "empty", "misdated", "illegible", "severalAccounts", "unsure", "whichWayIn"]),
  message: Schema.String
}) {}
export type Read<T> = Result.Result<T, FileRefusal>

const refuse = (reason: FileRefusal["reason"], message: string) => Result.fail(new FileRefusal({ reason, message }))
const either = new Intl.ListFormat("en", { type: "disjunction", style: "long" })

export const unrecognised = () => refuse("unrecognised",
  "This file isn't a format the app knows yet. Supported now: OFX or QFX from any bank (often called a Money, Quicken or Quickbooks download), and CSV downloads.")
/** One column of amounts, and nothing that says whether the positive ones are money in. */
export const whichWayIn = () => refuse("whichWayIn", "Financy can't tell whether the positive amounts in this file are money in or money out.")
export const empty = () => refuse("empty", "The file has no transactions in it.")
/** `row` names it: "Row 5", or the transaction. `written` is the date as the file has it. */
export const misdated = (row: string, written: string) => refuse("misdated", written === ""
  ? `${row} has no date, so nothing was imported from this file.`
  : `${row}'s date, ${written}, isn't a real date, so nothing was imported from this file.`)
export const illegible = (row: string, written: string) => refuse("illegible", written === ""
  ? `${row} has no amount, so nothing was imported from this file.`
  : `${row}'s amount, ${written}, isn't one Financy can read, so nothing was imported from this file.`)
export const cutOff = (row: string) => refuse("illegible", `${row} stops before its last column, so nothing was imported from this file.`)
export const runningOn = (row: string) => refuse("illegible", `A quote opens in ${row} and doesn't close, so nothing was imported from this file.`)
export const severalAccounts = (names: ReadonlyArray<string>) => refuse("severalAccounts",
  `This file could be for ${names.join(" or ")}: their statements are laid out the same way, and it doesn't say which account it's from.`)

const about: { readonly [D in Doubt]: string } = {
  dateOrder: "whether its dates put the day or the month first", sign: "which amounts are money in and which are money out", columns: "which column is which"
}
export const unsure = (open: ReadonlySet<Doubt>) => refuse("unsure",
  `Financy can't be sure ${either.format(doubts.filter((d) => open.has(d)).map((d) => about[d])).replace(", or ", " or ")}, so it hasn't read this file. If your bank offers an OFX or QFX download, that one reads without guessing.`)

/** Runs of spaces and line ends as one space. */
export const oneSpaced = (text: string): string => text.trim().replace(/\s+/g, " ")
