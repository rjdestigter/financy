import { Match, Schema } from "effect"
import { Day, Days } from "../../shared-kernel/index.ts"
import { adjusted, type BusinessCalendar, CalendarKind, lastBusinessDay, Shift } from "../calendar/index.ts"

const { addDays, addMonths, civil, clampedDay, daysBetween, lastOfMonth, mediumDate, monthNames, weekday } = Days

/** Which day in a month. A day past the month's end is its last day. */
export const MonthDay = Schema.Union([
  Schema.Struct({ kind: Schema.Literal("day"), day: Schema.Int }),
  Schema.Struct({ kind: Schema.Literal("last") }),
  Schema.Struct({ kind: Schema.Literal("lastBusinessDay") })
])
export type MonthDay = typeof MonthDay.Type

const Count = Schema.Int.check(Schema.isGreaterThan(0))

/** How often something is expected. */
export const Recurrence = Schema.Union([
  Schema.Struct({ kind: Schema.Literal("once"), on: Day }),
  Schema.Struct({ kind: Schema.Literal("dates"), on: Schema.Array(Day) }),
  Schema.Struct({ kind: Schema.Literal("monthly"), on: MonthDay }),
  Schema.Struct({ kind: Schema.Literal("twiceMonthly"), first: MonthDay, second: MonthDay }),
  Schema.Struct({ kind: Schema.Literal("weekly"), weeks: Count, anchor: Day }),
  Schema.Struct({ kind: Schema.Literal("yearly"), month: Schema.Int, on: MonthDay }),
  /** Counted from the anchor each time, both ways, so a 31st is the 31st again after a shorter month. */
  Schema.Struct({ kind: Schema.Literal("everyMonths"), months: Count, anchor: Day })
])
export type Recurrence = typeof Recurrence.Type

export const Ends = Schema.Union([
  Schema.Struct({ kind: Schema.Literal("never") }),
  Schema.Struct({ kind: Schema.Literal("on"), day: Day }),
  Schema.Struct({ kind: Schema.Literal("after"), count: Schema.Int })
])
export type Ends = typeof Ends.Type

export const Schedule = Schema.Struct({
  recurrence: Recurrence,
  shift: Shift,
  calendar: CalendarKind,
  start: Day,
  end: Ends
})
export type Schedule = typeof Schedule.Type

/**
 * One expected payment. Its **nominal** date, the one the schedule gives before any move off a weekend, is its identity:
 * the actual day changes with holidays and settings.
 */
export interface Occurrence {
  readonly nominal: Day
  readonly actual: Day
  /** "Moved from Sun Jan 31, Sunday", when it moved. */
  readonly movedReason: string | undefined
  /** 1, or 2 for the second payment on one date: the 30th and the last day, in a month of 30. Never saved. */
  readonly turn: number
}

/** Which payment of an item one is: its date, and its turn on it. */
export type PaymentOn = Pick<Occurrence, "nominal" | "turn">

/** "2027-04-30", or "2027-04-30|2" for the second payment that day. */
export const occurrenceKey = (o: PaymentOn): string =>
  o.turn === 1 ? Days.toIso(o.nominal) : `${Days.toIso(o.nominal)}|${o.turn}`

const range = (from: number, through: number): ReadonlyArray<number> =>
  Array.from({ length: Math.max(0, through - from + 1) }, (_, i) => from + i)

const byDate = (a: Day, b: Day): number => a - b

/** Every (year, month) from one day's month through another's. */
const monthsFrom = (start: Day, through: Day): ReadonlyArray<readonly [year: number, month: number]> => {
  const first = civil(start), last = civil(through)
  return range(first.year * 12 + first.month - 1, last.year * 12 + last.month - 1)
    .map((n) => [Math.floor(n / 12), (n % 12) + 1] as const)
}

