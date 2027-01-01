import { type Cents, Money } from "../../shared-kernel/index.ts"
import { isGroup, isInvested, isManaged, isSavings, isTaxed } from "./accounts.ts"
import { isHeldRead } from "./costs.ts"
import { holdingsOf, kindOf } from "./holdings.ts"
import type { HeldAccount, Holding, TradeLimits, WealthsimpleLink } from "./link.ts"

/*
 * What a trade someone has in mind would do, against the limits they set for themselves. It says what goes against it and what isn't
 * known, and never that it's a good one.
 */

export const thingKinds = ["fund", "company", "crypto", "option", "other"] as const
export type ThingKind = (typeof thingKinds)[number]
/** What can be kept off the table altogether. */
export const avoidable = ["company", "crypto", "option"] as const satisfies ReadonlyArray<ThingKind>
export type Avoidable = (typeof avoidable)[number]

/** What would be bought or sold. The same thing can be held in more than one account, and on two exchanges. */
export interface Thing {
  /** As it trades: "SHOP". */
  readonly symbol: string
  readonly kind: ThingKind
  readonly currency: string
  /** Of something that's held: two companies can have one symbol, each in its own country. */
  readonly name?: string
}

export interface Trade {
  readonly way: "buy" | "sell"
  readonly thing: Thing
  readonly amount: Cents
  /** The account at Wealthsimple it's in. */
  readonly account: HeldAccount
  /** What it's bought with isn't invested there yet, also when it's in savings there, so there's more after it. */
  readonly isNewMoney: boolean
}

const symbolOf = (symbol: string): string => symbol.trim().toUpperCase().replace(/\.(TO|V|NE)$/, "")
export const thingKindOf = (h: Pick<Holding, "securityType">): ThingKind => {
  const kind = kindOf(h)
  return kind === "Funds (ETFs)" ? "fund" : kind === "Stocks" ? "company" : kind === "Crypto" ? "crypto" : kind === "Options" ? "option" : "other"
}
export const thingOf = ({ currency, name, securityType, symbol }: Holding): Thing => ({ symbol, currency, name, kind: thingKindOf({ securityType }) })

/** Exchanges write one company's name in more than one way: "Shopify Inc", "Shopify Inc. Class A". */
const firstWord = (name = ""): string => name.trim().toUpperCase().split(/[^\p{L}\p{N}&]+/u).find((w) => w !== "" && w !== "THE") ?? ""
export const isSameName = (a: string | undefined, b: string): boolean => firstWord(a) === "" || firstWord(b) === "" || firstWord(a) === firstWord(b)
const isSame = (thing: Thing) => (h: Holding): boolean => symbolOf(h.symbol) === symbolOf(thing.symbol) && thingKindOf(h) === thing.kind && isSameName(thing.name, h.name)
/** What's held with a symbol, so that what's typed isn't taken for something new. Each company once for each currency it's held in: two can have one symbol. */
export const heldNamed = (link: WealthsimpleLink, symbol: string): ReadonlyArray<Holding> =>
  (link.holdings ?? []).filter((h) => h.value > 0 && symbolOf(h.symbol) === symbolOf(symbol)).filter((h, i, all) => all.findIndex((x) => x.currency === h.currency && isSame(thingOf(h))(x)) === i)

/** Where someone picks what to buy and sell themselves. */
export const isTradedIn = (a: HeldAccount): boolean => isInvested(a) && !isSavings(a.type) && !isManaged(a) && !isGroup(a) && !a.status.toLowerCase().includes("closed")
export const tradedIn = ({ accounts }: WealthsimpleLink): ReadonlyArray<HeldAccount> => accounts.filter(isTradedIn).toSorted((a, b) => (b.value ?? 0) - (a.value ?? 0))

const worthOf = (held: ReadonlyArray<Holding>): Cents => Money.sum(held.map((h) => h.value))

/** What's in an account that isn't in a holding. Undefined while what it's worth or what it holds isn't known. */
export const uninvestedIn = (link: WealthsimpleLink, account: HeldAccount): Cents | undefined =>
  account.value === undefined || !isHeldRead(link) ? undefined : Money.cents(Math.max(0, Money.subtract(account.value, worthOf((link.holdings ?? []).filter((h) => h.accountID === account.id)))))

