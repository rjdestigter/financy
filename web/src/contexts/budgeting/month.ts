import { type Day, Days } from "../../shared-kernel/index.ts"

/** A month is known by its first day, and in the plans by "2026-12". */
export const monthOf = (day: Day): Day => {
  const { month, year } = Days.civil(day)
  return Days.day(year, month, 1)
}
export const monthKey = (day: Day): string => Days.toIso(day).slice(0, 7)
export const nextMonth = (month: Day, by = 1): Day => Days.addMonths(monthOf(month), by)
export const lastDayOf = (month: Day): Day => Days.addDays(nextMonth(month), -1)
export const daysIn = (month: Day): number => nextMonth(month) - monthOf(month)
export const monthsBetween = (a: Day, b: Day): number => {
  const from = Days.civil(a), to = Days.civil(b)
  return (to.year - from.year) * 12 + to.month - from.month
}
