import { Schema } from "effect"
import { AccountId, CategoryId, PartId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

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

/** Banks pad their descriptions, so runs of spaces are one, and those at the ends are nothing. */
const evenlySpaced = (text: string): string => text.replace(/\s+/g, " ").toLowerCase()
export const plain = (text: string): string => evenlySpaced(text.trim())

export const ruleFits = ({ accountID, contains, whole }: PayeeRule, description: string, account: AccountId): boolean =>
  (accountID === undefined || accountID === account) &&
  contains.some((t) => (whole ? plain(t) === plain(description) : evenlySpaced(description).includes(evenlySpaced(t))))

/** The fewest letters a rule's words may have. Fewer would file payees nobody meant. */
export const shortestText = 3

/** Says where what it fits goes. One with nothing chosen yet, or that only gives a name, files nothing. */
export const filesPayees = (r: PayeeRule): boolean => r.isTransfer || r.categoryID !== undefined

/** The same words for the same account, or for every one, matched the same way: a second one would add nothing. */
export const hasSameText = (r: PayeeRule, { accountID, contains, whole = false }: Pick<PayeeRule, "accountID" | "contains" | "whole">): boolean => {
  const key = (t: string) => (whole ? plain(t) : evenlySpaced(t)), words = new Set(contains.map(key)), its = new Set(r.contains.map(key))
  return (r.whole ?? false) === whole && r.accountID === accountID && words.size === its.size && [...words].every((w) => its.has(w))
}

/** A rule for payees like the one with these words: those with the first two in them. Undefined when that's too little to go by. */
export const ruleLike = (words: string, id: PartId, to: Pick<PayeeRule, "categoryID" | "isTransfer">): PayeeRule | undefined => {
  const text = words.trim().split(/\s+/).slice(0, 2).join(" ").toLowerCase()
  return text.length < shortestText ? undefined : { id, contains: [text], ...to }
}

/** One whole description is written as it is, with any commas it has. */
const isOneWhole = ({ contains, whole = false }: Pick<PayeeRule, "contains" | "whole">): boolean => whole && contains.length <= 1

/** A rule's words to type over: a comma after each. One with a comma of its own is in quotes, or it would come back as two. */
export const textsShown = (rule: Pick<PayeeRule, "contains" | "whole">): string =>
  rule.contains.map((t) => (isOneWhole(rule) || !/,|^\s*"/.test(t) ? t : `"${t.replaceAll('"', '""')}"`)).join(", ")

/** The words typed for a rule. */
export const textsTyped = (typed: string, rule: Pick<PayeeRule, "contains" | "whole">): ReadonlyArray<string> => {
  const texts = isOneWhole(rule) ? [typed] : [...typed.matchAll(/\s*"((?:[^"]|"")*)"\s*(?:,|$)|([^,]+)/g)].map(([, quoted, bare]) => quoted?.replaceAll('""', '"') ?? bare ?? "")
  return texts.map((t) => t.trim()).filter((t) => t !== "")
}

/** What the rules make of a row. */
export interface ByRules {
  /** The first that fits and says where things go: one that only gives a name is passed over. */
  readonly filedBy: PayeeRule | undefined
  /** The name given by the first that fits and has one. */
  readonly name: string | undefined
}

/**
 * The rule that names a payee. One that only files is passed over, so that a rule made to file payees alike, which goes before the
 * others, never takes a name away.
 */
export const namingOf = (rules: ReadonlyArray<PayeeRule>, description: string, account: AccountId): PayeeRule | undefined =>
  rules.find((r) => r.renameTo !== undefined && ruleFits(r, description, account))

export const byRules = (rules: ReadonlyArray<PayeeRule>, description: string, account: AccountId): ByRules => {
  const fits = rules.filter((r) => ruleFits(r, description, account))
  return { filedBy: fits.find(filesPayees), name: namingOf(fits, description, account)?.renameTo }
}