/** All that's in accounts for investing. Savings aren't, and would make each share look smaller. */
const investedIn = (link: WealthsimpleLink): number => holdingsOf(link).total - Money.sum(link.accounts.filter((a) => isInvested(a) && isSavings(a.type)).map((a) => a.value ?? Money.zero))

/** How much of everything would be in it, before and after. */
export interface ShareAfter { readonly before: number; readonly after: number; readonly most: number | undefined; readonly isOver: boolean }

/** A fund is many things, so it has no share to keep to. Undefined for one, and while what's held isn't all known. */
export const shareAfter = (link: WealthsimpleLink, { amount, isNewMoney, thing, way }: Trade, { mostInOne }: TradeLimits = {}): ShareAfter | undefined => {
  if (thing.kind === "fund" || !isHeldRead(link) || link.accounts.some((a) => isInvested(a) && !isSavings(a.type) && a.value === undefined)) return undefined
  const total = investedIn(link), has = worthOf((link.holdings ?? []).filter(isSame(thing)))
  const then = way === "buy" ? has + amount : Math.max(0, has - amount), fee = exchangeCost({ amount, thing }) ?? 0
  // New money has its fee on top. Any other comes out of what's there.
  const all = way === "buy" && isNewMoney ? total + amount : total - fee
  if (all <= 0) return undefined
  const after = then / all
  return { before: total > 0 ? has / total : 0, after, most: mostInOne, isOver: way === "buy" && mostInOne !== undefined && after > mostInOne + 1e-9 }
}

export const isAvoided = ({ thing, way }: Pick<Trade, "thing" | "way">, { wontBuy = [] }: TradeLimits = {}): boolean => way === "buy" && wontBuy.some((k) => k === thing.kind)

/** What's held of it in the account that would sell it. Undefined while that isn't known. */
export const heldThere = (link: WealthsimpleLink, { account, thing }: Pick<Trade, "account" | "thing">): Cents | undefined =>
  isHeldRead(link) ? worthOf((link.holdings ?? []).filter((h) => h.accountID === account.id && isSame(thing)(h))) : undefined

/** An account that what's gained and lost in counts for tax. */
const countsForTax = (a: HeldAccount): boolean => isTaxed(a) && !isSavings(a.type)
export const hasTaxedInvesting = ({ accounts }: WealthsimpleLink): boolean => accounts.some(countsForTax)

/**
 * About how much of a sale is gain, below zero for a loss: "sheltered" where that isn't taxed. What was paid is averaged over every taxed
 * account, as CRA has it. Undefined when it isn't known for all of it. "otherMoney" when some of it is priced in other dollars: tax goes by
 * the rate on the day it was bought, and the sync only has today's. "shared" when some of it is in a joint account: each owner has their own share of what was paid, and the sync
 * doesn't say whose is what.
 */
export const gainOnSale = (link: WealthsimpleLink, { account, amount, thing }: Pick<Trade, "account" | "amount" | "thing">): Cents | "sheltered" | "otherMoney" | "shared" | undefined => {
  if (!countsForTax(account)) return "sheltered"
  const counted = link.accounts.filter(countsForTax), taxed = new Set(counted.map((a) => a.id)), held = (link.holdings ?? []).filter((h) => taxed.has(h.accountID) && isSame(thing)(h)), worth = worthOf(held)
  const paid = held.flatMap((h) => h.bookValue ?? [])
  if (!isHeldRead(link)) return undefined
  if (counted.some((a) => a.type.includes("JOINT") && held.some((h) => h.accountID === a.id))) return "shared"
  if (held.some((h) => h.currency !== "CAD")) return "otherMoney"
  return worth <= 0 || paid.length !== held.length ? undefined : Money.cents(Math.round(amount * (1 - Money.sum(paid) / worth)))
}

/** What Wealthsimple takes to change dollars, each way, in an account that holds Canadian ones (January 2027). */
export const exchangeRate = 0.015
export const exchangeCost = ({ amount, thing }: Pick<Trade, "amount" | "thing">): Cents | undefined => (thing.currency === "CAD" ? undefined : Money.cents(Math.round(amount * exchangeRate)))
