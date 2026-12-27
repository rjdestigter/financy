import { type Cents, type Day, Money, type PartId } from "../../shared-kernel/index.ts"
import type { AdjustmentTarget, Budget, BudgetBook } from "./budget.ts"
import { monthOf, nextMonth } from "./month.ts"

type Book = typeof BudgetBook.Type
export type Adjustment = Book["adjustments"][number]
export type Closing = Book["closed"][number]
const empty: Book = { adjustments: [], closed: [] }

export const bookOf = ({ book }: Budget): Book => book ?? empty

export const isSameTarget = (a: AdjustmentTarget, b: AdjustmentTarget): boolean =>
  a.kind === b.kind && (a.kind === "room" || b.kind === "room" || a.category === b.category)

/** The month's day-to-day money as a whole. */
export const room: AdjustmentTarget = { kind: "room" }

/** Everything the budget book moved into a plan, a pot or a month's money, or out of it. */
export const movedInto = (budget: Budget, target: AdjustmentTarget, month: Day): Cents => {
  const first = monthOf(month)
  return Money.sum(bookOf(budget).adjustments.flatMap((a) => (a.month === first && isSameTarget(a.target, target) ? [a.amount] : [])))
}

/** Whether two books come to the same, however it was moved. */
export const hasSameTotals = (a: Budget, b: Budget): boolean => {
  const totals = ({ adjustments, closed }: Book) => {
    const byTarget = Map.groupBy(adjustments, ({ month, target }) => [month, target.kind, target.kind === "room" ? "" : target.category].join())
    const sums = [...byTarget].flatMap(([at, all]) => { const sum = Money.sum(all.map((x) => x.amount)); return sum === 0 ? [] : [`${at}:${sum}`] })
    return JSON.stringify([sums.toSorted(), closed])
  }
  return totals(bookOf(a)) === totals(bookOf(b))
}

/**
 * The make-ups: what a plan set over covering added, so that its month shows the amount that was typed. They're the only ones
 * made alone, since covering and closing always make at least two.
 */
export const makeUps = ({ adjustments }: Book): ReadonlySet<PartId> =>
  new Set([...Map.groupBy(adjustments, (a) => a.action).values()].flatMap((made) => (made.length === 1 ? [made[0]!.id] : [])))

export const closing = (budget: Budget, month: Day): Closing | undefined => bookOf(budget).closed.find((c) => c.month === monthOf(month))
export const isClosed = (budget: Budget, month: Day): boolean => closing(budget, month) !== undefined

/** The first month after one that isn't closed: what moves on from a closed month has to reach money that can be spent. */
export const firstOpenMonth = (budget: Budget, after: Day): Day => {
  const next = nextMonth(after)
  return isClosed(budget, next) ? firstOpenMonth(budget, next) : next
}

/** Without a book that says nothing. */
export const withBook = ({ book: _, ...budget }: Budget, book: Book): Budget =>
  book.adjustments.length === 0 && book.closed.length === 0 ? budget : { ...budget, book }
