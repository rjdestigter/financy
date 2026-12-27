import { type AccountId, type Cents, type Day, Days } from "../../shared-kernel/index.ts"
import { type AccountKind, debtKinds } from "../ledger/index.ts"
import { unnamedAccount } from "./bank-file.ts"
import type { FileRow } from "./file-row.ts"

/* Whose rows a file has: the accounts here that its names for them are, and the ones that aren't here yet. */

/** What of an account here says which of a file's names is its. */
export interface KeyedAccount {
  readonly id: AccountId
  readonly kind: AccountKind
  readonly importKey?: string
}

// ── The kind a name says ────────────────────────────────────────────────────────────────────────────────────────────

/** The first that fits wins. Each is a whole word, or the beginning of one; with a space at its end it's the whole word. */
const beginnings: ReadonlyArray<readonly [AccountKind, ReadonlyArray<string>]> = [
  ["mortgage", ["mortgage", "hypothe"]],
  ["loan", ["line of credit", "credit line", "creditline", "loan", "pret ", "marge de credit"]],
  ["creditCard", ["visa", "mastercard", "master card", "amex", "american express", "credit card", "carte de credit"]],
  ["savings", ["saving", "epargne", "moneymrkt", "money market"]],
  ["chequing", ["cheq", "check", "chq", "courant"]]
]

/** Fifteen or sixteen of a card's number, its middle starred out or not. */
const isCardNumber = (part: string): boolean => /^[\d*x]{15,16}$/.test(part) && part.replace(/\D/g, "").length >= 8

