import { type Day, Days } from "../../shared-kernel/index.ts"
import type { BusinessCalendar, CalendarKind, Shift } from "../calendar/index.ts"
import { type MonthDay, type Occurrence, occurrences, type Recurrence, type Schedule } from "../scheduling/index.ts"

/* The schedule that some dates keep to, allowing for weekends, holidays, and a bank that's a day or two late. */

/** Which expected payment each day answers: the nearest one that's still free, the earlier when two are as near. */
export const answered = (days: ReadonlyArray<Day>, expected: ReadonlyArray<Occurrence>, within: number, fits: (day: number, o: Occurrence) => boolean = () => true): ReadonlyArray<Occurrence | undefined> => {
  const free = new Set(expected)
  return days.map((day, i) => {
    let nearest: Occurrence | undefined
    for (const o of free) {
      const off = Math.abs(o.actual - day)
      if (off <= within && (!nearest || off < Math.abs(nearest.actual - day)) && fits(i, o)) nearest = o
    }
    if (nearest) free.delete(nearest)
    return nearest
  })
}

/** Each value there is, the commonest first and then the lowest. */
const commonest = (values: ReadonlyArray<number>): ReadonlyArray<number> =>
  [...Map.groupBy(values, (v) => v)].toSorted(([a, x], [b, y]) => y.length - x.length || a - b).map(([v]) => v)

/** Schedules to try, how near a date has to be to count, and how many dates it takes to believe one. */
interface Family {
  readonly recurrences: ReadonlyArray<Recurrence>
  readonly within: number
  readonly takes: number
}

/** How far before the first date a schedule starts: that one may have been moved. */
const reach = 10

const everyWeeks = (days: ReadonlyArray<Day>, weeks: number, within: number): Family => {
  const step = weeks * 7, from = Days.addDays(days[0]!, -reach), phase = (d: number) => ((d % step) + step) % step
  const anchors = commonest(days.map(phase)).slice(0, 3).map((p) => days.find((d) => phase(d) === p)!)
  // A date moved off a holiday isn't on its usual weekday, so the days either side of the commonest are tried too.
  const tried = [...anchors, ...anchors.slice(0, 1).flatMap((d) => [Days.addDays(d, 1), Days.addDays(d, -1)])]
  return { recurrences: tried.map((d) => ({ kind: "weekly", weeks, anchor: Days.addDays(d, -Math.max(0, Math.ceil((d - from) / step)) * step) })), within, takes: 3 }
}

const day = (n: number): MonthDay => ({ kind: "day", day: n })

/** What the usual time between them says to try. */
const families = (days: ReadonlyArray<Day>): ReadonlyArray<Family> => {
  const gaps = days.slice(1).map((d, i) => d - days[i]!).toSorted((a, b) => a - b), gap = gaps[Math.trunc(gaps.length / 2)]!
  const civil = days.map(Days.civil), seen = commonest(civil.map((d) => d.day))
  const monthEnd: ReadonlyArray<MonthDay> = civil.some((d) => d.day >= Days.daysInMonth(d.year, d.month) - 3) ? [{ kind: "last" }, { kind: "lastBusinessDay" }] : []
  if (gap <= 10) return [everyWeeks(days, 1, 1)]
  if (gap <= 20) {
    const firsts = seen.slice(0, 8), seconds = [...monthEnd, ...firsts.map(day)]
    // The second comes a week or more after the first.
    const pairs = firsts.flatMap((a) => seconds.filter((b) => (b.kind === "day" ? b.day - a >= 7 : a <= 22)).map((b): Recurrence => ({ kind: "twiceMonthly", first: day(a), second: b })))
    return [everyWeeks(days, 2, 2), { recurrences: pairs, within: 2, takes: 4 }]
  }
  if (gap >= 21 && gap <= 45) {
    // The day asked for may never be seen when it keeps landing on weekends, so those around it are tried.
    const near = [...new Set(seen.flatMap((d) => [-2, -1, 1, 2].map((by) => d + by)))].filter((d) => d >= 1 && d <= 31 && !seen.includes(d)).toSorted((a, b) => a - b)
    return [{ recurrences: [...monthEnd, ...[...seen, ...near].map(day)].map((on) => ({ kind: "monthly", on })), within: 3, takes: 2 }, everyWeeks(days, 4, 2)]
  }
  if (gap >= 300 && gap <= 430) {
    const dates = [...new Set(civil.map((d) => d.month * 100 + d.day))].toSorted((a, b) => a - b)
    return [{ recurrences: dates.map((n) => ({ kind: "yearly", month: Math.trunc(n / 100), on: day(n % 100) })), within: 5, takes: 2 }]
  }
  return []
}

/** Money in tends to come early when its day is a weekend, and money out late. Pay also keeps off days that only payrolls do. */
const shifts = (isIncome: boolean): ReadonlyArray<readonly [Shift, CalendarKind]> =>
  isIncome ? [["keep", "bank"], ["before", "payroll"], ["before", "bank"], ["after", "bank"]] : [["keep", "bank"], ["after", "bank"], ["before", "bank"]]

/** The schedule these dates keep to, from the first date of it that one answers. Undefined when they keep to none. */
export const fitted = (dates: ReadonlyArray<Day>, isIncome: boolean, calendar: BusinessCalendar): Schedule | undefined => {
  const days = [...new Set(dates)].toSorted((a, b) => a - b), first = days[0], last = days.at(-1)
  if (first === undefined || last === undefined || days.length < 2) return undefined
  let best: { readonly schedule: Schedule; readonly score: number } | undefined
  for (const { recurrences, takes, within } of families(days)) {
    if (days.length < takes) continue
    for (const recurrence of recurrences) {
      for (const [shift, kind] of shifts(isIncome)) {
        const schedule: Schedule = { recurrence, shift, calendar: kind, start: Days.addDays(first, -reach), end: { kind: "never" } }
        const expected = occurrences(schedule, Days.addDays(first, -within), Days.addDays(last, within), calendar), answers = answered(days, expected, within)
        const met = answers.filter((o) => o !== undefined), exact = answers.filter((o, i) => o?.actual === days[i]).length, close = met.length - exact
        const inside = expected.filter((o) => o.actual >= first && o.actual <= last), missed = inside.filter((o) => !met.includes(o)).length
        // Most dates on the day, nearly all near it, and few gaps.
        if (met.length === 0 || exact * 5 < days.length * 2 || met.length * 5 < days.length * 4 || missed * 10 > inside.length * 3) continue
        const score = exact * 3 + close * 2 - missed * 3 - (days.length - met.length) * 3
        if (best && score <= best.score) continue
        const start = met.map((o) => o.nominal).reduce(Days.earliest)
        best = { score, schedule: { ...schedule, start, recurrence: recurrence.kind === "weekly" ? { ...recurrence, anchor: start } : recurrence } }
      }
    }
  }
  return best?.schedule
}
