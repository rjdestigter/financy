import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { budgetFor } from "../src/application/budget/budget.ts"
import { potsOf } from "../src/application/budget/planning.ts"
import type { ToolName } from "../src/contexts/assistance/index.ts"
import { closing, movedInto, planOf, planRows, plannedIn, room } from "../src/contexts/budgeting/index.ts"
import { change, type Household, jobsOf } from "../src/contexts/household/index.ts"
import { type Category, categoryCalled, categoryPath, findAccount, register, unsound } from "../src/contexts/ledger/index.ts"
import type { Mortgage } from "../src/contexts/mortgage/index.ts"
import { grossOn, raisesOf } from "../src/contexts/payroll/index.ts"
import { payoffOf } from "../src/application/mortgage/payoff.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type Day } from "../src/shared-kernel/index.ts"
import { allowing, call } from "./support/assistant.ts"
import { $, account, bill, d, income, monthly } from "./support/build.ts"
import { homeWith, inside, paid, plan, top } from "./support/budget.ts"
import { demo } from "./support/fixtures.ts"

/* A budget, a raise and the mortgage, changed by an assistant as the app's screens would, telling no figure it wasn't sent. */

const start = allowing(demo(), { changing: true }), seeing = allowing(start, { reading: true })
const dec = d("2026-12-01"), nov = d("2026-11-01"), jan = d("2027-01-01")
const on = { set_budget_plan: "2026-12-05", cover_overspending: "2026-12-07", close_budget_month: "2026-12-07", record_raise: "2026-12-07", update_mortgage: "2026-12-10" } as const
type Tool = keyof typeof on & ToolName
const does = (h: Household, tool: Tool, sent: object) => {
  const done = call(h, tool, sent, on[tool])
  expect(done.ok, done.text).toBe(true)
  expect(unsound(done.h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(done.h))).household).toEqual(done.h)
  return done
}
const refused = (h: Household, tool: Tool, sent: object): string => {
  const { ok, text } = call(h, tool, sent, on[tool])
  expect(ok, `${JSON.stringify(sent)}: ${text}`).toBe(false)
  expect(text).toMatch(/Nothing was changed\.$/)
  return text
}
const figures = (text: string) => [...new Set(text.match(/\$[\d,]+(\.\d\d)?/g) ?? [])]
const idOf = (h: Household, name: string) => categoryCalled(h.ledger.categories)(name)!
const planned = (h: Household, name: string, month: Day) => plannedIn(h.budget, idOf(h, name), month)