/** The dates a schedule gives, before any move, from its start up to `through`, in order. */
export const nominalDates = (s: Schedule, through: Day, calendar: BusinessCalendar): ReadonlyArray<Day> => {
  const place = (on: MonthDay, year: number, month: number): Day =>
    Match.value(on).pipe(
      Match.discriminatorsExhaustive("kind")({
        day: (d) => clampedDay(year, month, d.day),
        last: () => lastOfMonth(year, month),
        lastBusinessDay: () => lastBusinessDay(calendar, year, month, s.calendar)
      })
    )
  const all = Match.value(s.recurrence).pipe(
    Match.discriminatorsExhaustive("kind")({
      once: (r): ReadonlyArray<Day> => [r.on],
      dates: (r) => r.on.toSorted(byDate),
      monthly: (r) => monthsFrom(s.start, through).map(([y, m]) => place(r.on, y, m)),
      twiceMonthly: (r) =>
        monthsFrom(s.start, through).flatMap(([y, m]) => [place(r.first, y, m), place(r.second, y, m)].toSorted(byDate)),
      weekly: (r) => {
        const step = r.weeks * 7
        const skipped = Math.max(0, Math.ceil(daysBetween(r.anchor, s.start) / step))
        return range(skipped, Math.floor(daysBetween(r.anchor, through) / step)).map((k) => addDays(r.anchor, k * step))
      },
      yearly: (r) => range(civil(s.start).year, civil(through).year).map((y) => place(r.on, y, r.month)),
      everyMonths: (r) => {
        const anchor = civil(r.anchor)
        const monthsTo = (d: Day): number => (civil(d).year - anchor.year) * 12 + civil(d).month - anchor.month
        return range(Math.floor(monthsTo(s.start) / r.months), Math.floor(monthsTo(through) / r.months))
          .map((k) => addMonths(r.anchor, k * r.months))
      }
    })
  )
  const inRange = all.filter((d) => d >= s.start && d <= through)
  return Match.value(s.end).pipe(
    Match.discriminatorsExhaustive("kind")({
      never: () => inRange,
      on: (e) => inRange.filter((d) => d <= e.day),
      after: (e) => inRange.slice(0, Math.max(0, e.count))
    })
  )
}

/** The most days a payment is looked for past the end of a range, in case it moves back into it. */
const lookPast = 7

/** The payments whose actual day falls from `from` through `through`. */
export const occurrences = (
  s: Schedule,
  from: Day,
  through: Day,
  calendar: BusinessCalendar
): ReadonlyArray<Occurrence> => {
  const dates = nominalDates(s, addDays(through, lookPast), calendar)
  const seen = new Map<Day, number>()
  const turns = dates.map((d) => {
    const turn = (seen.get(d) ?? 0) + 1
    seen.set(d, turn)
    return turn
  })
  return dates.flatMap((nominal, i) => {
    const actual = adjusted(calendar, nominal, s.shift, s.calendar)
    if (actual < from || actual > through) return []
    return [{
      nominal,
      actual,
      movedReason: actual === nominal
        ? undefined
        : `Moved from ${Days.shortDate(nominal)}, ${calendar.reason(nominal)}`,
      turn: turns[i] ?? 1
    }]
  })
}

/** How many payments the schedule puts on one nominal date. */
export const paymentsOn = (s: Schedule, nominal: Day, calendar: BusinessCalendar): number =>
  nominalDates(s, nominal, calendar).filter((d) => d === nominal).length

/** Whether the dates themselves are other ones when days off change, and not just the days they're moved to. */
export const followsDaysOff = ({ recurrence: r }: Schedule): boolean =>
  (r.kind === "monthly" || r.kind === "yearly" ? [r.on] : r.kind === "twiceMonthly" ? [r.first, r.second] : []).some((on) => on.kind === "lastBusinessDay")

export const isOneTime = (s: Schedule): boolean => s.recurrence.kind === "once"
/** Where a list places it: the day a one-time item happens, not the day it was added. */
export const placedOn = (s: Schedule): Day => (s.recurrence.kind === "once" ? s.recurrence.on : s.start)

