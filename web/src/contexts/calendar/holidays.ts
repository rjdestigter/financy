import type { Day } from "../../shared-kernel/index.ts"
import { Days } from "../../shared-kernel/index.ts"
import { nameInASentence, type Province } from "./province.ts"

const { addDays, day, nthWeekday, weekday } = Days

/** One holiday in one year, before the household's own changes. */
export interface Holiday {
  readonly id: string
  readonly name: string
  readonly note: string
  /** The date the holiday falls on. */
  readonly date: Day
  /** The day taken off for it: a Monday after a weekend Christmas, say. */
  readonly observed: Day
  /** Banks close, so payments don't move. */
  readonly bank: boolean
  /** Pay isn't deposited. */
  readonly payroll: boolean
  /** The day payroll takes off: `observed`, or none in a year when employers give no other day for it. */
  readonly payrollDay: Day | undefined
}

/** The rule for a holiday: which day it is, whatever the year, and who has it off. */
interface HolidayRule {
  readonly id: string
  readonly name: string
  readonly note: string
  readonly on: (year: number) => Day
  readonly bank: boolean
  readonly payroll: boolean
  /** False when the law ties the day to its date: on a weekend, employers give no other. */
  readonly payrollMoves: boolean
}

/** Easter Sunday, by the anonymous Gregorian algorithm. */
export const easter = (y: number): Day => {
  const a = y % 19, b = Math.floor(y / 100), c = y % 100
  const d = Math.floor(b / 4), e = b % 4, f = Math.floor((b + 8) / 25), g = Math.floor((b - f + 1) / 3)
  const h = (19 * a + b - d - g + 15) % 30
  const i = Math.floor(c / 4), k = c % 4
  const l = (32 + 2 * e + 2 * i - h - k) % 7
  const m = Math.floor((a + 11 * h + 22 * l) / 451)
  const n = h + l - 7 * m + 114
  return day(y, Math.floor(n / 31), (n % 31) + 1)
}

const on = (month: number, date: number) => (year: number): Day => day(year, month, date)
const monday = (n: number, month: number) => (year: number): Day => nthWeekday(n, 1, month, year)
const fromEaster = (days: number) => (year: number): Day => addDays(easter(year), days)
const mondayBefore25May = (year: number): Day => {
  const d = day(year, 5, 24)
  return addDays(d, 1 - weekday(d))
}

const dates = {
  "new-year": on(1, 1),
  "family-day": monday(3, 2),
  "good-friday": fromEaster(-2),
  "easter-monday": fromEaster(1),
  "victoria-day": mondayBefore25May,
  "indigenous-peoples-day": on(6, 21),
  "fete-nationale": on(6, 24),
  "canada-day": on(7, 1),
  "nunavut-day": on(7, 9),
  "heritage-day": monday(1, 8),
  "civic-holiday": monday(1, 8),
  "discovery-day": monday(3, 8),
  "labour-day": monday(1, 9),
  "truth-reconciliation": on(9, 30),
  "thanksgiving": monday(2, 10),
  "remembrance-day": on(11, 11),
  "christmas": on(12, 25),
  "boxing-day": on(12, 26)
} as const
type HolidayId = keyof typeof dates

const usualNames: Readonly<Record<HolidayId, string>> = {
  "new-year": "New Year's Day",
  "family-day": "Family Day",
  "good-friday": "Good Friday",
  "easter-monday": "Easter Monday",
  "victoria-day": "Victoria Day",
  "indigenous-peoples-day": "National Indigenous Peoples Day",
  "fete-nationale": "Fête nationale",
  "canada-day": "Canada Day",
  "nunavut-day": "Nunavut Day",
  "heritage-day": "Heritage Day",
  "civic-holiday": "Civic Holiday",
  "discovery-day": "Discovery Day",
  "labour-day": "Labour Day",
  "truth-reconciliation": "Truth and Reconciliation",
  "thanksgiving": "Thanksgiving",
  "remembrance-day": "Remembrance Day",
  "christmas": "Christmas Day",
  "boxing-day": "Boxing Day"
}

/** The days banks close for everywhere: they're federally regulated. */
const federal: ReadonlySet<HolidayId> = new Set<HolidayId>([
  "new-year", "good-friday", "victoria-day", "canada-day", "labour-day", "truth-reconciliation", "thanksgiving",
  "remembrance-day", "christmas", "boxing-day"
])

/** Statutory in every province and territory. */
const everywhere: ReadonlyArray<HolidayId> = ["new-year", "good-friday", "canada-day", "labour-day", "christmas"]

/** A place's list: what's statutory beyond `everywhere`, what's listed but isn't, and its own names and notes. */
interface PlaceHolidays {
  readonly statutory: ReadonlyArray<HolidayId>
  readonly listed: ReadonlyArray<HolidayId>
  readonly names?: Partial<Record<HolidayId, string>>
  readonly notes?: Partial<Record<HolidayId, string>>
}

