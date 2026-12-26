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
export const plain = (text: string): string => text.trim().replace(/\s+/g, " ").toLowerCase()

export const ruleFits = ({ accountID, contains, whole }: PayeeRule, description: string, account: AccountId): boolean =>
  (accountID === undefined || accountID === account) &&
  contains.some((t) => (whole ? plain(t) === plain(description) : description.toLowerCase().includes(t.toLowerCase())))

/** The fewest letters a rule's words may have. Fewer would file payees nobody meant. */
export const shortestText = 3

/** Says where what it fits goes. One with nothing chosen yet, or that only gives a name, files nothing. */
export const filesPayees = (r: PayeeRule): boolean => r.isTransfer || r.categoryID !== undefined

/** The same words on every account, matched the same way: a second one would add nothing. */
export const hasSameText = (r: PayeeRule, { contains, whole = false }: Pick<PayeeRule, "contains" | "whole">): boolean => {
  const key = (t: string) => (whole ? plain(t) : t.toLowerCase()), words = new Set(contains.map(key)), its = new Set(r.contains.map(key))
  return (r.whole ?? false) === whole && r.accountID === undefined && words.size === its.size && [...words].every((w) => its.has(w))
}

/** A rule for payees like this one: those with its first two words in them. Undefined when that's too little to go by. */
export const ruleLike = (payee: string, id: PartId, to: Pick<PayeeRule, "categoryID" | "isTransfer">): PayeeRule | undefined => {
  const text = payee.trim().split(/\s+/).slice(0, 2).join(" ").toLowerCase()
  return text.length < shortestText ? undefined : { id, contains: [text], ...to }
}

/** A rule's words as they're typed: one after each comma, unless it's one whole description, which may have a comma in it. */
export const textsTyped = (typed: string, isOneWhole: boolean): ReadonlyArray<string> =>
  (isOneWhole ? [typed] : typed.split(",")).map((t) => t.trim()).filter((t) => t !== "")

/** What the rules make of a row. */
export interface ByRules {
  /** The first that fits and says where things go: one that only gives a name is passed over. */
  readonly filedBy: PayeeRule | undefined
  /** The name the first that fits gives, if any. */
  readonly name: string | undefined
}

export const byRules = (rules: ReadonlyArray<PayeeRule>, description: string, account: AccountId): ByRules => {
  const fits = rules.filter((r) => ruleFits(r, description, account))
  return { filedBy: fits.find(filesPayees), name: fits[0]?.renameTo }
}