describe("set_budget_plan", () => {
  const sets = (h: Household, sent: object) => does(h, "set_budget_plan", sent)
  it("plans from this month on, and leaves the months before and everything else", () => {
    const { did, h, text } = sets(start, { category: "Groceries", amount: 600 })
    expect([planned(h, "Groceries", nov), planned(h, "Groceries", dec), planned(h, "Groceries", d("2027-03-01"))]).toEqual([115_000, 60_000, 60_000])
    expect(did).toBe("planned $600.00 a month for Groceries from Dec 2026.")
    expect(text).toContain("Planned $600.00 for Food › Groceries a month from Dec 2026 on. The months before keep the plans they had.")
    expect(figures(text)).toEqual(["$600.00"])
    expect({ ...h, budget: { ...h.budget, plans: h.budget.plans.filter((p) => p.category !== idOf(h, "Groceries")) } })
      .toEqual({ ...start, budget: { ...start.budget, plans: start.budget.plans.filter((p) => p.category !== idOf(start, "Groceries")) } })
    expect(sets(h, { category: "Groceries", amount: 600 })).toMatchObject({ did: undefined, text: "Food › Groceries's plan a month from Dec 2026 on is already set that way. Nothing changed." })
  })
  it("plans one month alone, which keeps its plan later", () => {
    const { did, h } = sets(start, { category: "Gifts & donations", amount: 300, month: "2026-12", onlyThisMonth: true })
    expect([nov, dec, jan].map((m) => planned(h, "Gifts & donations", m))).toEqual([12_000, 30_000, 12_000])
    expect(did).toBe("planned $300.00 for Gifts & donations for Dec 2026.")
    const alone = sets(start, { category: "Takeout", amount: 50, month: "2027-02", onlyThisMonth: true }).h, later = sets(alone, { category: "Takeout", amount: 250 })
    expect([dec, d("2027-02-01"), d("2027-03-01")].map((m) => planned(later.h, "Takeout", m))).toEqual([25_000, 5_000, 25_000])
    expect(later.text).toContain("One later month keeps its own plan (2027-02).")
  })
  it("moves a category to another part of the Budget, and back", () => {
    const moved = sets(start, { category: "Irregular › Travel", showUnder: "dayToDay" }), placement = (h: Household) => planOf(h.budget, idOf(h, "Travel")).placement
    expect([placement(moved.h), moved.did]).toEqual(["dayToDay", "moved Travel to Day to day."])
    expect(sets(moved.h, { category: "Travel", showUnder: "dayToDay" }).did).toBeUndefined()
    const back = sets(moved.h, { category: "Travel", showUnder: "auto", amount: 400 })
    expect([placement(back.h), planned(back.h, "Travel", dec)]).toEqual([undefined, 40_000])
    expect(back.did).toBe("put Travel back where Financy puts it and planned $400.00 a month for Travel from Dec 2026.")
  })
  it("tells what the forecast still spends only with reading on", () => {
    const none = ["Takeout", "Coffee", "Home", "Household supplies", "Gas & parking", "Kids' activities", "Childcare", "Health & wellness", "Subscriptions", "Gifts & donations", "Bank fees"]
      .reduce((h, category) => sets(h, { category, amount: 0 }).h, start)
    const off = sets(none, { category: "Groceries", amount: 10 }).text, shown = sets(allowing(none, { reading: true }), { category: "Groceries", amount: 10 }).text
    expect(off).toContain("still spends the spending estimate")
    expect(figures(off)).toEqual(["$10.00"])
    expect(shown).toContain("-a-month spending estimate")
    expect(figures(shown)).toHaveLength(2)
    expect(sets(none, { category: "Groceries", amount: 10, month: "2027-01" }).text).not.toContain("estimate")
    expect(sets(none, { category: "Travel", amount: 5, showUnder: "dayToDay" }).text).toContain("still spends the spending estimate")
  })
  it("says when the Budget shows something else, and why", () => {
    const kids = sets(start, { category: "Kids' activities", showUnder: "dayToDay" }).h, floor = sets(kids, { category: "Kids' activities", amount: 0, showUnder: "auto" })
    expect(planOf(floor.h.budget, idOf(floor.h, "Kids' activities")).placement).toBeUndefined()
    expect(floor.text).toContain("scheduled payments come to more")
    expect(floor.did).toContain("changed Kids' activities's plan")
    // What was covered into it still counts below that amount.
    const covered = Result.getOrThrow(change(seeing, { domain: "budgeting", command: { kind: "coverPlan", category: idOf(seeing, "Gifts & donations"), from: idOf(seeing, "Takeout"), amount: $(117), month: dec, action: "a" as never, ids: ["b", "c", "e", "f"] as never } }))
    const high = call(covered, "set_budget_plan", { category: "Gifts & donations", amount: 300 }, on.set_budget_plan)
    expect(planned(high.h, "Gifts & donations", dec)).toBe(30_000)
    expect(figures(high.text)).toEqual(["$300.00"])
    const low = call(high.h, "set_budget_plan", { category: "Gifts & donations", amount: 50 }, on.set_budget_plan)
    expect(planned(low.h, "Gifts & donations", dec)).toBe(11_700)
    expect(low.text).toContain("covering overspending moved")
    // Only what covering took is made up for: a change once.
    const own = planOf(covered.budget, idOf(covered, "Takeout")).monthly / 100, back = call(covered, "set_budget_plan", { category: "Takeout", amount: own }, on.set_budget_plan)
    expect([planned(back.h, "Takeout", dec), back.did === undefined]).toEqual([own * 100, false])
    expect(call(back.h, "set_budget_plan", { category: "Takeout", amount: own }, on.set_budget_plan).text).toContain("already set")
  })
  it("reaches as far as the forecast", () => {
    expect(planned(sets(start, { category: "Groceries", amount: 10, month: "2046-11" }).h, "Groceries", d("2046-11-01"))).toBe(1_000)
    expect(refused(start, "set_budget_plan", { category: "Groceries", amount: 10, month: "2046-12" })).toContain("Nov 2046 is the last")
  })
  const closed: Household = { ...start, budget: { ...start.budget, book: { adjustments: [], closed: [{ month: dec, leftover: $(0), destination: "next month" }] } } }
  const archived: Household = { ...start, ledger: { ...start.ledger, categories: start.ledger.categories.map((c) => (c.name === "Coffee" ? { ...c, archived: true } : c)) } }
  it.each<[Household, object, string]>([
    [start, { category: "Yachts", amount: 10 }, "isn't a category"], [archived, { category: "Coffee", amount: 10 }, "archived"], [start, { category: "Salary", amount: 10 }, "income category"],
    [start, { category: "Utilities", amount: 10 }, "comes from its bills"], [start, { category: "Mortgage › Interest", amount: 10 }, "comes from the mortgage"],
    [start, { category: "Groceries", amount: -10 }, "zero or more"], [start, { category: "Groceries", amount: 10, month: "2026-11" }, "is over"], [closed, { category: "Groceries", amount: 10 }, "is closed"],
    [start, { category: "Groceries", showUnder: "fixed", month: "2026-11" }, "is over"], [closed, { category: "Groceries", showUnder: "fixed", month: "2026-12" }, "is closed"],
    [start, { category: "Groceries", amount: 10, month: "2027-02-31" }, "like 2026-12"], [start, { category: "Groceries" }, "needs an `amount`"], [start, { category: "Groceries", showUnder: "somewhere" }, "`showUnder` should be"],
    [start, { category: "Groceries", amount: 2_000_000_000 }, "in dollars"]
  ])("refuses it (%#)", (h, sent, why) => { expect(refused(h, "set_budget_plan", sent)).toContain(why) })
})

