import { type Cents, type Day, Days, Money, type PartId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import { monthsApart, nominalDates, type Recurrence, type Schedule } from "../scheduling/index.ts"
import type { Bill } from "./bill.ts"

/*
 * Which payment a bill is for. Most are paid by the first one due on or after the day on them. What's paid once for a term longer
 * than a month, such as a year's insurance, is paid when the term starts, whenever the bill came. All by the dates a schedule gives, before any move
 * off a weekend.
 */

export const isPaidForATerm = (s: Schedule): boolean => (monthsApart(s) ?? 1) > 1

/** How far a term's start can be from its payment: half the days between two of them, at most. */
const halfTerm = (s: Schedule): number => Math.trunc((monthsApart(s) ?? 12) * 31 / 2)
const wholeTermDays = (s: Schedule): number => (monthsApart(s) ?? 12) * 31

/** The start of the term a bill is for. One that's more than two terms from the day on the bill was misread, and says nothing. */
export const termStart = (s: Schedule, { date, from }: Pick<Bill, "date" | "from">): Day | undefined =>
  isPaidForATerm(s) && from !== undefined && Math.abs(Days.daysBetween(date, from)) <= 4 * halfTerm(s) ? from : undefined

/** Policies print the last day of the term or the first of the next, and a month isn't always as long. */
const slack = 7
/** The days a bill covers and those of a whole term from its start. Undefined when it doesn't say, or isn't for a term. */
const covered = (s: Schedule, { from, to }: Pick<Bill, "from" | "to">): { readonly days: number; readonly whole: number } | undefined =>
  !isPaidForATerm(s) || from === undefined || to === undefined ? undefined
    : { days: Days.daysBetween(from, to), whole: Days.daysBetween(from, Days.addMonths(from, monthsApart(s)!)) }

/** Whether a bill is for about a whole term. One that doesn't say, is. */
export const isForAWholeTerm = (s: Schedule, bill: Pick<Bill, "from" | "to">): boolean => {
  const c = covered(s, bill)
  return c === undefined || Math.abs(c.days - c.whole) <= slack
}
/** What a line that charged this much comes to for a whole term: a short first one isn't the price of a full one. */
export const forAWholeTerm = (s: Schedule, bill: Pick<Bill, "from" | "to">, amount: Cents): Cents => {
  const c = covered(s, bill)
  return c === undefined || c.days <= 0 || isForAWholeTerm(s, bill) ? amount : Money.rounded(amount * c.whole / c.days)
}

const unending = (s: Schedule): Schedule => ({ ...s, end: { kind: "never" } })

/** The dates that bills between two days could be paid on. Bills by the month can be from before the item was set up; a term's payments are the schedule's. */
const paymentDates = (s: Schedule, earliest: Day, latest: Day, calendar: BusinessCalendar): ReadonlyArray<Day> => {
  const isTerm = isPaidForATerm(s), reach = isTerm ? wholeTermDays(s) + 10 : 40, first = Days.addDays(earliest, -reach)
  const from = isTerm ? s.start : Days.earliest(s.start, first)
  return nominalDates({ ...unending(s), start: from }, Days.addDays(latest, Math.max(120, reach)), calendar).filter((d) => d >= first)
}

const paidOn = (s: Schedule, bill: Bill, dates: ReadonlyArray<Day>): Day | undefined => {
  const start = isForAWholeTerm(s, bill) ? termStart(s, bill) : undefined
  if (start !== undefined) {
    const away = (d: Day) => Math.abs(Days.daysBetween(d, start))
    const nearest = dates.toSorted((a, b) => away(a) - away(b) || a - b)[0]
    if (nearest !== undefined && away(nearest) <= halfTerm(s)) return nearest
  }
  return dates.find((d) => d >= bill.date)
}

export const byDate = (a: Bill, b: Bill): number => a.date - b.date

/** The date each bill is paid on. Two can be on one. */
export const paymentDays = (received: ReadonlyArray<Bill>, s: Schedule, calendar: BusinessCalendar): ReadonlyMap<PartId, Day> => {
  const days = received.flatMap((b) => [b.date, termStart(s, b) ?? b.date])
  if (days.length === 0) return new Map()
  const dates = paymentDates(s, days.reduce(Days.earliest), days.reduce(Days.latest), calendar)
  return new Map(received.flatMap((b) => {
    const day = paidOn(s, b, dates)
    return day === undefined ? [] : [[b.id, day] as const]
  }))
}

/** The bill each payment is for. Of two on one date the later one is. */
export const billsByPayment = (received: ReadonlyArray<Bill>, s: Schedule, calendar: BusinessCalendar): ReadonlyMap<Day, Bill> => {
  const days = paymentDays(received, s, calendar)
  return new Map(received.toSorted(byDate).flatMap((b) => {
    const day = days.get(b.id)
    return day === undefined ? [] : [[day, b] as const]
  }))
}

/**
 * The schedule with its payment on the day a bill's term starts, when a renewal starts on another day than the last. The payments before it
 * stay. Undefined when there's a payment that day already, or the bill doesn't say: only the newest one, for a whole term, does.
 */
export const renewedBy = (bill: Bill, received: ReadonlyArray<Bill>, s: Schedule, calendar: BusinessCalendar): Schedule | undefined => {
  const from = termStart(s, bill)
  if (from === undefined || !isForAWholeTerm(s, bill) || received.some((b) => b.id !== bill.id && b.date > bill.date)) return undefined
  const dates = nominalDates({ ...unending(s), start: Days.earliest(s.start, from) }, Days.addDays(from, 7), calendar)
  if (dates.includes(from)) return undefined
  const { day, month } = Days.civil(from)
  const recurrence: Recurrence | undefined = s.recurrence.kind === "yearly" ? { kind: "yearly", month, on: { kind: "day", day } }
    : s.recurrence.kind === "everyMonths" ? { ...s.recurrence, anchor: from } : undefined
  if (!recurrence) return undefined
  // Far enough back from its first payment that this term's stays when it moves to an earlier day, and no term before it appears. From
  // the payment and not from the start, so that another move doesn't reach back further.
  const [first] = nominalDates(unending(s), Days.addDays(Days.latest(from, s.start), wholeTermDays(s) + 7), calendar)
  return { ...s, recurrence, start: Days.earliest(from, Days.addDays(first ?? s.start, -halfTerm(s))) }
}
