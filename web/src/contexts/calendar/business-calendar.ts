import { Schema } from "effect"
import { Day, Days } from "../../shared-kernel/index.ts"
import { type Holiday, holidaysIn } from "./holidays.ts"
import { Province } from "./province.ts"

/** Whose days off count: banks' (payments don't move) or payroll's (pay isn't deposited). */
export const CalendarKind = Schema.Literals(["bank", "payroll"])
export type CalendarKind = typeof CalendarKind.Type

/** What a household has said about its days off. Files from before provinces were a setting were all Alberta's. */
export const DaysOff = Schema.Struct({
  province: Province,
  /** Changes to a holiday, by its id. A missing part keeps the usual one. */
  holidayOverrides: Schema.Record(
    Schema.String,
    Schema.Struct({ bank: Schema.optionalKey(Schema.Boolean), payroll: Schema.optionalKey(Schema.Boolean) })
  ),
  /** Off for banks and payroll both. */
  extraDaysOff: Schema.Array(Day)
})
export type DaysOff = typeof DaysOff.Type

export interface BusinessCalendar {
  readonly isBusinessDay: (d: Day, kind: CalendarKind) => boolean
  /** Why a day isn't a business day: the holiday's name, else "Saturday", "Sunday" or "day off". */
  readonly reason: (d: Day) => string
}

interface YearOff {
  readonly bank: ReadonlySet<Day>
  readonly payroll: ReadonlySet<Day>
  readonly byDay: ReadonlyMap<Day, Holiday>
}

/** A year's holidays with who has them off, as the household says. */
export const holidaysOf = (year: number, { holidayOverrides, province }: DaysOff): ReadonlyArray<Holiday> =>
  holidaysIn(year, province).map((h) => ({ ...h, bank: holidayOverrides[h.id]?.bank ?? h.bank, payroll: holidayOverrides[h.id]?.payroll ?? h.payroll }))

/** Says who has a holiday off. What's usual where the household lives isn't kept. */
export const withHoliday = (off: DaysOff, id: string, who: CalendarKind, isOff: boolean): DaysOff => {
  // Who usually has it off is the same every year.
  const anyYear = 2026, { [id]: was = {}, ...others } = off.holidayOverrides, { [who]: _, ...rest } = was, usual = holidaysIn(anyYear, off.province).find((h) => h.id === id)?.[who]
  const now = isOff === usual ? rest : { ...rest, [who]: isOff }
  return { ...off, holidayOverrides: Object.keys(now).length === 0 ? others : { ...others, [id]: now } }
}

const yearOff = (year: number, off: DaysOff): YearOff => {
  const all = holidaysOf(year, off)
  return {
    bank: new Set(all.filter((h) => h.bank).map((h) => h.observed)),
    payroll: new Set(all.filter((h) => h.payroll).flatMap((h) => (h.payrollDay === undefined ? [] : [h.payrollDay]))),
    byDay: new Map(all.map((h) => [h.observed, h]))
  }
}

/** The household's calendar, for any year. A year is worked out once, the first time it's asked about. */
export const businessCalendar = (off: DaysOff): BusinessCalendar => {
  const years = new Map<number, YearOff>()
  const extra = new Set(off.extraDaysOff)
  const inYear = (d: Day): YearOff => {
    const { year } = Days.civil(d)
    const known = years.get(year)
    if (known) return known
    const made = yearOff(year, off)
    years.set(year, made)
    return made
  }
  return {
    isBusinessDay: (d, kind) => !Days.isWeekend(d) && !extra.has(d) && !inYear(d)[kind].has(d),
    reason: (d) =>
      inYear(d).byDay.get(d)?.name ?? (Days.weekday(d) === 6 ? "Saturday" : Days.weekday(d) === 7 ? "Sunday" : "day off")
  }
}

/** The nearest business day from `d`, itself included, going back (-1) or on (1). */
export const nearestBusinessDay = (calendar: BusinessCalendar, d: Day, step: -1 | 1, kind: CalendarKind): Day => {
  let x = d
  while (!calendar.isBusinessDay(x, kind)) x = Days.addDays(x, step)
  return x
}

export const lastBusinessDay = (calendar: BusinessCalendar, year: number, month: number, kind: CalendarKind): Day =>
  nearestBusinessDay(calendar, Days.lastOfMonth(year, month), -1, kind)

/** What happens to a payment due on a day off: it stays, or goes to the business day before or after. */
export const Shift = Schema.Literals(["keep", "before", "after"])
export type Shift = typeof Shift.Type

export const adjusted = (calendar: BusinessCalendar, d: Day, shift: Shift, kind: CalendarKind): Day =>
  shift === "keep" ? d : nearestBusinessDay(calendar, d, shift === "before" ? -1 : 1, kind)