describe("cover_overspending", () => {
  const today = d("2026-12-07"), row = (h: Household, name: string, month = dec) => planRows(budgetFor(h, today)(month)).find((r) => r.node.category.name === name)!
  const covers = (h: Household, sent: object) => does(h, "cover_overspending", { category: "Gifts & donations", ...sent }), over = -row(start, "Gifts & donations").left
  it("moves it from another category, and makes nothing up", () => {
    const { did, h, text } = covers(start, { from: "Takeout" }), money = (n: number) => `$${(n / 100).toFixed(2)}`
    expect(over).toBeGreaterThan(5_000)
    expect([row(h, "Gifts & donations").left, row(h, "Takeout").left]).toEqual([0, row(start, "Takeout").left - over])
    expect(budgetFor(h, today)(dec).left).toBe(budgetFor(start, today)(dec).left)
    expect(text).toBe("Covered all of Gifts & donations's overspending in Dec 2026 from Takeout. The money moved; nothing was made up.")
    expect(did).toBe(`covered ${money(over)} of Gifts & donations from Takeout.`)
    expect(figures(covers(seeing, { from: "Takeout" }).text)).toEqual([money(over)])
  })
  it("or from next month's plan", () => {
    const { h, text } = covers(start, { from: "nextMonth" })
    expect([row(h, "Gifts & donations").left, planned(h, "Gifts & donations", jan)]).toEqual([0, planned(start, "Gifts & donations", jan) - over])
    expect([movedInto(h.budget, room, dec), movedInto(h.budget, room, jan)]).toEqual([over, -over])
    expect(text).toContain("plans that much less in Jan 2027.")
  })
  it("covers a part of it", () => {
    const { h, text } = covers(start, { from: "Takeout", amount: 50 })
    expect(row(h, "Gifts & donations").left).toBe(5_000 - over)
    expect(figures(text)).toEqual(["$50.00"])
    expect(text).toContain("still over.")
  })
  const closed: Household = { ...start, budget: { ...start.budget, book: { adjustments: [], closed: [{ month: dec, leftover: $(0), destination: "next month" }] } } }
  const gifts = "Gifts & donations", coffee = row(start, "Coffee"), empty = call(start, "set_budget_plan", { category: "Coffee", amount: (coffee.spent + coffee.scheduled) / 100, onlyThisMonth: true }).h
  const billed = call(start, "set_budget_plan", { category: "Takeout", amount: 200 }).h, dayToDayBills: Household = { ...billed, budget: { ...billed.budget, plans: [...billed.budget.plans.filter((p) => p.category !== idOf(billed, "Utilities")), { category: idOf(billed, "Utilities"), monthly: $(0), placement: "dayToDay" }] } }
  it.each<[Household, object, string]>([
    [start, { category: "Takeout", from: "Coffee" }, "isn't over"], [start, { category: gifts, from: gifts }, "from itself"], [empty, { category: gifts, from: "Coffee" }, "nothing left"],
    [start, { category: gifts, from: "nextMonth", amount: (over + 1) / 100 }, "more than Gifts & donations is over by"], [start, { category: gifts, from: "Coffee", amount: (Math.min(coffee.left, over) + 1) / 100 }, "more than"],
    [start, { category: gifts, from: "Takeout", amount: 0 }, "more than zero"], [start, { category: gifts, from: "Takeout", month: "2026-11" }, "is over"], [closed, { category: gifts, from: "Takeout" }, "is closed"],
    [start, { category: "Utilities", from: "Takeout" }, "isn't a day-to-day plan"], [start, { category: gifts, from: "Utilities" }, "isn't a day-to-day plan"], [dayToDayBills, { category: gifts, from: "Utilities" }, "comes from its bills"],
    [start, { category: "Yachts", from: "Takeout" }, "isn't a category"], [start, { category: gifts }, "needs `from`"], [start, { category: gifts, from: "Takeout", month: "Dec" }, "like 2026-12"], [start, { category: gifts, from: "Takeout", month: "2046-12" }, "Nov 2046 is the last"]
  ])("refuses it (%#)", (h, sent, why) => {
    const text = refused(h, "cover_overspending", sent)
    expect(text).toContain(why)
    expect(figures(text)).toEqual([])
  })
})

