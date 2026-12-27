import { type MonthDay, type Recurrence, recurrenceLabel, type Schedule } from "../../contexts/scheduling/index.ts"
import { type Day, Days } from "../../shared-kernel/index.ts"

/* How often something is, in the words a tool takes and gives. */

export const oftens = ["weekly", "biweekly", "monthly", "quarterly", "semiannual", "yearly"] as const
export type Often = (typeof oftens)[number]

const on = (day: number): MonthDay => ({ kind: "day", day })

/** Repeating from its first day, on that day of the week or month. */
export const repeatingOften = (often: Often, first: Day): Recurrence => {
  const { day, month } = Days.civil(first)
  switch (often) {
    case "weekly": return { kind: "weekly", weeks: 1, anchor: first }
    case "biweekly": return { kind: "weekly", weeks: 2, anchor: first }
    case "monthly": return { kind: "monthly", on: on(day) }
    case "quarterly": return { kind: "everyMonths", months: 3, anchor: first }
    case "semiannual": return { kind: "everyMonths", months: 6, anchor: first }
    case "yearly": return { kind: "yearly", month, on: on(day) }
  }
}

/** One of those words, or how the app says it when none fits. */
export const oftenOf = (r: Recurrence): Often | "twiceMonthly" | undefined => {
  switch (r.kind) {
    case "weekly": return r.weeks === 1 ? "weekly" : r.weeks === 2 ? "biweekly" : undefined
    case "monthly": return "monthly"
    case "twiceMonthly": return "twiceMonthly"
    case "yearly": return "yearly"
    case "everyMonths": return ({ 1: "monthly", 3: "quarterly", 6: "semiannual", 12: "yearly" } as const)[r.months]
    default: return undefined
  }
}
export const howOften = ({ recurrence }: Schedule): string => oftenOf(recurrence) ?? recurrenceLabel(recurrence)

/** How often, inside a sentence: "monthly", "twice a month, the 1st and 15th". */
export const oftenWords = ({ recurrence }: Schedule): string => {
  const often = oftenOf(recurrence), said = recurrenceLabel(recurrence)
  const words = { weekly: "every week", biweekly: "every two weeks", monthly: "monthly", quarterly: "quarterly", semiannual: "twice a year", yearly: "yearly" } as const
  return often === undefined || often === "twiceMonthly" ? `${said.charAt(0).toLowerCase()}${said.slice(1)}` : words[often]
}

/** What a payment does when its day isn't a business day. */
export const shiftWords = ({ calendar, shift }: Pick<Schedule, "calendar" | "shift">): string => shift === "keep" ? ""
  : ` When a date lands on a weekend or a ${calendar} holiday, it moves to the business day ${shift}.`
