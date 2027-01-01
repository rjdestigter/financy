import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { type BudgetMonth, isUnclear } from "./month-budget.ts"
import { daysIn, lastDayOf } from "./month.ts"
import { planRows } from "./rows.ts"

export type PaceStatus =
  | { readonly kind: "finished" }
  /** Bills and what's set aside take everything that comes in. */
  | { readonly kind: "nothingToSpend" }
  | { readonly kind: "over" }
  /** Money in without a category could be enough, so it can't be told yet. */
  | { readonly kind: "unclear" }
  /** The month is still to come. */
  | { readonly kind: "ahead" }
  | { readonly kind: "fast"; readonly mostly: string | undefined }
  | { readonly kind: "slow" }
  | { readonly kind: "onPace" }

/** How day-to-day spending goes against the month. */
export interface Pace {
  readonly status: PaceStatus
  /** Where it would be by the end of today if it went evenly. */
  readonly expected: Cents
  /** Of the month, today's included. */
  readonly daysLeft: number
  /** Of the month: none before it, and all of them after. */
  readonly daysGone: number
  /** What's left, a week at a time. */
  readonly perWeek: Cents
}

/** Within this much of an even pace is on pace. */
const leastSlack = 2500
const slackPercent = 3

const whole = (n: number): Cents => Money.cents(Math.trunc(n))

export const pace = (b: BudgetMonth, today: Day): Pace => {
  const { left, spent, yoursToSpend } = b, days = daysIn(b.month), isOver = today > lastDayOf(b.month)
  const daysGone = today < b.month ? 0 : isOver ? days : Days.civil(today).day, daysLeft = days - Math.max(daysGone, 1) + 1
  const expected = yoursToSpend > 0 ? whole(yoursToSpend * daysGone / days) : Money.zero, slack = Math.max(Math.trunc(yoursToSpend * slackPercent / 100), leastSlack)
  const furthest = (): string | undefined => {
    const past = planRows(b).map((r) => ({ name: r.node.category.name, by: r.spent - Math.trunc(r.planned * daysGone / days) }))
    const worst = past.reduce<(typeof past)[number] | undefined>((so, p) => (so === undefined || p.by > so.by ? p : so), undefined)
    return worst && worst.by > 0 ? worst.name : undefined
  }
  const status: PaceStatus = isUnclear(b) ? { kind: "unclear" }
    : isOver ? { kind: "finished" }
    : yoursToSpend <= 0 && spent === 0 ? { kind: "nothingToSpend" }
    : left < 0 ? { kind: "over" }
    : daysGone === 0 ? { kind: "ahead" }
    : spent > expected + slack ? { kind: "fast", mostly: furthest() }
    : spent < expected - slack ? { kind: "slow" }
    : { kind: "onPace" }
  return { status, expected, daysLeft, daysGone, perWeek: isOver ? Money.zero : whole(Math.max(left, 0) * 7 / daysLeft) }
}
