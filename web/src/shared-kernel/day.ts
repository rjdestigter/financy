import { Effect, Schema, SchemaGetter, SchemaIssue } from "effect"

/** A calendar date with no time and no time zone, held as days since 1970-01-01. */
export type Day = number & { readonly "~Day": true }
export type Weekday = 1 | 2 | 3 | 4 | 5 | 6 | 7

const asDay = (serial: number): Day => serial as Day

// Howard Hinnant's civil-date algorithms.
const daysFromCivil = (y0: number, m: number, d: number): number => {
  const y = m <= 2 ? y0 - 1 : y0
  const era = Math.floor(y / 400)
  const yoe = y - era * 400
  const doy = Math.floor((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
  return era * 146097 + yoe * 365 + Math.floor(yoe / 4) - Math.floor(yoe / 100) + doy - 719468
}

export interface CivilDate {
  readonly year: number
  readonly month: number
  readonly day: number
}

export const civil = (serial: Day): CivilDate => {
  const z = serial + 719468
  const era = Math.floor(z / 146097)
  const doe = z - era * 146097
  const yoe = Math.floor(
    (doe - Math.floor(doe / 1460) + Math.floor(doe / 36524) - Math.floor(doe / 146096)) / 365
  )
  const doy = doe - (365 * yoe + Math.floor(yoe / 4) - Math.floor(yoe / 100))
  const mp = Math.floor((5 * doy + 2) / 153)
  const month = mp + (mp < 10 ? 3 : -9)
  return { year: yoe + era * 400 + (month <= 2 ? 1 : 0), month, day: doy - Math.floor((153 * mp + 2) / 5) + 1 }
}

export const day = (year: number, month: number, date: number): Day => asDay(daysFromCivil(year, month, date))

export const daysInMonth = (year: number, month: number): number =>
  month === 2
    ? (year % 4 === 0 && year % 100 !== 0) || year % 400 === 0 ? 29 : 28
    : [4, 6, 9, 11].includes(month) ? 30 : 31

/** That day of the month, or the month's last day when the month is shorter. */
export const clampedDay = (year: number, month: number, date: number): Day =>
  day(year, month, Math.min(date, daysInMonth(year, month)))

export const lastOfMonth = (year: number, month: number): Day => day(year, month, daysInMonth(year, month))

/** 1 = Monday … 7 = Sunday. */
export const weekday = (d: Day): Weekday => ((((d % 7) + 7 + 3) % 7) + 1) as Weekday
export const isWeekend = (d: Day): boolean => weekday(d) >= 6

export const addDays = (d: Day, n: number): Day => asDay(d + n)
export const daysBetween = (from: Day, to: Day): number => to - from
export const addMonths = (d: Day, n: number): Day => {
  const { year, month, day: date } = civil(d)
  const total = year * 12 + (month - 1) + n
  const y = Math.floor(total / 12)
  return clampedDay(y, total - y * 12 + 1, date)
}

/** The nth weekday of a month: the 3rd Monday of February, say. */
export const nthWeekday = (n: number, on: Weekday, month: number, year: number): Day => {
  const first = day(year, month, 1)
  return addDays(first, ((on - weekday(first) + 7) % 7) + (n - 1) * 7)
}

export const earliest = (a: Day, b: Day): Day => (a <= b ? a : b)
export const latest = (a: Day, b: Day): Day => (a >= b ? a : b)

/** One year, wherever years are worked out from days. */
export const daysPerYear = 365.25
export const yearsBetween = (from: Day, to: Day): number => daysBetween(from, to) / daysPerYear
/** What 1 grows to at `perYear` (1.02 for 2%): 1 when `to` isn't later. The one growth rule. */
export const growth = (perYear: number, from: Day, to: Day): number =>
  Math.pow(perYear, Math.max(0, yearsBetween(from, to)))

const pad = (n: number, width: number): string => String(n).padStart(width, "0")

/** "2026-12-15" */
export const toIso = (d: Day): string => {
  const { year, month, day: date } = civil(d)
  return `${pad(year, 4)}-${pad(month, 2)}-${pad(date, 2)}`
}

/** "2026-12-15", for a date that exists. For anything from outside. */
export const fromIso = (text: string): Day | undefined => {
  const m = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(text)
  if (!m) return undefined
  const [y, mo, d] = [Number(m[1]), Number(m[2]), Number(m[3])]
  return mo >= 1 && mo <= 12 && d >= 1 && d <= daysInMonth(y, mo) ? day(y, mo, d) : undefined
}

/** As `fromIso`, but a day past its month's end counts on into the next, so a file edited by hand still opens. */
export const fromIsoRolling = (text: string): Day | undefined => {
  const m = /^(\d+)-(\d+)-(\d+)$/.exec(text)
  return m ? day(Number(m[1]), Number(m[2]), Number(m[3])) : undefined
}

const isDay = Schema.Int.pipe(Schema.refine((n): n is number & Day => Number.isSafeInteger(n)))

const dayCodec = (read: (text: string) => Day | undefined) =>
  Schema.String.pipe(
    Schema.decodeTo(isDay, {
      decode: SchemaGetter.transformEffect((text: string, options) => {
        const d = read(text)
        return d === undefined
          ? Effect.fail(new SchemaIssue.InvalidValue({ message: "should be a date like 2026-12-15" }, text, options))
          : Effect.succeed(d)
      }),
      encode: SchemaGetter.transform((d: number) => toIso(asDay(d)))
    })
  ) as unknown as Schema.Codec<Day, string>

/** A day in the household's own file. */
export const Day = dayCodec(fromIsoRolling)
/** A day in anything from outside: a date that doesn't exist is refused. */
export const StrictDay = dayCodec(fromIso)

export const monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"] as const
const wholeMonthNames = [
  "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"
] as const
/** "January" */
export const monthName = (d: Day): string => wholeMonthNames[civil(d).month - 1] ?? ""
export const weekdayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"] as const

/** "Dec 14" */
export const monthDay = (d: Day): string => {
  const { month, day: date } = civil(d)
  return `${monthNames[month - 1]} ${date}`
}
/** "Mon Dec 14" */
export const shortDate = (d: Day): string => `${weekdayNames[weekday(d) - 1]} ${monthDay(d)}`
export const wholeWeekdayNames = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"] as const
/** "Monday, December 14" */
export const longDate = (d: Day): string => `${wholeWeekdayNames[weekday(d) - 1]}, ${monthName(d)} ${civil(d).day}`
/** "Dec 14, 2026" */
export const mediumDate = (d: Day): string => `${monthDay(d)}, ${civil(d).year}`
/** "February 2028" */
export const wholeMonthYear = (d: Day): string => `${monthName(d)} ${civil(d).year}`
/** "Feb 2028" */
export const monthYear = (d: Day): string => `${monthNames[civil(d).month - 1]} ${civil(d).year}`
