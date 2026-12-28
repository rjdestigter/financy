import { type Cents, Money } from "../../shared-kernel/index.ts"
import { isInvested, isSavings } from "./accounts.ts"
import { type AccountCost, isHeldRead, isUnreadIn } from "./costs.ts"
import { type Holdings, kindOf } from "./holdings.ts"
import type { HeldAccount, Holding, TypedSplit, WealthsimpleLink } from "./link.ts"
import { isListed } from "./performance.ts"

/*
 * What the investments are made of, looking inside the funds: stocks, bonds, and the rest. The sync doesn't say it. What the big
 * all-in-one funds aim for is known here, and the rest is typed. What isn't known is never taken for one or the other.
 */

/** Shares of the whole. What's in neither is cash, or something else, such as gold. */
export type Split = Pick<TypedSplit, "stocks" | "bonds">
/** What a split is of: a fund, wherever it's held, or an account as one, when what's in it isn't listed. */
export type SplitOf = Pick<TypedSplit, "of" | "id">

const aims = (stocks: number, bonds: number): Split => ({ stocks, bonds })
/** What each says it aims for, on its maker's own pages (December 2026). They bring themselves back to it, so it doesn't go stale as a day's figures would. */
const allInOnes: Readonly<Record<string, Split>> = {
  VCIP: aims(0.2, 0.8), VCNS: aims(0.4, 0.6), VBAL: aims(0.6, 0.4), VGRO: aims(0.8, 0.2), VEQT: aims(1, 0),
  XINC: aims(0.2, 0.8), XCNS: aims(0.4, 0.6), XBAL: aims(0.6, 0.4), XGRO: aims(0.8, 0.2), XEQT: aims(1, 0)
}
type Named = Pick<Holding, "currency" | "securityType" | "symbol">
/** Only as they trade in Canada: elsewhere the same letters can be another thing. */
export const aimOf = (h: Named): Split | undefined => (h.currency === "CAD" ? allInOnes[h.symbol.toUpperCase().replace(/\.TO$/, "")] : undefined)
export const typedSplit = (splits: ReadonlyArray<TypedSplit>, { id, of }: SplitOf): TypedSplit | undefined => splits.find((s) => s.of === of && s.id === id)

/** What a kind is by itself. Funds, and kinds that aren't known here, could be anything. */
const byKind: Readonly<Record<string, Split>> = { Stocks: aims(1, 0), Bonds: aims(0, 1), Crypto: aims(0, 0), Options: aims(0, 0) }
/** It has a split to type: its kind doesn't say what it is, or it's a fund, whatever kind it came in as. */
export const hasSplitToType = (h: Named): boolean => byKind[kindOf(h)] === undefined || aimOf(h) !== undefined
/** Planners have no growth to go by for these. */
const isUncharted = (h: Named): boolean => ["Crypto", "Options"].includes(kindOf(h))

/** Amounts, not rounded to the cent: they're only for shares. */
export interface MadeOf {
  readonly stocks: number
  readonly bonds: number
  /** Cash, and what's neither. */
  readonly other: number
  readonly unknown: number
}
const nothing: MadeOf = { stocks: 0, bonds: 0, other: 0, unknown: 0 }
const plus = (a: MadeOf, b: MadeOf): MadeOf => ({ stocks: a.stocks + b.stocks, bonds: a.bonds + b.bonds, other: a.other + b.other, unknown: a.unknown + b.unknown })
const times = (m: MadeOf, by: number): MadeOf => ({ stocks: m.stocks * by, bonds: m.bonds * by, other: m.other * by, unknown: m.unknown * by })
const splitUp = (value: number, split: Split | undefined): MadeOf =>
  split ? { ...nothing, stocks: value * split.stocks, bonds: value * split.bonds, other: value * Math.max(0, 1 - split.stocks - split.bonds) } : { ...nothing, unknown: value }

export interface AccountMadeOf {
  readonly account: HeldAccount
  readonly worth: Cents
  readonly made: MadeOf
  /** What it holds whose split isn't known. */
  readonly untyped: ReadonlyArray<SplitOf>
  /** Its holdings haven't come in, or are from before what it's worth now, so not all of what's in it is known. */
  readonly isUnread: boolean
  readonly isUncharted: boolean
}
export interface AllMadeOf { /** The largest account first. */ readonly each: ReadonlyArray<AccountMadeOf>; readonly worth: Cents; readonly made: MadeOf }

