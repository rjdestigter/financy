import { type Day, Days } from "../shared-kernel/index.ts"

/** "Today", "Tomorrow", "Yesterday", else "Mon Dec 14". */
export const relativeDay = (d: Day, today: Day): string =>
  d === today ? "Today" : d === today + 1 ? "Tomorrow" : d === today - 1 ? "Yesterday" : Days.shortDate(d)

/** Inside a sentence: "today", "tomorrow", "on Wed Dec 9". */
export const relativeDayInline = (d: Day, today: Day): string =>
  Math.abs(d - today) <= 1 ? relativeDay(d, today).toLowerCase() : `on ${Days.shortDate(d)}`
