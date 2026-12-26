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
const plain = (text: string): string => text.trim().replace(/\s+/g, " ").toLowerCase()

export const ruleFits = ({ accountID, contains, whole }: PayeeRule, description: string, account: AccountId): boolean =>
  (accountID === undefined || accountID === account) &&
  contains.some((t) => (whole ? plain(t) === plain(description) : description.toLowerCase().includes(t.toLowerCase())))

/** What the rules make of a row. */
export interface ByRules {
  /** The first that fits and says where things go: one that only gives a name is passed over. */
  readonly filedBy: PayeeRule | undefined
  /** The name the first that fits gives, if any. */
  readonly name: string | undefined
}

export const byRules = (rules: ReadonlyArray<PayeeRule>, description: string, account: AccountId): ByRules => {
  const fits = rules.filter((r) => ruleFits(r, description, account))
  return { filedBy: fits.find((r) => r.isTransfer || r.categoryID !== undefined), name: fits[0]?.renameTo }
}
