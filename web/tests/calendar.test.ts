import { Schema } from "effect"
import { describe, expect, it } from "vitest"
import { businessCalendar, DaysOff, holidaysIn, type Province } from "../src/contexts/calendar/index.ts"
import {
  amountOn, occurrences, type Schedule, scheduleLabel
} from "../src/contexts/scheduling/index.ts"
import { Schedule5 } from "../src/infrastructure/version-5/index.ts"
import { type Cents, Days, Money } from "../src/shared-kernel/index.ts"
import { golden } from "./support/fixtures.ts"

interface Engine {
  holidays: Record<Province, Record<string, ReadonlyArray<Record<string, unknown>>>>
  schedules: ReadonlyArray<{
    input: { schedule: unknown; settings: unknown; from: string; through: string }
    label: string
    occurrences: ReadonlyArray<{ nominal: string; actual: string; reason?: string; turn: number }>
  }>
  money: ReadonlyArray<{ cents: number; full: string; signed: string; whole: string; compact: string }>
}
const engine = golden<Engine>("engine")
const d = (iso: string) => Days.fromIso(iso)!
const iso = Days.toIso

describe("money", () => {
  it.each(engine.money)("$cents cents reads as the Mac app shows it", (m) => {
    const c = Money.cents(m.cents)
    expect(Money.formatMoney(c)).toBe(m.full)
    expect(Money.formatMoney(c, { sign: true })).toBe(m.signed)
    expect(Money.formatMoney(c, { decimals: false })).toBe(m.whole)
    expect(Money.compactMoney(c)).toBe(m.compact)
  })
  it("DM-01: a billion dollars is the most; more is refused", () => {
    expect([1.005, -1.005, 1.004].map(Money.centsFromDollars)).toEqual([101, -101, 100])
    expect(Money.centsFromDollars(1_000_000_000)).toBe(100_000_000_000)
    expect(Money.centsFromDollars(1_000_000_000.01)).toBeUndefined()
    expect(Money.centsFromDollars(1e17)).toBeUndefined()
    const [most, ...rest] = [Number.MAX_SAFE_INTEGER, 2, -Number.MAX_SAFE_INTEGER, -1].map(Money.cents)
    expect([Money.sum([most!, ...rest]), Money.addUpTo([most!, ...rest], Money.zero), Money.addUpTo([most!, most!], Money.zero)]).toEqual([1, false, false])
  })
})

describe("days", () => {
  it("DM-05: a month after 31 January is the end of February", () => {
    expect(iso(Days.addMonths(d("2027-01-31"), 1))).toBe("2027-02-28")
  })
  it("DM-06: a day past a month's end is its last", () => {
    for (let m = 1; m <= 12; m++) {
      expect(Days.clampedDay(2027, m, 31)).toBe(Days.lastOfMonth(2027, m))
      expect(Days.addMonths(d("2026-12-31"), m)).toBe(Days.lastOfMonth(2027, m))
    }
  })
  it("DM-07: a day that doesn't exist is refused from outside", () => {
    expect(Days.fromIso("2026-11-31")).toBeUndefined()
  })
  it("agrees with JavaScript's own calendar over 160 years", () => {
    for (let t = Date.UTC(1940, 0, 1); t < Date.UTC(2100, 0, 1); t += 86_400_000) {
      const text = new Date(t).toISOString().slice(0, 10)
      const day = d(text)
      expect(iso(day) === text && Days.weekday(day) === (new Date(t).getUTCDay() || 7)).toBe(true)
    }
  })
})

describe("holidays", () => {
  const cases = Object.entries(engine.holidays).flatMap(([province, years]) =>
    Object.entries(years).map(([year, expected]) => ({ province: province as Province, year: Number(year), expected })))
  it.each(cases)("$province $year is as the Mac app has it", ({ province, year, expected }) => {
    const ours = holidaysIn(year, province).map((h) =>
      JSON.parse(JSON.stringify({
        ...h, date: iso(h.date), observed: iso(h.observed), payrollDay: h.payrollDay === undefined ? undefined : iso(h.payrollDay)
      })) as unknown)
    expect(ours).toEqual(expected)
  })
  it("DM-43: Alberta in 2027", () => {
    const on = Object.fromEntries(holidaysIn(2027, "AB").map((h) => [h.name, iso(h.observed)]))
    expect(on).toMatchObject({
      "Family Day": "2027-02-15", "Good Friday": "2027-03-26", "Victoria Day": "2027-05-24",
      "Christmas Day": "2027-12-27", "Boxing Day": "2027-12-28"
    })
  })
})