/** Without savings accounts: that money isn't invested. */
export const madeOf = (link: WealthsimpleLink, { group, managed }: Pick<Holdings, "group" | "managed">, splits: ReadonlyArray<TypedSplit>): AllMadeOf => {
  const heldIn = Map.groupBy(link.holdings ?? [], (h) => h.accountID), asOne = new Set([...managed, ...group].map((a) => a.id)), isUnread = isUnreadIn(link), isRead = isHeldRead(link)
  const each = link.accounts.flatMap((account): ReadonlyArray<AccountMadeOf> => {
    const worth = account.value ?? Money.zero, held = (heldIn.get(account.id) ?? []).filter((h) => h.value > 0)
    if (!isInvested(account) || isSavings(account.type) || !isListed({ value: worth })) return []
    if (asOne.has(account.id)) {
      const of: SplitOf = { of: "account", id: account.id }, split = typedSplit(splits, of)
      return [{ account, worth, made: splitUp(worth, split), untyped: split ? [] : [of], isUnread: false, isUncharted: false }]
    }
    if (isUnread(account)) return [{ account, worth, made: splitUp(worth, undefined), untyped: [], isUnread: true, isUncharted: false }]
    const parts = held.map((h) => { const of: SplitOf = { of: "security", id: h.securityID }; return { of, value: h.value, split: typedSplit(splits, of) ?? aimOf(h) ?? byKind[kindOf(h)] } })
    const inThem = parts.reduce((so, p) => so + p.value, 0), all = parts.map((p) => splitUp(p.value, p.split)).reduce(plus, nothing)
    // Holdings from before the last sync don't say where the difference went: it may have been invested since, or sold.
    const isOld = !isRead && Math.abs(worth - inThem) > 1, unknown = isOld ? Math.min(worth, Math.abs(worth - inThem)) : 0
    const made = isOld ? plus(times(all, inThem > 0 ? (worth - unknown) / inThem : 0), { ...nothing, unknown }) : plus(all, { ...nothing, other: Math.max(0, worth - inThem) })
    return [{
      account, worth, made, untyped: parts.filter((p) => !p.split).map((p) => p.of), isUnread: isOld, isUncharted: held.some(isUncharted)
    }]
  }).toSorted((a, b) => b.worth - a.worth)
  return { each, worth: Money.sum(each.map((a) => a.worth)), made: each.map((a) => a.made).reduce(plus, nothing) }
}

const allOf = (m: MadeOf): number => m.stocks + m.bonds + m.other + m.unknown
export const isAtLeastMadeOf = (m: MadeOf): boolean => m.unknown > 0
/** Shares of all of it. Undefined when nothing of it is known. */
export const sharesOf = (m: MadeOf): Omit<MadeOf, "unknown"> | undefined => {
  const all = allOf(m)
  return all <= 0 || m.unknown >= all ? undefined : { stocks: m.stocks / all, bonds: m.bonds / all, other: m.other / all }
}

/** What financial planners in Canada are told to have money grow by a year, before costs: the Projection Assumption Guidelines. New ones come each April. They have stocks by region, from 6.3% to 7.5%: this is the one for the US, in between. */
export const guideline = { year: 2026, stocks: 0.064, bonds: 0.032, cash: 0.024 } as const

export interface GuidelineGrowth { readonly rate: number; /** Not all of its costs are known, so it's at most this. */ readonly isAtMost: boolean }
/** The guideline for what an account is made of, less what it costs. Undefined while part of what's in it isn't known, or has no guideline. */
export const guidelineFor = ({ isUncharted: hasNone, made }: Pick<AccountMadeOf, "isUncharted" | "made">, cost: Pick<AccountCost, "isAtLeast" | "rate"> | undefined): GuidelineGrowth | undefined => {
  const shares = sharesOf(made)
  if (!shares || hasNone || isAtLeastMadeOf(made)) return undefined
  return { rate: shares.stocks * guideline.stocks + shares.bonds * guideline.bonds + shares.other * guideline.cash - (cost?.rate ?? 0), isAtMost: cost?.isAtLeast ?? false }
}