describe("close_budget_month", () => {
  /** November finished $400 under plan: $900 to spend, $500 of it spent. */
  const home = (more: { readonly spent?: readonly [day: string, dollars: number]; readonly categories?: ReadonlyArray<Category>; readonly pots?: ReadonlyArray<Category> } = {}) => {
    const chequing = account("Chequing", 6000, "2026-12-07"), [groceries, fun, rent] = ["Groceries", "Fun", "Rent"].map((n) => top(n)) as [Category, Category, Category], insurance = top("Car insurance", { isIrregular: true }), salary = top("Salary", { isIncome: true })
    const from = { start: d("2026-09-01") }, pay = { ...income("Pay", 3000, monthly(15, from), chequing), category: salary.id }, home = { ...bill("Rent", 2000, monthly(1, from), chequing), category: rent.id }
    const settles = (item: { readonly id: typeof pay.id }, nominal: string) => ({ item: item.id, nominal: d(nominal) })
    return allowing(homeWith({
      accounts: [chequing], categories: [groceries, fun, insurance, rent, salary, ...(more.categories ?? [])], items: [pay, home],
      plans: [plan(groceries, 600), plan(fun, 200), plan(insurance, 100), ...(more.pots ?? []).map((c) => plan(c, 50))],
      entries: [...["09", "10", "11"].flatMap((m) => [paid(chequing, 3000, `2026-${m}-15`, salary, settles(pay, `2026-${m}-15`)), paid(chequing, -2000, `2026-${m}-01`, rent, settles(home, `2026-${m}-01`)), paid(chequing, -500, `2026-${m}-09`, groceries)]),
        paid(chequing, -2000, "2026-12-01", rent, settles(home, "2026-12-01")), ...(more.spent ? [paid(chequing, -more.spent[1], more.spent[0], fun)] : [])]
    }), { changing: true })
  }
  const closes = (h: Household, sent: object) => does(h, "close_budget_month", sent), today = d("2026-12-07"), toSpend = (h: Household, m: Day) => budgetFor(h, today)(m).yoursToSpend
  const pot = (h: Household, name: string) => potsOf(h, dec, today).find((p) => p.category.name === name)!.balance
  it("AO-28: lists the choices without `to`, and tells the amount only with reading on", () => {
    const text = refused(home(), "close_budget_month", {})
    expect(text).toContain("November 2026 finished under plan. Say where it goes with `to`: Car insurance; nextMonth (December's day to day).")
    expect(figures(text)).toEqual([])
    expect(refused(allowing(home(), { reading: true }), "close_budget_month", { month: "2026-11" })).toContain("finished $400.00 under plan")
  })
  it("moves what was left to next month, or a pot", () => {
    const { did, h, text } = closes(home(), { to: "nextMonth" })
    expect(closing(h.budget, nov)).toMatchObject({ leftover: 40_000, destination: "December's day to day" })
    expect([budgetFor(h, today)(nov).left, toSpend(h, nov), toSpend(h, dec)]).toEqual([0, 50_000, 130_000])
    expect(text).toBe("Closed November 2026: what was left under plan went to December's day to day. It now ends on plan.")
    expect(did).toBe("closed November: $400.00 went to December's day to day.")
    expect(pot(closes(home(), { month: "2026-11", to: "car insurance" }).h, "Car insurance")).toBe(pot(home(), "Car insurance") + 40_000)
    expect(refused(h, "close_budget_month", { month: "2026-11", to: "nextMonth" })).toContain("already closed (December's day to day)")
  })
  it("AO-29: covers overspending from next month, not from a pot", () => {
    const over = home({ spent: ["2026-11-20", 550] }), text = refused(over, "close_budget_month", { to: "Car insurance" })
    expect(text).toContain("A pot can't cover overspending. The choices: nextMonth (December's day to day).")
    const { h, text: said } = closes(over, { to: "December's day to day" })
    expect([budgetFor(h, today)(nov).left, toSpend(h, dec)]).toEqual([0, 75_000])
    expect(said).toBe("Closed November 2026: December's day to day covers what it went over plan. It now ends on plan.")
  })
  it("knows the Cushion, and pots with one name by their paths", () => {
    const cushion = top("Cushion"), h = closes(home({ categories: [cushion], pots: [cushion] }), { to: "Cushion" }).h
    expect(plannedIn(h.budget, cushion.id, dec)).toBe(45_000)
    const second = top("Second car", { isIrregular: true }), third = top("Third car", { isIrregular: true }), pots = [inside(second, "Tires"), inside(third, "Tires"), inside(second, "Car insurance"), top("Next month", { isIrregular: true })] as const
    const many = home({ categories: [second, third, ...pots], pots }), path = categoryPath(many.ledger.categories)
    const into = (to: string) => closes(many, { to }).h.budget.book?.adjustments.find((a) => a.target.kind === "pot")?.target
    const text = refused(many, "close_budget_month", { to: "Tires" })
    expect(text).toContain("2 pots are called “Tires”. Give its path: ")
    for (const p of pots.slice(0, 3)) expect(into(path(p.id))).toEqual({ kind: "pot", category: p.id })
    expect(into("Car insurance")).toEqual({ kind: "pot", category: idOf(many, "Car insurance") })
    expect(into("next month")).toBeUndefined()
  })
  it.each<[object, string]>([
    [{ month: "2026-12", to: "nextMonth" }, "isn't over yet"], [{ month: "2027-02", to: "nextMonth" }, "isn't over yet"], [{ month: "2026-13", to: "nextMonth" }, "`month` should be like"],
    [{ month: 202_610, to: "nextMonth" }, "`month` should be like"], [{ month: "2026-10", to: "Rent" }, "isn't one of the choices"], [{ month: "2026-10", to: ["nextMonth"] }, "`to` should be text"]
  ])("refuses %j", (sent, why) => { expect(refused(home(), "close_budget_month", sent)).toContain(why) })
  it("has nothing to move for a month on plan", () => {
    expect(refused(home({ spent: ["2026-10-20", 400] }), "close_budget_month", { month: "2026-10", to: "nextMonth" })).toContain("finished on plan")
  })
})