const places: Readonly<Record<Exclude<Province, "AB">, PlaceHolidays>> = {
  BC: {
    statutory: ["family-day", "victoria-day", "civic-holiday", "truth-reconciliation", "thanksgiving", "remembrance-day"],
    listed: ["boxing-day"],
    names: { "civic-holiday": "British Columbia Day" }
  },
  MB: {
    statutory: ["family-day", "victoria-day", "truth-reconciliation", "thanksgiving"],
    listed: ["civic-holiday", "remembrance-day", "boxing-day"],
    names: { "family-day": "Louis Riel Day", "truth-reconciliation": "Orange Shirt Day", "civic-holiday": "Terry Fox Day" },
    notes: { "remembrance-day": "Not a general holiday in Manitoba; most businesses close for the morning" }
  },
  NB: {
    statutory: ["family-day", "civic-holiday", "remembrance-day"],
    listed: ["victoria-day", "truth-reconciliation", "thanksgiving", "boxing-day"],
    names: { "civic-holiday": "New Brunswick Day" }
  },
  NL: {
    statutory: ["remembrance-day"],
    listed: ["victoria-day", "truth-reconciliation", "thanksgiving", "boxing-day"],
    names: { "canada-day": "Memorial Day and Canada Day" }
  },
  NT: {
    statutory: [
      "victoria-day", "indigenous-peoples-day", "civic-holiday", "truth-reconciliation", "thanksgiving", "remembrance-day"
    ],
    listed: ["boxing-day"]
  },
  NS: {
    statutory: ["family-day", "remembrance-day"],
    listed: ["civic-holiday", "victoria-day", "truth-reconciliation", "thanksgiving", "boxing-day"],
    names: { "family-day": "Heritage Day", "civic-holiday": "Natal Day" },
    notes: { "remembrance-day": "Under Nova Scotia's Remembrance Day Act, always on November 11" }
  },
  NU: {
    statutory: ["victoria-day", "nunavut-day", "civic-holiday", "truth-reconciliation", "thanksgiving", "remembrance-day"],
    listed: ["boxing-day"]
  },
  ON: {
    statutory: ["family-day", "victoria-day", "thanksgiving", "boxing-day"],
    listed: ["civic-holiday", "truth-reconciliation", "remembrance-day"]
  },
  PE: {
    statutory: ["family-day", "truth-reconciliation", "remembrance-day"],
    listed: ["victoria-day", "thanksgiving", "boxing-day"],
    names: { "family-day": "Islander Day" }
  },
  QC: {
    statutory: ["victoria-day", "fete-nationale", "thanksgiving"],
    listed: ["easter-monday", "truth-reconciliation", "remembrance-day", "boxing-day"],
    names: { "victoria-day": "National Patriots' Day" },
    notes: {
      "good-friday": "Employers give this or Easter Monday",
      "easter-monday": "Some employers give this instead of Good Friday"
    }
  },
  SK: {
    statutory: ["family-day", "victoria-day", "civic-holiday", "thanksgiving", "remembrance-day"],
    listed: ["truth-reconciliation", "boxing-day"],
    names: { "civic-holiday": "Saskatchewan Day" }
  },
  YT: {
    statutory: [
      "victoria-day", "indigenous-peoples-day", "discovery-day", "truth-reconciliation", "thanksgiving", "remembrance-day"
    ],
    listed: ["boxing-day"]
  }
}

/** Alberta's list is older than the rule the others follow, and is kept as it was. */
const alberta: ReadonlyArray<HolidayRule> = (
  [
    "new-year", "family-day", "good-friday", "victoria-day", "canada-day", "heritage-day", "labour-day",
    "truth-reconciliation", "thanksgiving", "remembrance-day", "christmas", "boxing-day"
  ] as const
).map((id) => ({
  id,
  name: usualNames[id],
  note: id === "heritage-day" ? "Optional in Alberta" : id === "truth-reconciliation" ? "Federal holiday" : "",
  on: dates[id],
  bank: id !== "truth-reconciliation",
  payroll: id !== "heritage-day",
  payrollMoves: true
}))

const usualNote = (province: Province, id: HolidayId): string => {
  const notStatutory = `ot a statutory holiday in ${nameInASentence(province)}`
  return id === "truth-reconciliation"
    ? `Federal holiday; n${notStatutory}`
    : `N${notStatutory}${id === "civic-holiday" ? ", but many employers give it" : ""}`
}

const rulesFor = (province: Province): ReadonlyArray<HolidayRule> => {
  if (province === "AB") return alberta
  const place = places[province]
  const statutory = new Set([...everywhere, ...place.statutory])
  return (Object.keys(dates) as ReadonlyArray<HolidayId>)
    .filter((id) => statutory.has(id) || place.listed.includes(id))
    .map((id) => ({
      id,
      name: place.names?.[id] ?? usualNames[id],
      note: place.notes?.[id] ?? (statutory.has(id) ? "" : usualNote(province, id)),
      on: dates[id],
      // Quebec's Easter Monday is the one day of a province's own that banks work.
      bank: federal.has(id) || id !== "easter-monday",
      payroll: statutory.has(id),
      payrollMoves: !(province === "NS" && id === "remembrance-day")
    }))
}

/** Saturday or Sunday moves to Monday. Christmas and Boxing Day never share one. */
const observedDay = (id: string, date: Day, year: number): Day => {
  if (id === "boxing-day") {
    const christmas = weekday(day(year, 12, 25))
    if (christmas === 6) return day(year, 12, 28)
    if (christmas === 7) return day(year, 12, 27)
  }
  const w = weekday(date)
  return w === 6 ? addDays(date, 2) : w === 7 ? addDays(date, 1) : date
}

/** A year's holidays for a province or territory, in date order. */
export const holidaysIn = (year: number, province: Province): ReadonlyArray<Holiday> =>
  rulesFor(province).map((rule) => {
    const date = rule.on(year)
    const observed = observedDay(rule.id, date, year)
    return {
      id: rule.id,
      name: rule.name,
      note: rule.note,
      date,
      observed,
      bank: rule.bank,
      payroll: rule.payroll,
      payrollDay: rule.payrollMoves || observed === date ? observed : undefined
    }
  }).sort((a, b) => a.date - b.date)
