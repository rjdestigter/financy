import type { AccountId, CategoryId, Cents, Day } from "../../shared-kernel/index.ts"

/** A part of a payment, as far as a budget counts it. */
export interface CountedPart {
  /** What it's part of: all the parts of one payment share this. */
  readonly payment: string
  readonly day: Day
  /** Money out. Below zero is money in. */
  readonly out: Cents
  readonly category: CategoryId | undefined
  /** Made for a bill or another payment that's scheduled at least once a month. */
  readonly isRegular: boolean
  /** On a card or a loan, where money in is a payment or a refund and never pay. */
  readonly isOnDebt?: boolean
}

/** Money a scheduled transfer moves into savings or an investment. It's set aside: neither income nor spending. */
export interface SavingsMove {
  readonly payment: string
  readonly name: string
  readonly day: Day
  readonly amount: Cents
  readonly to: AccountId | undefined
}

/** What counts in a month: what's recorded, or what's still to come. */
export interface Counted {
  readonly parts: ReadonlyArray<CountedPart>
  readonly savings: ReadonlyArray<SavingsMove>
}
export const nothingCounted: Counted = { parts: [], savings: [] }
