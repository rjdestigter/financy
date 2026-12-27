import type { Household } from "../../contexts/household/index.ts"
import { type Account, categoryPath, findAccount, type RegisterRow } from "../../contexts/ledger/index.ts"
import type { Receipt } from "../../contexts/purchases/index.ts"
import { type AccountId, type CategoryId, type Cents, type Day, Days, Money, nameKey } from "../../shared-kernel/index.ts"

/* Things of a household in the words an assistant is given. */

export const iso = Days.toIso
export const isoMonth = (month: Day): string => iso(month).slice(0, 7)
export const { formatMoney } = Money
export const { mediumDate } = Days

export const accountName = (h: Household, id: AccountId): string => findAccount(h.ledger, id)?.name ?? "an account"
export const pathOf = (h: Household, category: CategoryId): string => categoryPath(h.ledger.categories)(category)

/** "−$243.50 from Rewards Visa", or "−$750.00 from Everyday Chequing to High-Interest Savings". */
export const moveWords = (h: Household, amount: Cents, account: AccountId, to?: AccountId): string =>
  `${formatMoney(amount, { sign: true })} ${amount > 0 ? "into" : "from"} ${accountName(h, account)}${to === undefined ? "" : ` to ${accountName(h, to)}`}`

/** The same, with the amount only for an assistant that may see it, or that said it. */
export const shownMove = (h: Household, amount: Cents, account: AccountId, to: AccountId | undefined, isShown: boolean): string => isShown ? moveWords(h, amount, account, to)
  : `${amount > 0 ? "into" : "from"} ${accountName(h, account)}${to === undefined ? "" : ` to ${accountName(h, to)}`}`

/** “Costco” on Dec 10, 2026, −$52.85 from Rewards Visa */
export const rowWords = (h: Household, { account, amount, day, payee }: RegisterRow): string => `“${payee || "No name"}” on ${mediumDate(day)}, ${moveWords(h, amount, account)}`

/** Without a long number in it, together or in groups: an account number typed into a name isn't passed on. */
export const withoutNumbers = (name: string): string => name.replace(/\d(?:[\s.\p{Pd}/()_]*\d){5,}/gu, "…")
/** What a name is known by here: as it is, and as it's told without its long number. */
export const keysOf = (name: string): ReadonlyArray<string> => [name, withoutNumbers(name)].map(nameKey).filter((k) => k !== "")

export const startUpper = (text: string): string => `${text.charAt(0).toUpperCase()}${text.slice(1)}`
/** "a, b and c" */
export const listed = (all: ReadonlyArray<string>, last = "and"): string => (all.length < 2 ? all.join("") : `${all.slice(0, -1).join(", ")} ${last} ${all.at(-1)}`)
export const counted = (n: number, one: string, more = `${one}s`): string => `${n} ${n === 1 ? one : more}`

/** How a receipt was paid, as far as it says. */
export const paidWith = ({ payment }: Receipt): { readonly paymentMethod?: string; readonly paymentLast4?: string } => {
  const method = payment?.method?.trim(), last4 = payment?.last4?.replace(/\D/g, "").slice(-4)
  return { ...(method ? { paymentMethod: method } : {}), ...(last4 && last4.length === 4 ? { paymentLast4: last4 } : {}) }
}

/** Of something recorded that's from before what an account is known to hold. */
export const heldAlready = ({ known, name }: Pick<Account, "known" | "name">): string => `It's from before ${name}'s balance was last given (as of ${mediumDate(known.day)}), so that balance has it already and stays the same.`
