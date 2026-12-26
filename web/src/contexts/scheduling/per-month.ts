import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import { occurrences, type Schedule, timesAYear } from "./schedule.ts"
import type { ScheduledItem } from "./scheduled-item.ts"

/** How far a payment can be moved by a weekend and holidays. */
const furthestMove = 14

/** Whether anything is left of a schedule on a day, or yet to begin: its last payment isn't behind it. */
export const goesOn = (s: Schedule, today: Day, calendar: BusinessCalendar): boolean => {
  if (s.end.kind === "never") return true
  // By the day it's made on, which can be past the end when a weekend moves it, or long before when the next one doesn't fit.
  if (s.end.kind === "on") return occurrences(s, today, Days.addDays(s.end.day, furthestMove), calendar).length > 0
  // Those made already, by the day each is made on: moving off a weekend can take the first back past the start.
  return s.start > today || occurrences(s, Days.addDays(s.start, -furthestMove), Days.addDays(today, -1), calendar).length < s.end.count
}

/** It's begun and not over: what starts in twenty years is no part of a month now. */
export const isRunning = (item: Pick<ScheduledItem, "isActive" | "schedule">, today: Day, calendar: BusinessCalendar): boolean =>
  item.isActive && item.schedule.start <= today && goesOn(item.schedule, today, calendar)

/** About what payments of an amount come to a month. Nothing for a schedule that doesn't go on. */
export const perMonth = (s: Schedule, each: Cents): Cents => Money.rounded(each * (timesAYear(s) ?? 0) / 12)
