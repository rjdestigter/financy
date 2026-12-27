import { Result } from "effect"
import type { Household } from "../../contexts/household/index.ts"
import { endingOf, kindName } from "../../contexts/importing/index.ts"
import type { Account, AccountKind } from "../../contexts/ledger/index.ts"
import { nameKey } from "../../shared-kernel/index.ts"
import { type NotDealt, refuse } from "../dealing.ts"
import { accountName } from "./words.ts"

/* Which account a statement is for, or a new one would be: the one with that name, else the only one of its kind that ends in its digits. */

/** The kinds that a statement can be for. A mortgage has a statement of its own kind. */
export const statementKinds = ["chequing", "savings", "creditCard", "loan"] as const satisfies ReadonlyArray<AccountKind>

export interface AccountSent {
  readonly name: string
  readonly kind: AccountKind
  /** Four, or none. */
  readonly digits: string | undefined
}
export const kindWords = (kind: AccountKind): string => kindName[kind].toLowerCase()
export const accountWords = ({ kind, name }: Pick<Account, "kind" | "name">): string => `${name} (${kindWords(kind)})`

/** `at` is what the tool calls its name and digits. Undefined when there's none. */
export const accountSent = (h: Household, { digits, kind, name }: AccountSent, at: { readonly name: string; readonly digits: string }): Result.Result<Account | undefined, NotDealt> => {
  const { accounts } = h.ledger, keys = new Map(h.importing.links.map((l) => [l.account, l.importKey ?? ""]))
  /** What its number ends in: as its bank's files have it, else as its name does. */
  const own = (a: Account): string | undefined => endingOf(keys.get(a.id) ?? "") ?? endingOf(a.name)
  const ends = (a: Account): boolean => digits !== undefined && own(a) === digits
  const named = accounts.filter((a) => nameKey(a.name) === nameKey(name)), ofKind = accounts.filter((a) => a.kind === kind)
  // Of several with that name, the only one of its kind is meant as if it had the name to itself.
  const alike = named.filter((a) => a.kind === kind), one = alike.length === 1 ? alike[0] : named[0]
  if (one && named.length > 1 && alike.length !== 1) {
    const fit = digits === undefined ? [] : alike.filter(ends), called = `${named.length} accounts are called ${one.name} in the app`
    return fit[0] && fit.length === 1 ? Result.succeed(fit[0]) : refuse(digits === undefined
      ? `${called}. Say which with the last four digits of its number in \`${at.digits}\`, or the person can rename one.`
      : `${called}, and ${kindWords(kind)} with a number ending in ${digits} doesn't pick out one of them. The person can rename one, or give a new account another name.`)
  }
  if (one) {
    if (one.kind !== kind) return refuse(`${one.name} is ${kindWords(one.kind)} in the app, not ${kindWords(kind)}. Give the kind it has, or another name if this is a different account.`)
    const number = own(one)
    if (digits === undefined || number === undefined || number === digits) return Result.succeed(one)
    // Its number ends in other digits, so those say which account it is, as a bank's file would.
    const [other, ...more] = ofKind.filter((a) => a !== one && own(a) === digits)
    return other && more.length === 0 ? Result.succeed(other)
      : refuse(`${one.name}'s number ends in ${number} in the app, not ${digits}. Check the digits; if it's another account, give it a name of its own in \`${at.name}\`.`)
  }
  const near = ofKind.filter(ends)
  return near.length < 2 ? Result.succeed(near[0])
    : refuse(`More than one ${kindWords(kind)} account ends in ${digits}: ${near.map((a) => accountName(h, a.id)).join(", ")}. Say which by its name in \`${at.name}\`.`)
}
