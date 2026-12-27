import { Match } from "effect"
import { type Day, Days } from "../../shared-kernel/index.ts"
import { lastDayOf, monthOf, nextMonth } from "./month.ts"

/** A month, a calendar year, or a run of days: what's looked back on. Both ends count. */
export interface Period {
  readonly kind: "month" | "year" | "days"
  readonly first: Day
  readonly last: Day
}

const january = (year: number): Day => Days.day(year, 1, 1)
export const monthWith = (day: Day): Period => ({ kind: "month", first: monthOf(day), last: lastDayOf(day) })
export const yearWith = (day: Day): Period => {
  const { year } = Days.civil(day)
  return { kind: "year", first: january(year), last: Days.day(year, 12, 31) }
}
/** From one date through another, in either order. */
export const daysFrom = (a: Day, b: Day): Period => ({ kind: "days", first: Days.earliest(a, b), last: Days.latest(a, b) })
export const lastDays = (n: number, end: Day): Period => daysFrom(Days.addDays(end, 1 - n), end)
export const yearToDate = (day: Day): Period => daysFrom(january(Days.civil(day).year), day)

export const lengthOf = ({ first, last }: Period): number => Days.daysBetween(first, last) + 1
export const isWithin = ({ first, last }: Period, day: Day): boolean => day >= first && day <= last

/** So many further on, or back. A run of days goes by its own length, so the one before ends the day before it begins. */
export const periodMoved = (p: Period, by: number): Period => Match.value(p.kind).pipe(
  Match.when("month", () => monthWith(nextMonth(p.first, by))),
  Match.when("year", () => yearWith(january(Days.civil(p.first).year + by))),
  Match.when("days", () => daysFrom(Days.addDays(p.first, by * lengthOf(p)), Days.addDays(p.last, by * lengthOf(p)))),
  Match.exhaustive
)

/** The same month or dates a year before. A run is as long, from the same date: February 29 becomes the 28th. */
const yearBefore = (p: Period): Period => {
  if (p.kind !== "days") return periodMoved(p, p.kind === "month" ? -12 : -1)
  const { day, month, year } = Days.civil(p.first), first = Days.clampedDay(year - 1, month, day)
  return daysFrom(first, Days.addDays(first, lengthOf(p) - 1))
}

/** What a period is set against. */
export type Against = "before" | "yearBefore" | "nothing"
export const comparedWith = (p: Period, against: Against): Period | undefined => Match.value(against).pipe(
  Match.when("before", () => periodMoved(p, -1)), Match.when("yearBefore", () => (p.kind === "year" ? undefined : yearBefore(p))), Match.when("nothing", () => undefined), Match.exhaustive
)
