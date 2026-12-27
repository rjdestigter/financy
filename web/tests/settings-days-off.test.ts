import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { holidayRows, liveIn, takeHoliday, yearsOfHolidays } from "../src/application/days-off.ts"
import { markAsDone, recordWhatsDue, skipThisOne } from "../src/application/dealing.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { holidaysOf } from "../src/contexts/calendar/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { register } from "../src/contexts/ledger/index.ts"
import type { Schedule } from "../src/contexts/scheduling/index.ts"
import { type Day, Days, type Moment } from "../src/shared-kernel/index.ts"
import { account, d, income } from "./support/build.ts"
import { homeWith } from "./support/budget.ts"

/* Changing the days off keeps the payments that were dealt with, as the Mac's own checks have it: September's pay, on the 29th while the 30th is a day off, is September's pay still when it isn't. */

let made = 0
const fresh = () => ({ now: 900_000_000 as Moment, id: () => `ABABABAB-0000-4000-9000-${String(++made).padStart(12, "0")}` })
type Dealt = ReturnType<typeof liveIn>
const after = (h: Household, dealing: Dealt): Household => Result.getOrThrow(change(h, Result.getOrThrow(dealing).command))
const says = (dealing: Dealt): string => Result.getOrThrow(dealing).says

const chequing = account("Chequing", 1000, "2026-09-20"), isLastBusinessDay: Schedule = { recurrence: { kind: "monthly", on: { kind: "lastBusinessDay" } }, shift: "keep", calendar: "payroll", start: d("2026-01-01"), end: { kind: "never" } }
const paid = income("Pay", 3000, isLastBusinessDay, chequing)
const homeOf = (more: Partial<typeof paid> = {}): Household => homeWith({ accounts: [chequing], categories: [], items: [{ ...paid, ...more }] })
const sep29 = d("2026-09-29"), sep30 = d("2026-09-30"), oct1 = d("2026-10-01")
const truth = { id: "truth-reconciliation", name: "National Day for Truth and Reconciliation" }
const due = (h: Household, today: Day) => householdForecast(h, today, { through: d("2026-11-30") }).items.filter((i) => i.name === "Pay").map((i) => `${Days.toIso(i.nominal)}${i.isLate ? " late" : ""}`)
const marked = (h: Household, nominal: Day, today: Day): Household => {
  const item = householdForecast(h, today, { through: Days.addDays(today, 60) }).items.find((i) => i.name === "Pay" && i.nominal === nominal)!
  return after(h, markAsDone(h, item, today, fresh()))
}
const stands = (h: Household) => register(h.ledger).map((r) => r.posting.settles?.nominal).filter((n) => n !== undefined).map(Days.toIso)

describe("days off", () => {
  it("pay that came stays received when its day changes, and is put back with it", () => {
    const h = homeOf()
    expect(due(h, d("2026-09-21"))).toEqual(["2026-09-29", "2026-10-30", "2026-11-30"])
    const received = marked(h, sep29, sep29), works = takeHoliday(received, truth, "payroll", false, oct1), now = after(received, works)
    expect([stands(received), stands(now), due(now, oct1)]).toEqual([["2026-09-29"], ["2026-09-30"], ["2026-10-30", "2026-11-30"]])
    expect(says(works)).toBe("Pay comes in on National Day for Truth and Reconciliation. September's Pay stays received: the one recorded for Sep 29, 2026 now counts for Sep 30, 2026.")
    const back = after(now, takeHoliday(now, truth, "payroll", true, oct1))
    expect([stands(back), back.daysOff]).toEqual([["2026-09-29"], h.daysOff])
  })
  it("only moves what follows it: a set day stays the day it stands for", () => {
    const h = homeOf({ schedule: { ...isLastBusinessDay, recurrence: { kind: "monthly", on: { kind: "day", day: 30 } }, shift: "before" } }), received = marked(h, sep30, sep30)
    const now = takeHoliday(received, truth, "payroll", false, oct1)
    expect([says(now), stands(after(received, now))]).toEqual(["Pay comes in on National Day for Truth and Reconciliation.", ["2026-09-30"]])
  })
  it("records itself once, and one that was skipped stays skipped", () => {
    const itself = homeOf({ recordsItselfFrom: d("2026-09-20") }), record = (h: Household, today: Day): Household => {
      const dealt = recordWhatsDue(h, today, fresh())
      return dealt ? Result.getOrThrow(change(h, dealt.command)) : h
    }
    const recorded = record(itself, sep29), now = record(after(recorded, takeHoliday(recorded, truth, "payroll", false, oct1)), oct1)
    expect([stands(recorded), stands(now)]).toEqual([["2026-09-29"], ["2026-09-30"]])
    const h = homeOf(), item = householdForecast(h, d("2026-09-21"), { through: oct1 }).items.find((i) => i.nominal === sep29)!
    const skipped = after(h, skipThisOne(h, item, d("2026-09-21")))
    expect(due(after(skipped, takeHoliday(skipped, truth, "payroll", false, d("2026-09-21"))), d("2026-09-21"))).toEqual(["2026-10-30", "2026-11-30"])
  })
  it("living somewhere else changes them, and keeps up what was dealt with", () => {
    const h = homeOf(), received = marked(h, sep29, sep29), moved = liveIn(received, "ON", oct1), now = after(received, moved)
    expect(now.daysOff.province).toBe("ON")
    expect(says(moved)).toMatch(/^Holidays and pay dates follow Ontario\./)
    expect(due(now, oct1)[0]).toBe("2026-10-30")
  })
  it("lists a year's holidays, with the day taken off for one that falls on a weekend", () => {
    const rows = holidayRows(homeOf(), 2026)
    expect(rows.map((r) => r.id)).toEqual(holidaysOf(2026, homeOf().daysOff).map((r) => r.id))
    expect(rows.find((r) => r.name === "Boxing Day")?.instead).toBe("Observed Mon Dec 28")
    expect(yearsOfHolidays(d("2026-12-07"))).toEqual([2025, 2026, 2027, 2028, 2029])
  })
})