describe("schedules", () => {
  const readSchedule = Schema.decodeUnknownSync(Schedule5)
  const readDaysOff = Schema.decodeUnknownSync(DaysOff)

  it("420 made-up schedules give the Mac app's days, reasons and words", () => {
    expect(engine.schedules.length).toBe(420)
    for (const c of engine.schedules) {
      const schedule = readSchedule(c.input.schedule)
      const ours = occurrences(schedule, d(c.input.from), d(c.input.through), businessCalendar(readDaysOff(c.input.settings)))
        .map((o) => ({
          nominal: iso(o.nominal), actual: iso(o.actual), turn: o.turn, ...(o.movedReason ? { reason: o.movedReason } : {})
        }))
      expect({ of: c.input, days: ours }).toEqual({ of: c.input, days: c.occurrences })
      expect(scheduleLabel(schedule)).toBe(c.label)
    }
  })

  const calendar = (province: Province) => businessCalendar({ province, holidayOverrides: {}, extraDaysOff: [] })
  const listed = (s: Partial<Schedule>, from: string, through: string, province: Province = "AB") =>
    occurrences(
      { recurrence: { kind: "monthly", on: { kind: "last" } }, shift: "before", calendar: "payroll", start: d("2026-01-01"), end: { kind: "never" }, ...s },
      d(from), d(through), calendar(province)
    )
  const days = (all: ReturnType<typeof listed>) => all.map((o) => iso(o.actual))

  it("DM-39: pay on the 15th and last business day", () => {
    expect(days(listed({ recurrence: { kind: "twiceMonthly", first: { kind: "day", day: 15 }, second: { kind: "lastBusinessDay" } } }, "2026-09-01", "2026-11-30")))
      .toEqual(["2026-09-15", "2026-09-29", "2026-10-15", "2026-10-30", "2026-11-13", "2026-11-30"])
  })
  it("DM-40: a month's end on a Sunday says where it moved from", () => {
    const [o] = listed({}, "2027-01-01", "2027-01-31")
    expect([iso(o!.actual), o!.movedReason]).toEqual(["2027-01-29", "Moved from Sun Jan 31, Sunday"])
  })
  it("DM-41: business day after", () => {
    expect(days(listed({ recurrence: { kind: "monthly", on: { kind: "day", day: 7 } }, shift: "after" }, "2026-11-01", "2026-11-30")))
      .toEqual(["2026-11-09"])
  })
  it("DM-45: the calendar follows the province", () => {
    const on15th: Partial<Schedule> = { recurrence: { kind: "monthly", on: { kind: "day", day: 15 } } }
    expect(days(listed(on15th, "2027-02-01", "2027-02-28", "ON"))).toEqual(["2027-02-12"])
    expect(days(listed(on15th, "2027-02-01", "2027-02-28", "QC"))).toEqual(["2027-02-15"])
  })
  it("DM-46: Remembrance Day on a Saturday in Nova Scotia", () => {
    const on13th = { kind: "once", on: d("2028-11-13") } as const
    expect(days(listed({ recurrence: on13th }, "2028-11-01", "2028-11-30", "NS"))).toEqual(["2028-11-13"])
    expect(days(listed({ recurrence: on13th, calendar: "bank" }, "2028-11-01", "2028-11-30", "NS"))).toEqual(["2028-11-10"])
  })
  it("DM-42: seasons wrap around the year's end", () => {
    const water = {
      kind: "seasonal",
      seasons: [{ fromMonth: 11, toMonth: 7, amount: 6000 as Cents }, { fromMonth: 8, toMonth: 10, amount: 12000 as Cents }]
    } as const
    expect(["2027-01-10", "2027-09-10", "2027-11-10"].map((x) => amountOn(water, d(x)))).toEqual([6000, 12000, 6000])
  })
})
