import { type Cents, Money } from "../../shared-kernel/index.ts"
import { isGroup } from "./accounts.ts"
import { type Holdings, isFund } from "./holdings.ts"
import type { HeldAccount, TypedCost, WealthsimpleLink } from "./link.ts"
import { isListed } from "./performance.ts"

/*
 * What holding it all costs a year: what's charged to an account, and what its funds take out of their own price. The sync has
 * only the first. The second is typed from a fund's fact sheet. What isn't known is never taken for free.
 */

/** What a cost is of: a fund, wherever it's held, or an account as one, when what's in it isn't listed. */
export type CostOf = Pick<TypedCost, "of" | "id">
/** No fund in Canada comes near it: more is a slip, such as 25 for 0.25. */
export const mostCost = 0.1

export const costOf = (costs: ReadonlyArray<TypedCost>, { id, of }: CostOf): TypedCost | undefined => costs.find((c) => c.of === of && c.id === id)

export interface AccountCost {
  readonly account: HeldAccount
  /** Management fees, as a yearly share. Zero when there are none, missing when that isn't known. */
  readonly charged: number | undefined
  /** What its funds take, as a share of the whole account, as far as it's known. */
  readonly inside: number
  /** What it holds that has no cost typed yet. */
  readonly untyped: ReadonlyArray<CostOf>
  /** What's typed for it has the charges in it too, as a group plan's statement does. */
  readonly isAllInOne: boolean
  /** Everything known, as a yearly share. */
  readonly rate: number
  readonly yearly: Cents
  /** There's more to it that isn't known, so it's at least this. */
  readonly isAtLeast: boolean
}
export interface Costs {
  /** The largest account first. One that holds no funds and is charged nothing isn't here: it costs nothing. */
  readonly each: ReadonlyArray<AccountCost>
  readonly rate: number
  readonly yearly: Cents
  readonly isAtLeast: boolean
}

/** `chargedTo` is an account's management fees, as a yearly share. */
export const costsOf = (link: WealthsimpleLink, { group, managed }: Pick<Holdings, "group" | "managed">, costs: ReadonlyArray<TypedCost>, chargedTo: (a: HeldAccount) => number | undefined): Costs => {
  const heldIn = Map.groupBy(link.holdings ?? [], (h) => h.accountID), asOne = new Set([...managed, ...group].map((a) => a.id))
  const each = link.accounts.flatMap((account): ReadonlyArray<AccountCost> => {
    const value = account.value ?? Money.zero, charged = chargedTo(account), funds = (heldIn.get(account.id) ?? []).filter((h) => isFund(h) && h.value > 0), isOne = asOne.has(account.id)
    if (account.currency !== "CAD" || !isListed({ value }) || (!isOne && funds.length === 0 && !charged)) return []
    const parts = isOne ? [{ of: { of: "account", id: account.id } as const, value }] : funds.map((h) => ({ of: { of: "security", id: h.securityID } as const, value: h.value }))
    const told = parts.map((p) => ({ ...p, cost: costOf(costs, p.of) })), untyped = told.filter((p) => !p.cost).map((p) => p.of)
    const inside = told.reduce((so, p) => so + p.value * (p.cost?.rate ?? 0), 0) / value, isAllInOne = isOne && isGroup(account)
    const rate = inside + (isAllInOne && untyped.length === 0 ? 0 : charged ?? 0)
    return [{ account, charged, inside, untyped, isAllInOne, rate, yearly: Money.cents(Math.round(value * rate)), isAtLeast: untyped.length > 0 || (charged === undefined && !isAllInOne) }]
  }).toSorted((a, b) => (b.account.value ?? 0) - (a.account.value ?? 0))
  const yearly = Money.sum(each.map((c) => c.yearly)), worth = Money.sum(each.map((c) => c.account.value ?? Money.zero))
  return { each, yearly, rate: worth > 0 ? yearly / worth : 0, isAtLeast: each.some((c) => c.isAtLeast) }
}