describe("record_raise", () => {
  const employer = "Prairie Ridge Engineering", job = (h: Household) => jobsOf(h)[0]!, april = d("2027-04-01"), raises = (h: Household, sent: object) => does(h, "record_raise", sent)
  it("AO-30: records it from a day, as a gross a pay", () => {
    const { did, h, text } = raises(start, { from: "2027-04-01", gross: 4100 })
    expect(raisesOf(job(h))).toEqual([{ from: april, gross: 410_000 }])
    expect({ ...h, payroll: start.payroll }).toEqual(start)
    expect(text).toBe(`Recorded a raise for ${employer}: $4,100.00 a pay before tax, from Apr 1, 2027. Yearly raises carry on after it, next in Jan 2028.`)
    expect(did).toBe(`recorded a raise for ${employer}: $4,100.00 a pay from Apr 1, 2027.`)
  })
  it("works it out from a salary or a percent", () => {
    const salary = raises(start, { from: "2027-04-01", annualSalary: 98_400 })
    expect(raisesOf(job(salary.h)).at(-1)?.gross).toBe(410_000)
    expect(salary.text).toContain("$98,400.00 a year over 24 pays is $4,100.00 a pay")
    const more = raises(start, { from: "2027-04-01", percent: 3 })
    expect(raisesOf(job(more.h)).at(-1)?.gross).toBe(407_708)
    expect(more.text).toContain("3% more than the pay before, from Apr 1, 2027.")
    expect(figures(more.text)).toEqual([])
    expect(more.did).toContain("$4,077.08")
    expect(raises(seeing, { from: "2027-04-01", percent: 3 }).text).toContain("$4,077.08 a pay")
    const cut = raises(start, { from: "2027-04-01", percent: -5 })
    expect(raisesOf(job(cut.h)).at(-1)?.gross).toBe(376_041)
    expect(cut.text).toContain("Recorded a pay cut for Prairie Ridge Engineering: a cut of 5% from the pay before")
  })
  it("takes the place of one from the same day", () => {
    for (const h of [start, seeing]) {
      const first = raises(h, { from: "2027-04-01", gross: 4100 }).h, { h: now, text } = raises(first, { from: "2027-04-01", gross: 4200 })
      expect(raisesOf(job(now))).toEqual([{ from: april, gross: 420_000 }])
      expect(text).toContain("It replaces the raise already recorded from that day")
      expect(text.includes("$4,100.00")).toBe(h === seeing)
      expect(raises(now, { from: "2027-04-01", gross: 4200 })).toMatchObject({ h: now, did: undefined })
    }
  })
  it("sets the raise of each year", () => {
    const { h, text } = raises(start, { yearly: 3, month: 4 })
    expect(job(h)).toMatchObject({ yearlyRaise: 0.03, raiseMonth: 4 })
    expect(text).toBe(`${employer}'s raise is now 3% each year in Apr.`)
    expect(job(raises(h, { month: 1 }).h).raiseMonth).toBeUndefined()
    const off = raises(h, { yearly: 0 })
    expect(job(off.h).yearlyRaise).toBeUndefined()
    expect(off.text).toContain("no raise each year")
    expect(raises(start, { from: "2027-03-01", percent: 4, yearly: 2, month: 3 }).did).toContain(`; set ${employer}'s raise to 2% each year in Mar.`)
    const month = raises(start, { month: 4 })
    expect(month.text).toContain("a raise each year in Apr")
    expect(month.text).not.toContain("%")
    expect(month.did).toContain("2.5%")
    expect(raises(seeing, { month: 4 }).text).toContain("2.5% each year in Apr")
  })
  const main = job(start), jobs = (...others: ReadonlyArray<typeof main>): Household => ({ ...start, payroll: { ...start.payroll, others } }), none: Household = { ...start, payroll: {} }, second = { ...main, employer: "Lakeside Tutoring", statements: [] }, raise = { from: "2027-04-01", gross: 4100 }
  it.each<[Household, object, string]>([
    [none, raise, "no job in the app"], [jobs(second), raise, "Lakeside Tutoring"], [jobs({ ...second, employer }), { ...raise, job: employer }, "2 jobs are called"], [start, { ...raise, job: "Northwind" }, "No job is called"],
    [start, { ...raise, percent: 3 }, "not 2"], [start, {}, "It needs the raise"], [start, { gross: 4100 }, "It needs `from`"], [start, { from: "April 1", gross: 4100 }, "a date like"], [start, { from: "2026-11-30", gross: 4100 }, "already says the pay then"],
    [start, { from: "2077-04-01", gross: 4100 }, "more than 50 years"], [start, { from: "2027-04-01", gross: 0 }, "Removing a raise is done on the Pay screen"], [start, { from: "2027-04-01", gross: 10_000_001 }, "isn't forecast"],
    [start, { from: "2027-04-01", percent: 0 }, "0% changes nothing"], [start, { from: "2027-04-01", percent: 1e13 }, "a pay isn't forecast"], [start, { from: "2027-04-01", percent: -100 }, "A cut of all the pay"], [start, { from: "2027-04-01", percent: "three" }, "should be a number"], [start, { from: "2027-04-01", percent: true }, "should be a number"],
    [start, { yearly: -1 }, "from 0 to 20%"], [start, { yearly: 21 }, "from 0 to 20%"], [start, { month: 13 }, "from 1 to 12"], [start, { yearly: 2, month: 2.5 }, "from 1 to 12"], [start, { yearly: 0, month: 4 }, "no yearly raise"], [start, { ...raise, yearly: 101 }, "from 0 to 20%"],
    [{ ...start, payroll: { main: { ...main, salary: [], statements: [] } } }, raise, "no gross a pay yet"]
  ])("refuses it (%#)", (h, sent, why) => { expect(refused(h, "record_raise", sent)).toContain(why) })
  it("goes on from the pay before", () => { expect(grossOn(main, april)).toBe(395_833) })
})

