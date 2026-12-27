import { Schema } from "effect"
import { CategoryId, Cents, Day, PartId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

/** Plans by month, "2026-12". */
const ByMonth = Schema.Record(Schema.String, Cents)

/** What a category is meant to take in a month. The ledger knows what it took. */
export const CategoryPlan = Schema.Struct({
  category: CategoryId,
  /** Its own plan now, without what's inside it. */
  monthly: Cents,
  /** The first month `monthly` holds for. Missing: every month. */
  since: opt(Schema.String),
  /** Earlier plans, by the month each began. "0000-00" is from the start. */
  history: opt(ByMonth),
  /** Plans for one month only. */
  only: opt(ByMonth),
  placement: opt(Schema.Literals(["fixed", "dayToDay", "setAside"])),
  placementSince: opt(Schema.String),
  /** Set-aside money builds up from here. */
  potStart: opt(Day),
  potOpening: opt(Cents)
})
export type CategoryPlan = typeof CategoryPlan.Type

export const AdjustmentTarget = Schema.Union([
  Schema.Struct({ kind: Schema.Literal("plan"), category: CategoryId }),
  Schema.Struct({ kind: Schema.Literal("pot"), category: CategoryId }),
  /** The month's day-to-day money as a whole. */
  Schema.Struct({ kind: Schema.Literal("room") })
])
export type AdjustmentTarget = typeof AdjustmentTarget.Type

/** `target` is a parameter only so a version 5 file can be read with the words it used. */
export const budgetBook = <T extends Schema.Constraint>(target: T) =>
  Schema.Struct({
    adjustments: Schema.Array(
      Schema.Struct({
        id: PartId,
        /** Shared by the parts of one act. */
        action: PartId,
        month: Day,
        target,
        amount: Cents
      })
    ),
    closed: Schema.Array(Schema.Struct({ month: Day, leftover: Cents, destination: Schema.String }))
  })
export const BudgetBook = budgetBook(AdjustmentTarget)

export const Budget = Schema.Struct({ plans: Schema.Array(CategoryPlan), book: opt(BudgetBook) })
export type Budget = typeof Budget.Type
