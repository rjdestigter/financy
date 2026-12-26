import type { RegularItem } from "../../contexts/regularity/index.ts"
import { monthDayLabel, ordinal, type Recurrence } from "../../contexts/scheduling/index.ts"
import { type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { FirstForecast } from "./first-forecast.ts"
import { enoughDays } from "./next-steps.ts"

/* What setting up says about what it found. */

const count = (n: number, one: string): string => `${n} ${one}${n === 1 ? "" : "s"}`

/** "Every second Friday", "15th of the month". */
export const whenItRepeats = (r: Recurrence): string => {
  switch (r.kind) {
    case "weekly": {
      const [weekday] = Days.longDate(r.anchor).split(",")
      return r.weeks === 1 ? `Every ${weekday}` : r.weeks === 2 ? `Every second ${weekday}` : `Every ${r.weeks} weeks on ${weekday}`
    }
    case "monthly": return r.on.kind === "day" ? `${ordinal(r.on.day)} of the month` : r.on.kind === "last" ? "Last day of the month" : "Last business day of the month"
    case "twiceMonthly": return `The ${monthDayLabel(r.first)} and the ${monthDayLabel(r.second)}${r.second.kind === "day" ? " of the month" : ""}`
    case "yearly": return `Once a year, ${Days.monthNames[r.month - 1]} ${r.on.kind === "day" ? r.on.day : monthDayLabel(r.on)}`
    case "everyMonths": return `Every ${r.months} months on the ${ordinal(Days.civil(r.anchor).day)}`
    case "once": return `Once, ${Days.mediumDate(r.on)}`
    case "dates": return `On ${count(r.on.length, "date")}`
  }
}
export const howItsKnown = (item: RegularItem): string => [whenItRepeats(item.schedule.recurrence), `seen ${item.rows.length} times${item.varies ? ", amount varies" : ""}`].join(" · ")
export const whatItComesTo = ({ amount, flow, varies }: RegularItem): string =>
  varies ? `about ${Money.formatMoney(amount, { decimals: false })}` : `${flow.kind === "income" ? "+" : ""}${Money.formatMoney(amount)}`

/** "6 months", "2½ months", "3 weeks". */
const span = (from: Day, to: Day): string => {
  const days = to - from + 1
  if (days < 45) return count(Math.max(1, Math.round(days / 7)), "week")
  const halves = Math.round((days / 30.44) * 2)
  return halves % 2 === 0 ? count(halves / 2, "month") : `${Math.trunc(halves / 2)}½ months`
}
/** "6 months, Jun 1 to Dec 4". */
export const daysCoveredBy = (from: Day | undefined, to: Day | undefined): string => {
  if (from === undefined || to === undefined) return "No transactions"
  const say = Days.civil(from).year === Days.civil(to).year ? (d: Day) => `${Days.monthNames[Days.civil(d).month - 1]} ${Days.civil(d).day}` : Days.mediumDate
  return from === to ? say(from) : `${span(from, to)}, ${say(from)} to ${say(to)}`
}
/** A monthly bill hasn't been seen often enough to be found. */
export const isShort = (from: Day | undefined, to: Day | undefined): boolean => from !== undefined && to !== undefined && to - from < enoughDays

/** Said as a fact: only a balance below zero is a warning. */
export const lowestInWords = ({ account: { name }, isFlat, lowest: { balance, day }, relief }: FirstForecast, today: Day): { readonly title: string; readonly text: string; readonly isWarning: boolean } => {
  const money = Money.formatMoney(balance), isWarning = balance < 0
  if (isFlat) return { isWarning, title: `Nothing is scheduled on ${name} yet`, text: `It holds at ${money}. Tick what repeats, or add pay and bills later on Scheduled.` }
  if (day === today) return { isWarning, title: "Lowest balance: today", text: `${name} is at its lowest today, ${money}, and stays there or above for the next six weeks.` }
  const at = isWarning ? `${name} is ${Money.formatMoney(Money.negate(balance))} below zero` : `${name} is at ${money}`
  return { isWarning, title: `Lowest balance: ${Days.longDate(day)}`, text: `${at}${relief === undefined ? "" : relief - day === 1 ? ", the day before money comes in" : `, before money comes in on ${Days.longDate(relief)}`}.` }
}
export const foundSince = (n: number): string => `${count(n, "regular item")} ${n === 1 ? "was" : "were"} found since you looked. Check ${n === 1 ? "it" : "them"} before opening Financy.`