/** Days from one payment to the next, about, at most: how far one can go with no neighbour to stop it. */
export const periodDays = ({ recurrence }: Schedule): number =>
  Match.value(recurrence).pipe(
    Match.discriminatorsExhaustive("kind")({
      once: () => 366,
      dates: () => 366,
      yearly: () => 366,
      monthly: () => 31,
      twiceMonthly: () => 16,
      weekly: ({ weeks }) => weeks * 7,
      everyMonths: ({ months }) => months * 31
    })
  )

/** Its payments belong to a calendar month: one of them, or two. */
export const isByMonth = ({ recurrence: { kind } }: Schedule): boolean => kind === "monthly" || kind === "twiceMonthly"

/** How many payments a year makes, about. Undefined for dates that don't go on. */
export const timesAYear = ({ recurrence }: Schedule): number | undefined =>
  Match.value(recurrence).pipe(
    Match.discriminatorsExhaustive("kind")({
      once: () => undefined,
      dates: () => undefined,
      yearly: () => 1,
      monthly: () => 12,
      twiceMonthly: () => 24,
      weekly: ({ weeks }) => 52 / weeks,
      everyMonths: ({ months }) => 12 / months
    })
  )

/** Months from one payment to the next, for one that counts in whole months. */
export const monthsApart = ({ recurrence: r }: Schedule): number | undefined =>
  r.kind === "monthly" ? 1 : r.kind === "everyMonths" ? r.months : r.kind === "yearly" ? 12 : undefined

// ── How it repeats ──────────────────────────────────────────────────────────────────────────────────────────────────

/** Once, on the day picked: it's paid that very day, weekend or not, and nothing about repeating is left to hide it. */
export const onceOn = (s: Schedule, day: Day): Schedule => ({
  ...s, recurrence: { kind: "once", on: day }, start: day, shift: "keep", end: { kind: "never" }
})

/** Repeating from its date on. A one-time item's date becomes the start, with none of an end it never showed. */
export const repeatingFrom = (s: Schedule, as: (day: Day) => Recurrence): Schedule => {
  const day = placedOn(s)
  return { ...s, recurrence: as(day), start: day, end: isOneTime(s) ? { kind: "never" } : s.end }
}

export const ordinal = (n: number): string => {
  const teen = n % 100 >= 11 && n % 100 <= 13
  return `${n}${teen ? "th" : (["th", "st", "nd", "rd"][n % 10] ?? "th")}`
}

export const monthDayLabel = (on: MonthDay): string =>
  on.kind === "day" ? ordinal(on.day) : on.kind === "last" ? "last day of the month" : "last business day"

export const recurrenceLabel = (r: Recurrence): string =>
  Match.value(r).pipe(
    Match.discriminatorsExhaustive("kind")({
      once: (x) => `Once on ${mediumDate(x.on)}`,
      dates: (x) => (x.on.length === 1 ? `Once on ${mediumDate(x.on[0] as Day)}` : `${x.on.length} dates`),
      monthly: (x) => `Monthly on the ${monthDayLabel(x.on)}`,
      twiceMonthly: (x) => `Twice a month, the ${monthDayLabel(x.first)} and ${monthDayLabel(x.second)}`,
      weekly: (x) => {
        const on = Days.weekdayNames[weekday(x.anchor) - 1]
        return x.weeks === 1 ? `Weekly on ${on}` : `Every ${x.weeks} weeks on ${on}`
      },
      yearly: (x) => `Yearly on ${monthNames[x.month - 1]} ${monthDayLabel(x.on)}`,
      everyMonths: (x) => {
        const often = x.months === 3 ? "Quarterly" : x.months === 6 ? "Twice a year" : `Every ${x.months} months`
        return `${often} on the ${ordinal(civil(x.anchor).day)}, from ${mediumDate(x.anchor)}`
      }
    })
  )

/** "Monthly on the 1st · business day after if needed" */
export const scheduleLabel = (s: Schedule): string =>
  recurrenceLabel(s.recurrence) + (s.shift === "keep" ? "" : ` · business day ${s.shift} if needed`)
