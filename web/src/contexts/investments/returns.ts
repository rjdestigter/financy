import { type Cents, type Day, Money } from "../../shared-kernel/index.ts"
import type { HistoryPoint } from "./link.ts"

/* How invested money did, from what it was worth and what had been put in, week by week. */

/** What the fees, a young account's year and "12 months" count over. */
export const reportYear = 365

export interface PeriodReturn {
  readonly from: Day
  readonly to: Day
  /** Not counting money put in or taken out. */
  readonly gain: Cents
  /** What the person's money earned: it counts when money went in. Missing when nothing was in to grow. */
  readonly rate: number | undefined
  /** What the investments did, whenever money went in. Missing when the weeks can't say. */
  readonly timeWeighted: number | undefined
}

export const inOrder = (points: ReadonlyArray<HistoryPoint>): ReadonlyArray<HistoryPoint> => points.toSorted((a, b) => a.date - b.date)

/** Growth between two points, against what there was plus half of what went in on the way: simple Dietz. */
export const growthBetween = (start: HistoryPoint, end: HistoryPoint): { readonly gain: Cents; readonly rate: number | undefined } => {
  const flows = Money.subtract(end.netDeposits, start.netDeposits), gain = Money.subtract(Money.subtract(end.value, start.value), flows), base = start.value + flows / 2
  return { gain, rate: base > 0 ? gain / base : undefined }
}

/**
 * Each week's growth on the week before, one after the other. An empty week changes nothing. One that can't be told makes
 * the whole unknown: with nothing in to grow from, or with more lost than there was.
 */
export const timeWeighted = (points: ReadonlyArray<HistoryPoint>): number | undefined => {
  const weeks = inOrder(points), steps = weeks.slice(1).flatMap((end, i) => (weeks[i]!.value === 0 && end.value === 0 ? [] : [growthBetween(weeks[i]!, end).rate]))
  if (steps.length === 0 || steps.some((r) => r === undefined || 1 + r < 0)) return undefined
  return steps.reduce<number>((so, r) => so * (1 + (r ?? 0)), 1) - 1
}

/** From the last point by the first day, or the first one after it, to the last by the end. Never made into a yearly rate. */
export const returnOver = (points: ReadonlyArray<HistoryPoint>, from: Day, to: Day): PeriodReturn | undefined => {
  const weeks = inOrder(points), end = weeks.findLast((p) => p.date <= to), start = weeks.findLast((p) => p.date <= from) ?? weeks.find((p) => p.date >= from)
  if (!start || !end || start.date >= end.date) return undefined
  return { from: start.date, to: end.date, ...growthBetween(start, end), timeWeighted: timeWeighted(weeks.filter((p) => p.date >= start.date && p.date <= end.date)) }
}

/** What went in since a day, less what was taken out. Everything, for an account that began later. Undefined when nothing is known of it. */
export const goneInSince = (points: ReadonlyArray<HistoryPoint>, from: Day): Cents | undefined => {
  const weeks = inOrder(points), last = weeks.at(-1)
  return last && Money.subtract(last.netDeposits, weeks.findLast((p) => p.date <= from)?.netDeposits ?? Money.zero)
}

/** Several accounts as one: on each day any has a point, every one counts as it last was. */
export const addedUp = (histories: ReadonlyArray<ReadonlyArray<HistoryPoint>>): ReadonlyArray<HistoryPoint> => {
  const each = histories.map(inOrder), days = [...new Set(each.flatMap((h) => h.map((p) => p.date)))].toSorted((a, b) => a - b)
  return days.map((date) => {
    const then = each.flatMap((h) => h.findLast((p) => p.date <= date) ?? [])
    return { date, value: Money.sum(then.map((p) => p.value)), netDeposits: Money.sum(then.map((p) => p.netDeposits)) }
  })
}
