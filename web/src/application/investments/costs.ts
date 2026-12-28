import type { Household } from "../../contexts/household/index.ts"
import { type CostOf, costOf, type HeldAccount, type Holdings, isFund, type TypedCost } from "../../contexts/investments/index.ts"
import type { Day } from "../../shared-kernel/index.ts"
import { type Dealing, doing } from "../dealing.ts"

/* The yearly costs someone types, by the names they know. */

/** A fund or an account that has a cost to type, and what was. */
export interface CostToType extends CostOf {
  readonly name: string
  /** What it's called in full, or where to find the figure. */
  readonly about: string
  readonly typed: TypedCost | undefined
}

/** The funds, the largest first, then the accounts that are told as one. */
export const costsToType = (h: Household, { each, group, managed }: Pick<Holdings, "each" | "group" | "managed">, nameOf: (a: HeldAccount) => string): ReadonlyArray<CostToType> => {
  const costs = h.investments.costs ?? [], one = (of: CostOf, name: string, about: string): CostToType => ({ ...of, name, about, typed: costOf(costs, of) })
  return [
    ...each.filter((x) => isFund(x) && x.value > 0).map((x) => one({ of: "security", id: x.securityID }, x.symbol, x.name)),
    ...managed.map((a) => one({ of: "account", id: a.id }, nameOf(a), "What the funds in this portfolio cost together, without the management fee")),
    ...group.map((a) => one({ of: "account", id: a.id }, nameOf(a), "All it's charged a year, from the plan's statement"))
  ]
}

/** Kept as exactly as it's shown: to a thousandth of a percent. */
export const setCost = (h: Household, { id, name, of }: Pick<CostToType, "id" | "name" | "of">, rate: number | undefined, on: Day): Dealing =>
  doing(h, { domain: "investments", command: { kind: "setCost", of, id, rate: rate === undefined ? undefined : Math.round(rate * 1e5) / 1e5, on } }, `${rate === undefined ? "Removed" : "Changed"} the yearly cost of ${name}.`)
