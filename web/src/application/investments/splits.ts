import type { Household } from "../../contexts/household/index.ts"
import { aimOf, type HeldAccount, type Holdings, hasSplitToType, type Split, type SplitOf, type TypedSplit, typedSplit } from "../../contexts/investments/index.ts"
import type { Day } from "../../shared-kernel/index.ts"
import { type Dealing, doing } from "../dealing.ts"

/* How much of a fund, or of an account as one, is in stocks and in bonds, as someone types it: "60/40". */

export interface SplitToType extends SplitOf {
  readonly name: string
  readonly about: string
  readonly typed: TypedSplit | undefined
  /** What the fund itself aims for, which counts until something's typed. */
  readonly aim: Split | undefined
}

/** The funds, the largest first, then the accounts that are told as one. */
export const splitsToType = (h: Household, { each, group, managed }: Pick<Holdings, "each" | "group" | "managed">, nameOf: (a: HeldAccount) => string): ReadonlyArray<SplitToType> => {
  const splits = h.investments.splits ?? [], one = (of: SplitOf, name: string, about: string, aim?: Split): SplitToType => ({ ...of, name, about, typed: typedSplit(splits, of), aim })
  return [
    ...each.filter((x) => hasSplitToType(x) && x.value > 0).map((x) => one({ of: "security", id: x.securityID }, x.symbol, x.name, aimOf(x))),
    ...managed.map((a) => one({ of: "account", id: a.id }, nameOf(a), "The whole portfolio, from its page at Wealthsimple")),
    ...group.map((a) => one({ of: "account", id: a.id }, nameOf(a), "The whole plan, from its statement"))
  ]
}

/** To a thousandth of a percent, as costs are. */
const exact = (share: number): number => Math.round(share * 1e5) / 1e5
export const setSplit = (h: Household, { id, name, of }: Pick<SplitToType, "id" | "name" | "of">, split: Split | undefined, on: Day): Dealing =>
  doing(h, { domain: "investments", command: { kind: "setSplit", of, id, split: split && { stocks: exact(split.stocks), bonds: exact(split.bonds) }, on } }, `${split ? "Changed" : "Removed"} the stocks and bonds of ${name}.`)