describe("update_mortgage", () => {
  const updates = (h: Household, sent: object) => does(h, "update_mortgage", sent), loan = (h: Household) => h.mortgage!, having = (more: Partial<Mortgage>, h = start): Household => ({ ...h, mortgage: { ...loan(h), ...more } })
  const its = (h: Household, name: string) => loan(h).extras.find((x) => x.name === name), extraRows = (h: Household) => payoffOf(h)!.planned.rows.filter((r) => r.kind === "extra")
  it("AO-31: renews it, the balance held on the payment day before", () => {
    const sent = { balance: 310_000, asOf: "2026-12-05", rate: 3.99, termName: "5-year fixed, renewed", renewalDate: "2031-12-01" }, { h, text } = updates(start, sent)
    expect(loan(h)).toMatchObject({ balance: 31_000_000, balanceDate: dec, balanceKnown: d("2026-12-05"), termName: "5-year fixed, renewed", renewalDate: d("2031-12-01") })
    expect(loan(h).annualRate).toBeCloseTo(0.0399, 12)
    expect(findAccount(h.ledger, loan(h).accountID)!.known).toMatchObject({ amount: -31_000_000, day: dec })
    expect(text).toBe("Changed the mortgage: balance $310,000.00 as of Dec 5, 2026, rate 3.99%, term “5-year fixed, renewed”, renews Dec 1, 2031. The Mortgage screen and the forecast go by it now.")
    expect(updates(h, sent)).toMatchObject({ h, did: undefined, text: "The mortgage already is as asked. Nothing changed." })
    expect(refused(h, "update_mortgage", { balance: 320_000, asOf: "2026-12-03" })).toContain("newer balance")
    expect(loan(updates(h, { balance: 312_500, asOf: "2026-12-08" }).h).balanceKnown).toBe(d("2026-12-08"))
  })
  it("starts a new payment on the next payment day, with its property tax", () => {
    const { h, text } = updates(start, { payment: 2200 }), count = loan(start).payments.length
    expect(loan(h).payments).toHaveLength(count + 1)
    expect(loan(h).payments.at(-1)).toMatchObject({ from: jan, amount: 220_000, taxPortion: 31_000 })
    expect(text).toContain("payment $2,200.00 from Jan 1, 2027")
    expect(text).not.toContain("310")
    expect(updates(h, { payment: 2200, paymentFrom: "2027-01-01" }).did).toBeUndefined()
    const fixed = updates(h, { payment: 2250, paymentFrom: "2027-01-01", propertyTax: 320 }).h
    expect(loan(fixed).payments).toHaveLength(count + 1)
    expect(loan(fixed).payments.at(-1)).toMatchObject({ amount: 225_000, taxPortion: 32_000 })
  })
  it("starts it on the day it's paid when a holiday moves it, also one that was set for the day it's due", () => {
    const early = having({ paymentSchedule: { ...loan(start).paymentSchedule, shift: "before" } })
    for (const sent of [{ payment: 2200 }, { payment: 2200, paymentFrom: "2027-01-01" }]) expect(loan(updates(early, sent).h).payments.at(-1)).toMatchObject({ from: d("2026-12-31"), amount: 220_000 })
    const set = having({ payments: [...loan(early).payments, { id: "p" as never, from: jan, amount: $(2250), taxPortion: $(400), note: "" }] }, early)
    const last = loan(call(set, "update_mortgage", { payment: 2300, paymentFrom: "2027-01-01" }, on.update_mortgage).h).payments
    expect(last.at(-1)).toMatchObject({ from: d("2026-12-31"), amount: 230_000, taxPortion: 40_000 })
    expect(last).toHaveLength(loan(set).payments.length)
  })
  it("starts it on the day it's due when a holiday moves it later, whichever of the two is given, and knows it on a statement", () => {
    const late = having({ paymentSchedule: { ...loan(start).paymentSchedule, shift: "after" } })
    for (const paymentFrom of ["2027-01-01", "2027-01-04"]) {
      const { h } = updates(late, { payment: 2200, paymentFrom })
      expect(loan(h).payments.at(-1)).toMatchObject({ from: jan, amount: 220_000 })
    }
    // Set on screen from the day it's made, the bank's row for it is still that payment.
    const set = having({ payments: [...loan(late).payments, { id: "p" as never, from: d("2027-01-04"), amount: $(2200), taxPortion: $(310), note: "" }] }, late), from = set.ledger.accounts.find((a) => a.id === loan(set).payFromAccountID)!
    const { h, ok, text } = call(set, "add_statement", {
      account: { name: from.name, kind: from.kind }, to: "2027-01-05", openingBalance: 5000, closingBalance: 2800, rows: [{ date: "2027-01-04", description: loan(set).paymentMatchText[0], amount: -2200 }]
    }, "2027-01-05")
    expect(ok, text).toBe(true)
    expect(register(h.ledger).find((r) => r.day === d("2027-01-04") && r.amount === $(-2200))?.posting.settles).toMatchObject({ item: loan(set).paymentRuleID, nominal: jan })
  })
  it("splits what was paid by it again", () => {
    const { h } = updates(start, { payment: 2148.6, propertyTax: 400, paymentFrom: "2026-12-01" })
    const taxed = (of: Household) => JSON.stringify(of.ledger.entries.filter((e) => "day" in e && e.day === dec)).includes("40000")
    expect([taxed(start), taxed(h)]).toEqual([false, true])
  })
  it("AO-33: adds a one-time extra payment, named by its day", () => {
    const today = { amount: 1500, frequency: "once", startDate: "2026-12-10" }, { did, h, text } = updates(start, { extra: today }), name = "Extra payment, Dec 10, 2026"
    expect(its(h, name)).toMatchObject({ amount: { kind: "fixed", amount: 150_000 }, enabled: true, schedule: { recurrence: { kind: "once", on: d("2026-12-10") } } })
    expect(text).toBe(`Added a one-time extra payment of $1,500.00 on Thu Dec 10, 2026, straight to principal, called “${name}”. The Mortgage screen and the forecast go by it now.`)
    expect(did).toBe(`added a one-time extra payment of $1,500.00 on Thu Dec 10, 2026, straight to principal, called “${name}”.`)
    const two = updates(h, { extra: { ...today, amount: 500 } }).h
    expect([its(two, name), its(two, `${name} (2)`)?.amount]).toEqual([its(h, name), { kind: "fixed", amount: 50_000 }])
    expect(extraRows(two).filter((r) => r.day === d("2026-12-10")).map((r) => r.principal).toSorted()).toEqual([150_000, 50_000].toSorted())
    // One from before the balance's day is in it already.
    const past = updates(start, { extra: { ...today, startDate: "2026-11-20" } })
    expect(past.text).toContain("; the balance, as of Dec 1, 2026, already counts it")
    expect(extraRows(past.h)).toEqual(extraRows(start))
    expect(updates(start, { extra: { ...today, startDate: "2026-12-20" } }).text).toContain("on Fri Dec 18, 2026 (the business day before Sun Dec 20)")
  })
  it("adds one that repeats, and changes and switches off one that's there", () => {
    expect(updates(start, { extra: { name: "Monthly top-up", amount: 200, startDate: "2027-01-15" } }).text).toContain("Added an extra payment of $200.00 monthly from Fri Jan 15, 2027, straight to principal")
    expect(its(updates(start, { extra: { name: "Later", amount: 200 } }).h, "Later")!.schedule).toMatchObject({ start: d("2027-01-15"), recurrence: { kind: "monthly", on: { kind: "day", day: 15 } }, shift: "before" })
    const was = its(start, "Year-end lump sum")!, { h, text } = updates(start, { extra: { name: "year-end LUMP SUM", amount: 3000, enabled: false } })
    expect(its(h, "Year-end lump sum")).toEqual({ ...was, enabled: false, amount: { kind: "fixed", amount: 300_000 } })
    expect(text).toContain("extra “Year-end lump sum”: $3,000.00, switched off")
    expect(updates(start, { termName: "Renewed", extra: { amount: 100, frequency: "once", startDate: "2027-02-01" } }).text).toMatch(/^Changed the mortgage: term “Renewed”, added a one-time extra payment of \$100\.00/)
  })
  it("AO-32: refuses a payment that doesn't cover its interest, and tells the interest only of a balance it was sent", () => {
    const only = refused(start, "update_mortgage", { payment: 500 }), sent = { balance: 900_000, asOf: "2026-12-05", rate: 4.29 }, owed = refused(start, "update_mortgage", sent)
    expect(only).toContain("the payment of $500.00 from Jan 1, 2027 doesn't cover it, so nothing would be paid off.")
    expect(only).not.toContain("of interest in it")
    expect(owed).toContain("of interest in it")
    // Worked out from the rate the app has, it would tell that.
    const { rate: _, ...without } = sent
    expect(refused(start, "update_mortgage", without)).not.toContain("of interest in it")
    expect(refused(seeing, "update_mortgage", without)).toContain("of interest in it")
    expect(owed).toContain("a regular payment the app has")
    expect(owed).not.toContain("$2,148.60")
    expect(refused(seeing, "update_mortgage", sent)).toContain("$2,148.60")
    // The old payment is in the balance already, so it isn't held against a renewal.
    expect(loan(updates(start, { balance: 310_000, asOf: "2026-12-05", rate: 9, payment: 3000, paymentFrom: "2027-01-01" }).h).annualRate).toBe(0.09)
  })
  const lump = its(start, "Year-end lump sum")!, summer = { ...lump, id: "summer" as never, name: "Summer", schedule: monthly(15, { start: d("2027-06-15"), end: { kind: "on", day: d("2027-08-31") } }) }, more = having({ extras: [lump, { ...lump, id: "again" as never }, summer] })
  it.each<[Household, object, string]>([
    [{ ...start, mortgage: undefined } as unknown as Household, { termName: "5-year" }, "No mortgage is set up"], [start, { rate: 3.99 }, "needs the `balance` and `asOf`"], [start, { balance: 310_000 }, "go together"], [start, { balance: 310_000, asOf: "2026-12-11" }, "after today"],
    [start, { balance: 320_000, asOf: "2026-11-20" }, "newer balance"], [start, { balance: 310_000, asOf: "2026-12-05", rate: 0.1 }, "doesn't look like a mortgage's"], [start, { balance: 310_000, asOf: "2026-12-05", rate: 30 }, "doesn't look like a mortgage's"],
    [start, { balance: 310_000, asOf: "2026-12-05", rate: true }, "`rate` should be"], [start, { balance: true, asOf: "2026-12-05" }, "`balance` should be in dollars"], [start, { renewalDate: "2026-11-01" }, "comes after the balance's date"], [start, { paymentFrom: "2027-01-01" }, "go with `payment`"],
    [start, { payment: 2200, paymentFrom: "2026-11-01" }, "before the balance's date"], [start, { payment: 2200, propertyTax: 2200 }, "less than the payment"], [start, { frequency: "weekly" }, "stay as they are"], [start, { payFrom: "High-Interest Savings" }, "stay as they are"],
    [start, { delete: "Year-end lump sum" }, "isn't deleted"], [start, { extra: "Bonus" }, "should be an object"], [start, { extra: { amount: 100 } }, "needs a `name`"], [start, { extra: { name: "Bonus" } }, "needs its `amount`"],
    [start, { extra: { name: "Bonus", amount: 100, frequency: "daily" } }, "`extra.frequency` should be"], [more, { extra: { name: "Year-end lump sum", enabled: false } }, "2 extra schedules are called"], [start, { extra: { name: "Bonus", amount: 100, enabled: "no" } }, "`extra.enabled` should be true or false"],
    [start, { extra: { name: "Bonus", amount: 100, startDate: "2027-03-01", endDate: "2027-02-01" } }, "before its start"], [more, { extra: { name: "Summer", frequency: "monthly", startDate: "2027-09-15" } }, "before its new start"], [more, { extra: { name: "Summer", frequency: "yearly" } }, "give `frequency` with `startDate`"]
  ])("refuses it (%#)", (h, sent, why) => { expect(refused(h, "update_mortgage", sent)).toContain(why) })
})
