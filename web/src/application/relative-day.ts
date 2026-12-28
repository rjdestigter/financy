import { type Day, Days, type Moment } from "../shared-kernel/index.ts"

/** "Today", "Tomorrow", "Yesterday", else "Mon Dec 14". */
export const relativeDay = (d: Day, today: Day): string =>
  d === today ? "Today" : d === today + 1 ? "Tomorrow" : d === today - 1 ? "Yesterday" : Days.shortDate(d)

/** Over what's behind: "Today", "Yesterday", "Dec 24", or "Dec 24, 2025" in another year. */
export const dayName = (day: Day, today: Day): string =>
  day === today ? "Today" : day === today - 1 ? "Yesterday" : Days.civil(day).year === Days.civil(today).year ? Days.monthDay(day) : Days.mediumDate(day)

/** Inside a sentence: "today", "tomorrow", "on Wed Dec 9". */
export const relativeDayInline = (d: Day, today: Day): string =>
  Math.abs(d - today) <= 1 ? relativeDay(d, today).toLowerCase() : `on ${Days.shortDate(d)}`

const spans = [[60, "minute"], [3600, "hour"], [86_400, "day"], [604_800, "week"], [2_629_800, "month"], [31_557_600, "year"]] as const
const inWords = new Intl.RelativeTimeFormat("en")
/** "2 hours ago", or "just now". */
export const howLongAgo = (then: Moment, now: Moment): string => {
  const seconds = Math.max(0, now - then), span = spans.findLast(([size]) => seconds >= size)
  return span ? inWords.format(-Math.floor(seconds / span[0]), span[1]) : "just now"
}
