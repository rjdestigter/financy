import type { AccountId, CategoryId, Cents, Day, PartId, ScheduledItemId } from "../../shared-kernel/index.ts"
import type { CardPaymentKey } from "../ledger/index.ts"
import type { MortgageSplit } from "../mortgage/index.ts"
import type { Person } from "../retirement/index.ts"

/** What makes the forecast expect something. */
export type Source =
  | { readonly kind: "scheduled"; readonly item: ScheduledItemId }
  | { readonly kind: "mortgagePayment" }
  | { readonly kind: "mortgageExtra"; readonly plan: ScheduledItemId }
  | { readonly kind: "cardPayment"; readonly card: AccountId }
  /** Interest on savings, growth on an investment, or a change in what something's worth. */
  | { readonly kind: "growth"; readonly account: AccountId }
  /** Tax the bank keeps from a withdrawal: which one, by its id. */
  | { readonly kind: "taxHeldBack"; readonly from: string }
  /** Goes into another account with a scheduled payment, on its day: what comes off a pay for an RRSP. */
  | { readonly kind: "alongside"; readonly item: ScheduledItemId }
  /** What the budget plans to spend day to day. */
  | { readonly kind: "budget" }
  | OfThePlan

/** What the retirement plan brings by itself, that nobody scheduled. */
export type OfThePlan =
  /** GIS, and what a province adds to it, are the supplements. */
  | { readonly kind: "cpp" | "oas" | "gis" | "supplement"; readonly who: Person }
  | { readonly kind: "planIncome"; readonly income: PartId; readonly who: Person; readonly isTaxable: boolean; readonly isPension: boolean }
  /** What has to come out of a RRIF or the like. */
  | { readonly kind: "minimum" }
  | { readonly kind: "yearsTax"; readonly year: number }
  /** The home's value leaves its account, and what's left of it arrives in another. */
  | { readonly kind: "homeSold" }
  | { readonly kind: "homeProceeds" }
  | { readonly kind: "rent" }

const ofThePlan: ReadonlySet<Source["kind"]> = new Set<OfThePlan["kind"]>([
  "cpp", "oas", "gis", "supplement", "planIncome", "minimum", "yearsTax", "homeSold", "homeProceeds", "rent"
])
export const isOfThePlan = (source: Source): source is OfThePlan => ofThePlan.has(source.kind)

/** The days a card payment can go on, and what sets them. */
export interface CardPaymentSlot {
  readonly key: CardPaymentKey
  /** The day it's paid with no move. */
  readonly planned: Day
  readonly earliest: Day
  readonly latest: Day
  readonly earliestIs: "charge" | "close" | "previousPayment"
  readonly latestIs: "due" | "nextStatement" | "nextPayment"
}

/** One line of what a payment is for, such as the delivery on a power bill. Below zero for a credit. */
export interface Charge {
  readonly name: string
  readonly amount: Cents
  readonly category?: CategoryId | undefined
  readonly quantity?: number | undefined
  readonly unit?: string | undefined
  readonly billLine?: PartId | undefined
}

/** One movement of money the forecast expects. */
export interface ForecastItem {
  readonly id: string
  /** The day it's counted on: today when it's late. */
  readonly day: Day
  /** The date its schedule gives, which it's known by. */
  readonly nominal: Day
  readonly name: string
  readonly detail: string
  readonly account: AccountId
  /** Signed for `account`. */
  readonly amount: Cents
  readonly to?: AccountId | undefined
  readonly category?: CategoryId | undefined
  readonly source: Source
  readonly isEstimate: boolean
  readonly isTransfer: boolean
  readonly isLate: boolean
  /** The day a late one should have gone, off weekends and holidays. A late card payment's is its nominal date. */
  readonly lateSince?: Day | undefined
  /** The balance of the account it leaves has it already, so all that's to come is its arrival in the other. */
  readonly hasLeft?: boolean | undefined
  /** Why it isn't on its nominal date. */
  readonly movedReason?: string | undefined
  /** When it was moved by hand: the day it was due before, and the one picked. */
  readonly moved?: { readonly planned: Day; readonly to: Day } | undefined
  /** What a mortgage payment is made of. */
  readonly split?: MortgageSplit | undefined
  /** What a bill is made of, by the one that came or by what it's likely to be. */
  readonly charges?: ReadonlyArray<Charge> | undefined
  readonly slot?: CardPaymentSlot | undefined
}

/** The forecast's order: by day, money in first, then by name. */
export const inForecastOrder = (a: ForecastItem, b: ForecastItem): number =>
  a.day - b.day || Number(a.amount <= 0) - Number(b.amount <= 0) || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0)

/** "Final payment · What's left in Savings", without the parts there's nothing to say about. */
export const joined = (...parts: ReadonlyArray<string | undefined>): string => parts.filter((p) => p).join(" · ")
