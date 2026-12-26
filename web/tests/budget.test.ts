import { describe, expect, it } from "vitest"
import { householdForecast } from "../src/application/household-forecast.ts"
import { pace, placeOf, planRows } from "../src/contexts/budgeting/index.ts"
import type { PartId } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, income, monthly, settling, transfer } from "./support/build.ts"
import { billedAt, budgeted, everyWeeks, homeWith, inside, monthOfBudget, paid, plan, top } from "./support/budget.ts"

/* The month the specification works out by hand. Every name and amount in it is made up. */

const today = "2026-12-09"
const worked = () => {
  const chequing = account("Chequing", 3000, today), savings = account("Savings", 5000, today, { kind: "savings" })
  const [pay, rent, hydro, phone, gym, hobbies, groceries, fun, home, restaurants] = [
    top("Pay", { isIncome: true }), top("Rent"), top("Hydro"), top("Phone"), top("Gym"), top("Hobbies"), top("Groceries"), top("Fun"), top("Home"), top("Restaurants")]
  const supplies = inside(home, "Supplies"), insurance = top("Car insurance", { isIrregular: true }), gifts = top("Gifts", { isIrregular: true })
  const items = {
    rent: bill("Rent", 1450, monthly(1), chequing, { category: rent.id }), hydro: bill("Hydro", 120, monthly(3), chequing, { category: hydro.id }),
    pay: income("Pay", 2100, everyWeeks(2, "2026-12-04"), chequing, { category: pay.id }), gym: bill("Gym", 45, monthly(14), chequing, { category: gym.id }),
    art: bill("Art class", 60, monthly(16), chequing, { category: hobbies.id }), phone: bill("Phone", 80, monthly(21), chequing, { category: phone.id }),
    saving: transfer("Savings", 400, monthly(18), chequing, savings), everyday: bill("Everyday spending", 300, everyWeeks(1, "2026-12-04"), chequing, { isEstimate: true })
  }
  const h = homeWith({
    accounts: [chequing, savings], categories: [pay, rent, hydro, phone, gym, hobbies, groceries, fun, home, supplies, restaurants, insurance, gifts], items: Object.values(items),
    billing: [billedAt(items.hydro, 120, ["2026-11-28", 134])],
    entries: [
      paid(chequing, -1450, "2026-12-01", rent, settling(items.rent, "2026-12-01")), paid(chequing, -134, "2026-12-03", hydro, settling(items.hydro, "2026-12-03")),
      paid(chequing, 2100, "2026-12-04", pay, settling(items.pay, "2026-12-04")), paid(chequing, -80, "2026-12-02", groceries), paid(chequing, -72.4, "2026-12-05", groceries),
      paid(chequing, -60, "2026-12-08", groceries), paid(chequing, -245, "2026-12-05", fun), paid(chequing, -20, "2026-12-06", home), paid(chequing, -31.6, "2026-12-06", supplies),
      paid(chequing, -38, "2026-12-07", restaurants), paid(chequing, -14, "2026-12-08")
    ],
    plans: [plan(groceries, 600), plan(fun, 200), plan(home, 150), plan(hobbies, 120), plan(gym, 50), plan(insurance, 100), plan(gifts, 25)],
    book: {
      adjustments: [
        { id: "a" as PartId, action: "c" as PartId, month: d("2026-11-01"), target: { kind: "room" }, amount: $(-60) },
        { id: "b" as PartId, action: "c" as PartId, month: d("2026-12-01"), target: { kind: "room" }, amount: $(60) }
      ],
      closed: []
    }
  })
  const planned = { birth: d("1990-01-01"), retireAge: 65, lifeExpectancy: 90, cppStartAge: 65, oasStartAge: 65, yearsInCanada: 40, pensions: [], inflation: 0, retirementReturn: 0.045 }
  return { h: { ...h, retirement: planned }, chequing, savings, items, rent, hydro, phone, gym, hobbies, groceries, fun, home, supplies, restaurants, insurance, gifts }
}

describe("the worked month", () => {
  it("BU-01: from what comes in down to what's left", () => {
    const b = monthOfBudget(worked().h, today)
    expect({ received: b.received, income: b.income, fixed: b.fixed, fixedPaid: b.fixedPaid, setAside: b.setAside, savings: b.savings, carried: b.carried, yours: b.yoursToSpend, spent: b.spent, scheduled: b.scheduled, left: b.left, planned: b.planned, unplanned: b.unplanned })
      .toEqual({ received: 210_000, income: 420_000, fixed: 171_400, fixedPaid: 158_400, setAside: 52_500, savings: 40_000, carried: 6000, yours: 202_100, spent: 56_100, scheduled: 6000, left: 140_000, planned: 107_000, unplanned: 95_100 })
  })
  it("its rows, and where the rest is", () => {
    const { gifts, gym, h, hobbies, home, hydro, restaurants, supplies } = worked(), b = monthOfBudget(h, today)
    expect(planRows(b).map((r) => [r.node.category.name, r.spent, r.scheduled, r.planned, r.left, r.isPlanned])).toEqual([
      ["Hobbies", 0, 6000, 12_000, 6000, true], ["Groceries", 21_240, 0, 60_000, 38_760, true], ["Fun", 24_500, 0, 20_000, -4500, true], ["Home", 5160, 0, 15_000, 9840, true],
      ["Restaurants", 3800, 0, 0, -3800, false]
    ])
    expect([gym, hydro, gifts, supplies, restaurants, home, hobbies].map((c) => placeOf(b, c.id))).toEqual([
      { kind: "elsewhere", section: "fixed", setBy: undefined }, { kind: "elsewhere", section: "fixed", setBy: "bills" }, { kind: "elsewhere", section: "setAside", setBy: undefined },
      { kind: "shares", holder: "Home" }, { kind: "notInBudget" }, { kind: "ownRow" }, { kind: "ownRow" }
    ])
  })
  it("its pace", () => expect(pace(monthOfBudget(worked().h, today), d(today))).toEqual({ status: { kind: "onPace" }, expected: 58_674, daysLeft: 23, daysGone: 9, perWeek: 42_608 }))
  it("BU-02: what the forecast spends of it, to the cent", () => {
    const { h, items } = worked(), weeks = budgeted(h, today)
    const now = "What's left of your budget and estimate this month, spread over the weeks"
    expect(weeks.slice(0, 4)).toEqual([
      { day: "2026-12-10", amount: 206.63, detail: now, lines: { Groceries: 117.96, Home: 29.94, Hobbies: 18.26, "Not planned yet": 40.47 } },
      { day: "2026-12-16", amount: 206.66, detail: now, lines: { Groceries: 117.97, Home: 29.95, Hobbies: 18.26, "Not planned yet": 40.48 } },
      { day: "2026-12-23", amount: 206.65, detail: now, lines: { Groceries: 117.96, Home: 29.95, Hobbies: 18.26, "Not planned yet": 40.48 } },
      { day: "2026-12-30", amount: 59.06, detail: now, lines: { Groceries: 33.71, Home: 8.56, Hobbies: 5.22, "Not planned yet": 11.57 } }
    ])
    const january = weeks.filter((w) => w.day.startsWith("2027-01"))
    expect([january.map((w) => w.day), january.reduce((n, w) => n + Math.round(w.amount * 100), 0)]).toEqual([["2027-01-01", "2027-01-08", "2027-01-15", "2027-01-22", "2027-01-29"], 124_000])
    expect(householdForecast(h, d(today)).items.some((i) => i.source.kind === "scheduled" && i.source.item === items.everyday.id)).toBe(false)
  })
})