/** "Checking 000-1234", "Visa", "…-loan-1", or the number of a card. Undefined when neither the words nor the number say. */
export const kindNamed = (name: string): AccountKind | undefined => {
  const text = name.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase(), words = ` ${text.split(/\P{L}+/u).filter(Boolean).join(" ")} `
  return beginnings.find(([, some]) => some.some((b) => words.includes(` ${b}`)))?.[0] ??
    // An OFX card statement has no kind of its own.
    (words.startsWith(" card ") || text.split(/[\s'"]+/).some(isCardNumber) ? "creditCard" : undefined)
}

// ── The accounts here ───────────────────────────────────────────────────────────────────────────────────────────────

/**
 * Whether a file's name for an account has a key in it. One that's all digits has to end a number, so "1234" isn't found in
 * the middle of a card's. Groups of digits with only spaces or dashes between them are one number.
 */
const carries = (name: string, key: string): boolean =>
  key !== "" && (/^\d+$/.test(key) ? new RegExp(`${key}(?![\\s-]*\\d)`).test(name) : name.toLowerCase().includes(key.toLowerCase()))

/** However it's spaced and in whichever case, it's one name. */
const plain = (name: string): string => name.trim().toLowerCase().replace(/\s+/g, " ")

/**
 * The account each name in the file is for: the one with the longest key in it, then the kind it says. Where that leaves
 * two, or one account for two names, it's nobody's: that has to be said, not guessed.
 */
export const ownersAmong = (accounts: ReadonlyArray<KeyedAccount>) => (rows: ReadonlyArray<FileRow>): ReadonlyMap<string, AccountId> => {
  const found = [...new Set(rows.filter((r) => r.account === undefined).map((r) => r.accountText))].flatMap((name) => {
    const fits = accounts.flatMap(({ id, importKey = "", kind }) => (carries(name, importKey) ? [{ id, kind, length: importKey.length }] : []))
    const longest = Math.max(...fits.map((f) => f.length)), closest = fits.filter((f) => f.length === longest), kind = kindNamed(name)
    const [one, ...more] = closest.length > 1 && kind ? closest.filter((f) => f.kind === kind) : closest
    return one && more.length === 0 ? [[name, one.id] as const] : []
  })
  const names = Map.groupBy(found, ([, id]) => id)
  return new Map(found.filter(([, id]) => new Set(names.get(id)!.map(([name]) => plain(name))).size === 1))
}

// ── Balances ────────────────────────────────────────────────────────────────────────────────────────────────────────

export interface GivenBalance {
  readonly amount: Cents
  /** The day it's as of. Never one that hasn't come. */
  readonly day: Day
  /** No transaction came with it. */
  readonly isAlone: boolean
}

const balanceDay = ({ balanceDay, day, isBalanceOnly }: FileRow, today: Day): Day =>
  Days.earliest(today, isBalanceOnly || balanceDay === undefined ? day : Days.latest(day, balanceDay))

/**
 * The newest balance among one account's rows: by the day it's as of, then the row's own, then its place in the file. One
 * after a row that's still to come has that row in it already, so it's nobody's balance yet.
 */
export const newestBalance = (rows: ReadonlyArray<FileRow>, today: Day): GivenBalance | undefined => {
  const [newest] = rows.flatMap((row) => (row.balance === undefined || (row.day > today && !row.isBalanceOnly) ? [] : [{ row, amount: row.balance, day: balanceDay(row, today) }]))
    .toSorted((a, b) => b.day - a.day || b.row.day - a.row.day || a.row.index - b.row.index)
  return newest && { amount: newest.amount, day: newest.day, isAlone: newest.row.isBalanceOnly === true }
}

/**
 * The balance a file gives an account, when it's news: as of the day the account's is `known` for or later. Strictly later when
 * the file has nothing else that's new for it. An account that was added without one takes the first it's given.
 */
export const newsOfBalance = (rows: ReadonlyArray<FileRow>, { hasNews, isWaiting, known, today }: {
  readonly known: Day; readonly today: Day; readonly isWaiting: boolean; readonly hasNews: boolean
}): GivenBalance | undefined => {
  const given = newestBalance(rows, today)
  return given && (isWaiting || given.day > known || (hasNews && !given.isAlone && given.day === known)) ? given : undefined
}

// ── The ones that aren't here ───────────────────────────────────────────────────────────────────────────────────────

/** An account a file is for that isn't here yet, as far as the file says. */
export interface UnknownAccount {
  /** What the file calls it. */
  readonly accountText: string
  /** Undefined: it has to be asked. */
  readonly kind: AccountKind | undefined
  /** One to start from: "Chequing ••1234". */
  readonly name: string
  /** What finds it in its next file. Undefined when the file doesn't name it. */
  readonly importKey: string | undefined
  readonly balance: GivenBalance | undefined
  /** One here whose key is in this name and in another of the file, so that it could be either. */
  readonly mayBe: AccountId | undefined
  readonly transactions: number
  readonly from: Day
  readonly to: Day
}

/** What an account of a kind is called until someone names it. */
export const kindName: { readonly [K in AccountKind]: string } = {
  chequing: "Chequing", savings: "Savings", cash: "Cash", creditCard: "Credit card", mortgage: "Mortgage", loan: "Loan", investment: "Investment", asset: "Asset"
}

/** What a number ends in, which stays when a bank stars out the rest: of the last with four digits or more, else of the longest. */
const lastFour = (name: string): string | undefined => {
  const runs = (name.match(/\d+/g) ?? []).toReversed()
  return (runs.find((r) => r.length >= 4) ?? runs.toSorted((a, b) => b.length - a.length)[0])?.slice(-4)
}

/** The last four digits of the number in a name: of its last run of four or more. "Visa ••4567" and "4520********4567" both end in 4567. */
export const endingOf = (name: string): string | undefined => (name.match(/\d{4,}/g) ?? []).at(-1)?.slice(-4)

/** Whether two names can be of one account: not when each has all of its number, and they differ. */
export const couldBeSameNumber = (a: string, b: string): boolean => {
  const [x, y] = [a, b].map((name) => (name.replace(/(\d)[\s-]+(?=\d)/g, "$1").match(/\d+/g) ?? []).toSorted((s, t) => t.length - s.length)[0] ?? "") as [string, string]
  return x === y || x.length < 9 || y.length < 9
}

/** The accounts these rows are for that none here answers to, in the order the file has them. */
export const unknownAccounts = (rows: ReadonlyArray<FileRow>, accounts: ReadonlyArray<KeyedAccount>, today: Day): ReadonlyArray<UnknownAccount> => {
  const owners = ownersAmong(accounts)(rows), names = new Set(rows.map((r) => r.accountText))
  const unowned = Map.groupBy(rows.filter((r) => r.account === undefined && !owners.has(r.accountText)), (r) => r.accountText.trim().toLowerCase())
  // Names that differ only in their capitals are one account's, as one key finds them both.
  return [...unowned.values()].map((own): UnknownAccount => {
    const { accountText } = own[0]!, kind = kindNamed(accountText), ending = lastFour(accountText), days = own.map((r) => r.day)
    // A card goes by what it ends in, unless another in the file has that too. Any other by all of its name, as a kind and a
    // number together tell apart two accounts with one number.
    const isByEnding = kind === "creditCard" && ending?.length === 4 && ![...names].some((n) => plain(n) !== plain(accountText) && n.includes(ending))
    const importKey = isByEnding ? ending : accountText === unnamedAccount ? "" : accountText.trim()
    return {
      accountText, kind, importKey: importKey || undefined,
      name: ending ? `${kind ? kindName[kind] : "Account"} ••${ending}` : kind ? kindName[kind] : importKey || "New account",
      balance: newestBalance(own, today), mayBe: accounts.find((a) => carries(accountText, a.importKey ?? ""))?.id,
      transactions: own.filter((r) => !r.isBalanceOnly).length, from: days.reduce(Days.earliest), to: days.reduce(Days.latest)
    }
  })
}

/** Whether a file's unknown account can be one of this kind: not when what the file says of it rules that out. */
export const couldBeA = (kind: AccountKind, { kind: said }: Pick<UnknownAccount, "kind">): boolean =>
  kind !== "asset" && kind !== "cash" && (said === undefined || kind === said || debtKinds.has(kind) === debtKinds.has(said))
