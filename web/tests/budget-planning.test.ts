import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { budgetFor } from "../src/application/budget/budget.ts"
import { countedOnTop, letTheBudgetPlan, onTopWords } from "../src/application/budget/counted-on-top.ts"
import { cutsFor, effectOf, fitOf, planningLess } from "../src/application/budget/fits.ts"
import { spendingLines } from "../src/application/budget/forecast-lines.ts"
import { alreadyCounted, nextPay, untilPayday } from "../src/application/budget/payday.ts"
import {
  addCategory, budgetToBuild, clearBudget, closeChoices, closeMonth, cover, coverChoices, estimateStillSpent, monthToClose, planAsTyped, planFor, planLess, potsOf, removeFromBudget, showUnder, spendFrom, suggestedPlan, useBudget
} from "../src/application/budget/planning.ts"
import { addChoices, billsOver, elsewhereWords, entriesIn, fixedPayments, fixedRows } from "../src/application/budget/rows.ts"
import { unfiledIn } from "../src/application/budget/unfiled.ts"
import type { Dealt, NotDealt } from "../src/application/dealing.ts"
import { householdForecast, outlook } from "../src/application/household-forecast.ts"
import { historyBefore, lastDayOf, lastThreeAverage, placeOf, planRows, plannedIn, typicalMonth } from "../src/contexts/budgeting/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import type { Account, Category, Entry } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { type Day, Days, type Moment, Money } from "../src/shared-kernel/index.ts"
import { pastSpending } from "../src/application/budget/counting.ts"
import { $, account, bill, d, monthly, mortgageOf } from "./support/build.ts"
import { billedAt, budgeted, everyWeeks, homeWith, inside, monthOfBudget, paid, plan, smallHome, top } from "./support/budget.ts"

/* What someone does to a budget, and what the forecast makes of it. Every name and amount is made up. */

const today = d("2026-12-09"), december = d("2026-12-01"), january = d("2027-01-01"), november = d("2026-11-01"), end = lastDayOf(today)
let made = 0
const fresh = () => ({ now: 1 as Moment, id: () => `00000000-0000-4000-8800-${String(++made).padStart(12, "0")}` })
const after = (h: Household, done: Result.Result<Dealt, NotDealt>): Household => Result.getOrThrow(change(h, Result.getOrThrow(done).command))
const says = (done: Result.Result<Dealt, NotDealt>): string => Result.match(done, { onFailure: (e) => `no: ${e.message}`, onSuccess: (x) => x.says })
const planned = (h: Household, c: Category, amount: number, month: Day = today, onlyThisMonth = false) => planFor(h, { category: c.id, amount: $(amount), month, onlyThisMonth }, today, fresh())
const spentIn = (h: Household, month: string) => budgeted(h, Days.toIso(today)).filter((i) => Days.toIso(d(i.day)).startsWith(month)).reduce((n, i) => n + i.amount, 0)
const withAlert = (h: Household, a: Account, dollars: number): Household => ({ ...h, ledger: { ...h.ledger, accounts: h.ledger.accounts.map((x) => (x.id === a.id ? { ...x, lowBalanceAlert: $(dollars) } : x)) } })
const withItems = (h: Household, ...items: ReadonlyArray<ScheduledItem>): Household => ({ ...h, scheduling: { ...h.scheduling, items: [...h.scheduling.items, ...items] } })
const withEntries = (h: Household, ...entries: ReadonlyArray<Entry>): Household => ({ ...h, ledger: { ...h.ledger, entries: [...h.ledger.entries, ...entries] } })
const rowFor = (h: Household, c: Category, month: Day = today) => planRows(budgetFor(h, today)(month)).find((r) => r.node.category.id === c.id)!

describe("the forecast spends the plans", () => {
  it("BU-61: what's left of them this month, each month's after it, and not the estimate", () => {
    const { h, items } = smallHome({ estimate: true }), f = outlook(h, today), s = f.dayToDay!
    expect([[...s.replaced], s.estimate, s.planned, s.leftOfPlans, s.paceExtra]).toEqual([[items.everyday!.id], 65_000, 110_000, 90_500, 0])
    expect(f.items.some((i) => i.source.kind === "scheduled" && i.source.item === items.everyday!.id)).toBe(false)
    expect([spentIn(h, "2026-12"), spentIn(h, "2027-01"), budgeted(h, "2026-12-09")[0]!.day]).toEqual([905, 1055, "2026-12-10"])
  })
  it("BU-77: at the pace so far when that's more", () => {
    const { h, chequing, groceries } = smallHome({ estimate: true }), s = outlook(withEntries(h, paid(chequing, -600, "2026-12-08", groceries)), today).dayToDay!
    expect([s.leftOfPlans, s.paceExtra]).toEqual([45_500, Math.trunc(82_500 * 22 / 9) - 45_500])
  })
  it("BU-62, BU-63: the rest of the estimate still counts, and all of it where nothing's planned", () => {
    const home = smallHome({ estimate: true }), { fun, h, groceries, hobbies } = home, only = [groceries, hobbies].reduce((so, c) => after(so, planned(so, c, 0)), after(h, planned(h, fun, 20)))
    expect([outlook(only, today).dayToDay!.notPlanned, spentIn(only, "2027-02")]).toEqual([63_000, 650 - 45])
    // A refund leaves as much more to spend, once.
    const left = (h: Household) => ((s) => s.leftOfPlans + s.notPlannedNow)(outlook(h, today).dayToDay!)
    const { chequing } = home, bought = withEntries(only, paid(chequing, -40, "2026-12-07", hobbies))
    expect(left(withEntries(bought, paid(chequing, 10, "2026-12-08", fun))) - left(bought)).toBe(1_000)
    expect(spendingLines(only, today).map((l) => l.text)).toEqual([
      "Day-to-day spending follows your budget: the $20 left of December's $20 plan, then each month's plan, from Chequing.",
      "Your plans cover $20 of your $650-a-month estimate, so the other $630 is still counted. Plan more on the Budget, or lower the estimate on Scheduled."])
    const none = [fun, groceries, hobbies].reduce((so, c) => after(so, removeFromBudget(so, c.id, january, today)), h)
    expect([spentIn(none, "2027-01"), spendingLines(none, today).at(-1)!.text]).toEqual([0, "January has no day-to-day plan yet, so it spends your estimate, as does any later month with none."])
  })
  it("BU-64: a month planned at nothing on purpose spends nothing", () => {
    const { fun, groceries, h, hobbies } = smallHome({ estimate: true }), gone = [fun, groceries, hobbies].reduce((so, c) => after(so, planned(so, c, 0, today, true)), h)
    expect([spentIn(gone, "2026-12"), spentIn(gone, "2027-01"), outlook(gone, today).dayToDay?.replaced.size]).toEqual([0, 1055, 1])
  })
  it("BU-65: one-time spending stays, on top or out of the plan it's under", () => {
    const { chequing, fun, h } = smallHome({ estimate: true }), on = (x: Household) => outlook(x, today).daily.get(chequing.id)![d("2027-01-31") - today]!
    const trip = (category?: Category) => bill("Trip", 2000, { ...monthly(1), recurrence: { kind: "once", on: d("2027-01-10") } }, chequing, { isEstimate: true, ...(category ? { category: category.id } : {}) })
    expect([on(h) - on(withItems(h, trip())), on(h) - on(withItems(h, trip(fun)))]).toEqual([200_000, 180_000])
  })
  it("BU-66: what's left on the month's last day is spent the day after", () => {
    const { h } = smallHome({ estimate: true }), last = "2026-12-31", then = { ...h, ledger: { ...h.ledger, accounts: h.ledger.accounts.map((a) => ({ ...a, known: { ...a.known, day: d(last) } })) } }
    const f = householdForecast(then, d(last)), mine = f.items.filter((i) => i.source.kind === "budget" && i.id < `budget|${january}`)
    expect([f.dayToDay!.leftOfPlans > 0, -Money.sum(mine.map((i) => i.amount)), new Set(mine.map((i) => i.day))]).toEqual([true, f.dayToDay!.leftOfPlans, new Set([january])])
  })
  it("BU-70: from the chosen account, whatever the estimates do, and the app's own when that's gone", () => {
    const { chequing, h, items, savings } = smallHome({ estimate: true }), chosen = after(h, spendFrom(h, savings.id))
    const without = { ...chosen, scheduling: { items: chosen.scheduling.items.filter((i) => i.id !== items.everyday!.id) } }, gone = { ...chosen, ledger: { ...chosen.ledger, accounts: chosen.ledger.accounts.filter((a) => a.id !== savings.id) } }
    expect([h, chosen, without, gone].map((x) => outlook(x, today).dayToDay!.account)).toEqual([chequing.id, savings.id, savings.id, chequing.id])
    expect(says(spendFrom(h, savings.id))).toBe("Day-to-day spending comes out of Savings in the forecast.")
  })
})

describe("whether the plan fits", () => {
  const { chequing, fun, groceries, h, hobbies } = smallHome({ estimate: true }), fit = (x: Household) => fitOf(x, x.ledger.accounts.find((a) => a.id === chequing.id)!, end, today)!
  it("says what's in the way, and offers only a cut that works", () => {
    expect([fit(h).fit.kind, fit(withAlert(h, chequing, 1900)).fit.kind, fit(withAlert(h, chequing, 2500)).fit.kind]).toEqual(["fits", "notPlannedYet", "notFromSpending"])
    const short = withAlert(h, chequing, 1800), found = fit(short)
    if (found.fit.kind !== "tooMuch") throw new Error(found.fit.kind)
    const cuts = cutsFor(short, budgetFor(short, today)(today), found.fit.by), less = after(short, planLess(short, december, cuts))
    expect([found.low.balance < 180_000, found.fit.by % 1000, Money.sum(cuts.map((c) => c.amount)) === found.fit.by, fit(less).fit.kind, plannedIn(less.budget, groceries.id, january)]).toEqual([true, 0, true, "fits", 60_000])
  })
  it("offers no more than it takes until payday when some of the plan is for a bill due after it", () => {
    const daily = account("Chequing", 1000, "2026-12-09"), food = top("Food"), box = bill("Vegetable box", 100, monthly(21), daily, { category: food.id }), payday = d("2026-12-15")
    const offers = [860, 900, 950].map((alert) => {
      const home = withAlert(homeWith({ accounts: [daily], categories: [food], items: [box], plans: [plan(food, 600)] }), daily, alert), { fit } = fitOf(home, home.ledger.accounts[0]!, payday, today)!
      if (fit.kind !== "tooMuch") return fit.kind
      return [fit.by, fitOf(after(home, planLess(home, december, cutsFor(home, budgetFor(home, today)(today), fit.by))), { ...daily, lowBalanceAlert: $(alert) }, payday, today)!.fit.kind]
    })
    // Not the whole $500 that's left of it.
    expect(offers).toEqual([[4000, "fits"], [18_000, "fits"], [34_000, "fits"]])
  })
  it("BU-76: bills are bills, also when it's going fast; and any cut on offer works", () => {
    const fast = withEntries(h, paid(chequing, -600, "2026-12-08", groceries))
    expect(fit(withAlert(fast, chequing, 2500)).fit.kind).toBe("notFromSpending")
    const big = after(fast, planned(fast, groceries, 3000, today, true))
    for (const alert of [600, 1000, 1400, 1800]) {
      const x = withAlert(big, chequing, alert), { fit: found } = fit(x)
      if (found.kind === "tooMuch") expect(fit(after(x, planLess(x, december, cutsFor(x, budgetFor(x, today)(today), found.by)))).fit.kind).toBe("fits")
    }
  })
  it("BU-75: never takes off more than was asked, nor what covering moved in", () => {
    const thin = ([[groceries, 1100], [fun, 49], [hobbies, 46]] as const).reduce((so, [c, n]) => after(so, planned(so, c, n, today, true)), h)
    expect(Money.sum(cutsFor(thin, budgetFor(thin, today)(today), $(10)).map((c) => c.amount))).toBe(1000)
    const { h: base, ...of } = smallHome(), b = monthOfBudget(base, "2026-12-09"), covered = after(base, cover(base, b, rowFor(base, of.fun), { from: of.groceries.id, name: "Groceries", left: undefined, amount: $(300) }, fresh()))
    const total = (x: Household) => budgetFor(x, today)(today).planned, cuts = cutsFor(covered, budgetFor(covered, today)(today), $(600)), less = Result.getOrThrow(change(covered, planningLess(covered, december, cuts)))
    expect([Money.sum(cuts.map((c) => c.amount)), total(covered) - total(less), plannedIn(less.budget, of.fun.id, december) >= 30_000]).toEqual([60_000, 60_000, true])
  })
  it("shows what a plan does as it's typed", () => {
    const typed = (amount: number) => effectOf(h, planAsTyped({ category: groceries.id, amount: $(amount), month: december, onlyThisMonth: false }), chequing.id, december, today)
    const more = typed(900)!
    expect([more.after.balance < more.before.balance || more.before.day < january, more.by, typed(600)]).toEqual([true, lastDayOf(january), undefined])
  })
})

describe("planning", () => {
  it("BU-57, BU-58: from full months only", () => {
    const { groceries, h } = smallHome(), months = (month: Day) => historyBefore(pastSpending(h), [groceries.id], month, today)
    for (const m of [december, january, d("2027-02-01")]) expect([months(m).map((x) => x.spent), lastThreeAverage(months(m)), typicalMonth(months(m))]).toEqual([[58_000, 62_000, 55_000], 58_333, 58_000])
    expect(suggestedPlan(h, groceries.id, december, today)).toBe(59_000)
  })
  it("says when the forecast begins to follow it, and how much of the estimate is left", () => {
    const { fun, groceries, h, hobbies } = smallHome({ estimate: true }), cleared = after(h, Result.map(clearBudget(h, today, today), (c) => c.dealt))
    expect([says(planned(cleared, fun, 20)), says(planned(cleared, groceries, 700)), says(planned(h, fun, 20))]).toEqual([
      "Planned $20 for Fun a month from December. Cash flow now follows your budget. Your plans cover $20 of your $650-a-month estimate, so the other $630 is still counted.",
      "Planned $700 for Groceries a month from December. Cash flow now spends your budget's plan instead of your $650-a-month spending estimate.", "Planned $20 for Fun a month from December."])
    const b = budgetFor(cleared, today)(december), still = (amount: number, onlyThisMonth = false) => estimateStillSpent(cleared, b, { category: hobbies.id, amount: $(amount), onlyThisMonth }, today)
    expect([still(100), still(650), still(0), still(0, true)]).toEqual([65_000, undefined, 65_000, undefined])
  })
  it("BU-78: only the estimates that run in that month", () => {
    const { chequing, fun, h } = smallHome(), ends = bill("Spending", 1000, { ...monthly(8), end: { kind: "on", day: d("2026-12-31") } }, chequing, { isEstimate: true })
    const grows = bill("Shop", 400, monthly(8), chequing, { isEstimate: true, rises: { rate: 0.1, from: d("2026-01-01") } })
    const still = (x: Household) => estimateStillSpent(x, budgetFor(x, today)(january), { category: fun.id, amount: $(-1000 + 100), onlyThisMonth: false }, today)
    expect([still(withItems(h, ends)), still(withItems(h, grows))]).toEqual([undefined, 44_000])
  })
  it("BU-59: built from what was spent, with a cushion only from then on", () => {
    const { food, groceries, h } = smallHome(), { cushion, months, suggestions } = budgetToBuild(h, today, today), foodPlan = suggestions.find((s) => s.category.id === food.id)!
    expect([foodPlan.amount, foodPlan.covers.includes(groceries.id), months, cushion]).toEqual([58_000, true, [d("2026-09-01"), d("2026-10-01"), november], Math.floor(Money.sum(suggestions.map((s) => s.amount)) / 10_000) * 1000])
    const built = after(h, useBudget(h, suggestions.map((s) => ({ ...s, category: s.category.id })), $(150), today, today, fresh())), c = built.ledger.categories.find((x) => x.name === "Cushion")!
    expect([november, december, january].map((m) => plannedIn(built.budget, c.id, m))).toEqual([0, 15_000, 15_000])
    expect([plannedIn(built.budget, groceries.id, november), plannedIn(built.budget, groceries.id, december), rowFor(built, food).spent]).toEqual([60_000, 0, 15_000])
  })
  it("uses the cushion that's there, however it's written, and takes the plans of what's archived", () => {
    const { fun, groceries, h: base } = smallHome(), old = top("CUSHION"), h: Household = {
      ...base, budget: { plans: [...base.budget.plans.map((p) => (p.category === fun.id ? { category: fun.id, monthly: $(0), only: { "2027-02": $(100) } } : p)), plan(old, 40)] },
      ledger: { ...base.ledger, categories: [...base.ledger.categories.map((c) => (c.id === fun.id ? { ...c, archived: true } : c)), old] }
    }
    const { cushion, suggestions } = budgetToBuild(h, today, today), built = after(h, useBudget(h, suggestions.map((s) => ({ ...s, category: s.category.id })), $(150), today, today, fresh()))
    expect([cushion, suggestions.some((s) => s.category.id === old.id || s.category.id === fun.id), built.ledger.categories.length]).toEqual([4000, false, h.ledger.categories.length])
    expect([plannedIn(built.budget, old.id, december), plannedIn(built.budget, fun.id, d("2027-02-01")), plannedIn(built.budget, groceries.id, november)]).toEqual([15_000, 0, 60_000])
  })
  it("offers no plan for what's archived or planned from bills, wherever it's shown", () => {
    const chequing = account("Chequing", 2000, "2026-12-09"), home = top("Home"), [power, repairs] = [inside(home, "Power"), inside(home, "Repairs")], gone = top("Old hobby", { archived: true })
    const hydro = bill("City Hydro", 120, monthly(9), chequing, { category: power.id }), spent = (c: Category, dollars: number) => ["2026-09-04", "2026-10-04", "2026-11-04", "2026-12-04"].map((on) => paid(chequing, -dollars, on, c))
    const base = homeWith({ accounts: [chequing], categories: [home, power, repairs, gone], items: [hydro], billing: [billedAt(hydro, 120)], entries: [...spent(power, 120), ...spent(repairs, 45), ...spent(gone, 30)] })
    const h = after(base, showUnder(base, power.id, "dayToDay")), { suggestions } = budgetToBuild(h, today, today)
    expect(suggestions.map((s) => [s.category.name, s.amount, s.covers])).toEqual([["Home", 5000, [home.id, repairs.id]]])
    expect(says(useBudget(h, suggestions.map((s) => ({ ...s, category: s.category.id })), $(0), today, today, fresh()))).toBe("Planned $50 a month for day to day.")
  })
  it("a plan made only by closing a month is spent too", () => {
    const chequing = account("Chequing", 2000, "2026-12-09"), cushion = top("Cushion"), h = homeWith({ accounts: [chequing], categories: [cushion], items: [], entries: [paid(chequing, -40, "2026-11-04", cushion)] })
    const b = budgetFor(h, today)(november), closed = after(h, closeMonth(h, { ...b, left: $(90) }, { name: "December's Cushion", to: { kind: "plan", category: cushion.id } }, fresh()))
    expect([h, closed].map((x) => outlook(x, today).dayToDay?.leftOfPlans)).toEqual([undefined, 9000])
  })
  it("a plan below what covering moved into it says what stays", () => {
    const { chequing, fun, groceries, h } = smallHome(), over = withEntries(h, paid(chequing, -500, "2026-12-08", fun)), row = rowFor(over, fun), b = budgetFor(over, today)(december)
    const choice = coverChoices(b, row, today).find((c) => c.from === groceries.id)!, covered = after(over, cover(over, b, row, choice, fresh()))
    expect(plannedIn(covered.budget, fun.id, december)).toBe(50_000)
    expect([says(planned(covered, fun, 20)), says(planned(covered, fun, 20, today, true)), says(planned(covered, fun, 400))]).toEqual([
      "Planned $20 for Fun a month from December. December itself keeps $300: covering and closing moved $300 into it, and that stays.",
      "Fun is planned at $300 for December: covering and closing moved $300 into it, and that stays.", "Planned $400 for Fun a month from December."])
    expect([december, january].map((m) => plannedIn(after(covered, planned(covered, fun, 20)).budget, fun.id, m))).toEqual([30_000, 2000])
  })
  it("a regular payment makes a category fixed, whenever it begins or ends", () => {
    const chequing = account("Chequing", 2000, "2026-12-09"), [lessons, club] = [top("Lessons"), top("Club")]
    const ending = bill("Lessons", 50, { ...monthly(5), start: d("2026-09-01"), end: { kind: "on", day: d("2026-12-31") } }, chequing, { category: lessons.id })
    const h = homeWith({ accounts: [chequing], categories: [lessons, club], items: [ending, bill("Club", 30, { ...monthly(5), start: d("2027-02-01") }, chequing, { category: club.id })], entries: [] })
    const sections = (m: Day) => budgetFor(h, today)(m).nodes.map((n) => n.section)
    expect([november, december, january].map(sections)).toEqual([["fixed", "fixed"], ["fixed", "fixed"], ["fixed", "fixed"]])
  })
  it("BU-23: building one leaves what's inside a group where it was in the months behind", () => {
    const chequing = account("Chequing", 2000, "2026-12-09"), fun = top("Fun"), classes = inside(fun, "Classes"), item = bill("Class", 45, { ...monthly(2), start: d("2026-09-01") }, chequing, { category: classes.id })
    const h = homeWith({
      accounts: [chequing], categories: [fun, classes], items: [item], entries: [paid(chequing, -45, "2026-11-02", classes, { item: item.id, nominal: d("2026-11-02") }), paid(chequing, -150, "2026-11-10", fun)],
      plans: [plan(fun, 200), plan(classes, 300, { since: "2026-12", history: { "0000-00": $(50) } })]
    })
    const inNovember = (x: Household) => budgetFor(x, today)(november).nodes.map((n) => [n.category.name, n.section, n.planned]), was = inNovember(h)
    const built = after(h, useBudget(h, budgetToBuild(h, today, today).suggestions.map((s) => ({ ...s, category: s.category.id })), Money.zero, today, today, fresh()))
    expect([was, inNovember(built)]).toEqual([[["Fun", "dayToDay", 20_000], ["Classes", "fixed", 5000]], was])
  })
  it("BU-60: clearing takes the day-to-day plans and nothing else", () => {
    const { gym, h, insurance } = smallHome({ estimate: true }), clearing = Result.getOrThrow(clearBudget(h, today, today)), now = after(h, Result.succeed(clearing.dealt)), b = budgetFor(now, today)(today)
    expect([b.planned, plannedIn(now.budget, gym.id, december), plannedIn(now.budget, insurance.id, december), outlook(now, today).dayToDay, budgetFor(now, today)(november).planned]).toEqual([0, 5000, 10_000, undefined, 110_000])
    expect(clearing.dealt.says).toBe("Cleared 3 day-to-day plans from December on. Cash flow and the Calendar go back to your $650-a-month spending estimate on Scheduled.")
    const { h: bare } = smallHome()
    expect(Result.getOrThrow(clearBudget(bare, today, today)).after).toContain("look better than they should")
    // One that's archived, with a plan only for February.
    const { fun, h: base } = smallHome(), february = d("2027-02-01"), archived: Household = {
      ...base, budget: { plans: base.budget.plans.map((p) => (p.category === fun.id ? { category: fun.id, monthly: $(0), only: { "2027-02": $(100) } } : p)) },
      ledger: { ...base.ledger, categories: base.ledger.categories.map((c) => (c.id === fun.id ? { ...c, archived: true } : c)) }
    }
    const inFebruary = (x: Household) => budgetFor(x, today)(february).nodes.find((n) => n.category.id === fun.id)?.planned
    expect([inFebruary(archived), inFebruary(after(archived, Result.map(clearBudget(archived, today, today), (c) => c.dealt))) ?? 0]).toEqual([10_000, 0])
  })
  it("BU-79: a new category goes where it says, by a name that's free", () => {
    const { food, fun, h, insurance } = smallHome(), add = (name: string, parent?: Category, dollars = 0) => addCategory(h, { name, parent: parent?.id, plan: $(dollars), month: december }, today, fresh())
    const place = (done: ReturnType<typeof add>, name: string) => {
      const now = after(h, done), c = now.ledger.categories.find((x) => x.name === name)!
      return { ...placeOf(budgetFor(now, today)(december), c.id), planned: plannedIn(now.budget, c.id, december), before: plannedIn(now.budget, c.id, november) }
    }
    expect([place(add(" Pet care ", fun), "Pet care"), place(add("Pet care", fun, 80), "Pet care"), place(add("Pet care"), "Pet care"), place(add("Snacks", food), "Snacks"), place(add("Car wash", insurance, 20), "Car wash")]).toEqual([
      { kind: "shares", holder: "Fun", planned: 0, before: 0 }, { kind: "ownRow", planned: 8000, before: 0 }, { kind: "notInBudget", planned: 0, before: 0 }, { kind: "notInBudget", planned: 0, before: 0 },
      { kind: "elsewhere", section: "setAside", setBy: undefined, planned: 2000, before: 0 }])
    expect([says(add("  ")), says(add("groceries", food)), says(add("Food", food)), says(add("food")), says(add("Pets", food, -1))]).toEqual([
      "no: Give it a name.", "no: Food already has Groceries.", "no: That's the name of the group itself.", "no: There's already a group called Food.", "no: A plan can't be less than $0."])
  })
})

describe("covering and closing", () => {
  it("BU-38, BU-39: from what has room, or from next month", () => {
    const { chequing, fun, groceries, h: base } = smallHome(), h = withEntries(base, paid(chequing, -250, "2026-12-08", fun)), b = budgetFor(h, today)(today), choices = coverChoices(b, rowFor(h, fun), today)
    expect(choices.map((c) => [c.name, c.amount])).toEqual([["Groceries", 5000], ["Hobbies", 5000], ["January's Fun", 5000]])
    const from = after(h, cover(h, b, rowFor(h, fun), choices[0]!, fresh())), next = after(h, cover(h, b, rowFor(h, fun), choices[2]!, fresh())), yours = (x: Household, m: Day) => budgetFor(x, today)(m).yoursToSpend
    expect([rowFor(from, fun).left, rowFor(from, groceries).planned, yours(from, today) - yours(h, today)]).toEqual([0, 55_000, 0])
    expect([yours(next, today) - yours(h, today), yours(next, january) - yours(h, january), rowFor(next, fun, january).planned]).toEqual([5000, -5000, 15_000])
    expect([says(cover(h, b, rowFor(h, fun), choices[0]!, fresh())), says(cover(h, b, rowFor(h, fun), choices[2]!, fresh()))]).toEqual(["Covered $50 of Fun from Groceries.", "Covered $50 of Fun from January's plan."])
  })
  it("BU-41: closing last month, pots that are short first", () => {
    const { h, insurance } = smallHome(), b = monthToClose(h, today)!, choices = closeChoices(h, b.month, b.left, today)
    expect([b.month, choices.map((c) => [c.name, c.before, c.after - c.before, c.short?.amount])]).toEqual([november, [["Car insurance", 40_000, b.left, 50_000], ["December's day to day", budgetFor(h, today)(today).yoursToSpend, b.left, undefined]]])
    const closed = after(h, closeMonth(h, b, choices[0]!, fresh())), pot = (x: Household) => potsOf(x, today, today).find((p) => p.category.id === insurance.id)!
    expect([monthToClose(closed, today), budgetFor(closed, today)(november).left, pot(closed).balance, pot(h).due?.needed]).toEqual([undefined, 0, 40_000 + b.left, 26_667])
    expect(says(closeMonth(h, b, choices[1]!, fresh()))).toBe(`Closed November: ${Money.formatMoney(b.left, { decimals: false })} went to December's day to day.`)
    // A pot that began after the month still gets what's put in it.
    const younger = { ...h, budget: { ...h.budget, plans: h.budget.plans.map((p) => (p.category === insurance.id ? { ...p, potStart: december } : p)) } }
    expect(pot(after(younger, closeMonth(younger, b, choices[0]!, fresh()))).balance - pot(younger).balance).toBe(b.left)
    expect(closeChoices(h, b.month, $(-150), today).map((c) => c.name)).toEqual(["December's day to day"])
  })
})

describe("what's in the month", () => {
  it("BU-55: until payday, today's share of what's left", () => {
    const { h, items } = smallHome(), u = untilPayday(h, today)!, { left } = budgetFor(h, today)(today)
    expect([nextPay(h, today), u.days, u.toSpend, u.perDay, u.goingOut, u.toSavings]).toEqual([{ day: d("2026-12-15"), amount: 300_000 }, 6, Math.trunc(left * 6 / 23), Math.trunc(Math.trunc(left * 6 / 23) / 6), [], 0])
    expect(untilPayday({ ...h, scheduling: { items: h.scheduling.items.filter((i) => i.id !== items.pay.id) } }, today)).toBeUndefined()
  })
  it("BU-56: goes, or go", () => {
    const out = (...of: ReadonlyArray<readonly [string, number]>) => of.map(([name, n]) => ({ name, amount: $(n) }))
    expect([alreadyCounted({ goingOut: [], toSavings: $(800) }), alreadyCounted({ goingOut: out(["Rent", 1450], ["Phone", 80], ["Water", 20]), toSavings: $(800) }), alreadyCounted({ goingOut: [], toSavings: $(0) }), alreadyCounted({ goingOut: out(["Rent", 1450]), toSavings: $(0) })]).toEqual([
      "The $800 to savings goes out before then and is already counted.", "Rent ($1,450), Phone ($80) and the $800 to savings go out before then and are already counted.", "Nothing fixed goes out before then.",
      "Rent ($1,450) goes out before then and is already counted."])
  })
  it("BU-35, BU-36: bills add up to their section, and a payment is one line", () => {
    const { h } = smallHome(), b = budgetFor(h, today)(today), rows = fixedRows(h, today, b)
    expect(rows.map((r) => [r.path, r.paid, r.toCome, r.setBy, r.next === undefined ? undefined : Days.toIso(r.next)])).toEqual([["Phone", 8000, 0, "Set by its payment", undefined], ["Gym", 0, 5000, "Planned at $50", "2026-12-21"]])
    expect([Money.sum(rows.map((r) => Money.add(r.paid, r.toCome))) === b.fixed, fixedPayments(h, today, b).map((p) => [p.name, p.isPaid, p.amount])]).toEqual([true, [["Phone", true, 8000], ["Gym", false, 4500]]])
  })
  it("BU-33: what's inside a row and shows elsewhere is named, and Add a category says what sets it", () => {
    const chequing = account("Chequing", 2000, "2026-12-09"), home = top("Home"), insurance = inside(home, "Insurance"), supplies = inside(home, "Supplies")
    const h = homeWith({ accounts: [chequing], categories: [home, insurance, supplies], plans: [plan(home, 150)], items: [bill("Acme Insurance", 230, monthly(20), chequing, { category: insurance.id })] }), b = budgetFor(h, today)(today)
    expect([elsewhereWords(rowFor(h, home)), addChoices(h, b, new Set()).map((c) => [c.path, c.under, c.note])]).toEqual(["Insurance is under Bills and fixed.", [
      ["Home › Insurance", "Under Bills and fixed", "Insurance is under Bills and fixed. Its monthly payment to Acme Insurance sets its plan."], ["Home › Supplies", "Sharing a plan", "Supplies shares Home's plan. Give it one of its own:"]]])
  })
  it("BU-37: a bill that came in high", () => {
    const { chequing, h, items, phone } = smallHome(), more = withEntries({ ...h, ledger: { ...h.ledger, entries: h.ledger.entries.filter((e) => e.kind !== "recorded" || !e.postings.some((p) => p.to === "account" && p.settles?.item === items.phone.id)) } },
      paid(chequing, -92, "2026-12-05", phone, { item: items.phone.id, nominal: d("2026-12-05") }))
    expect([billsOver(h, budgetFor(h, today)(today)), billsOver(more, budgetFor(more, today)(today))]).toEqual([[], [{ item: items.phone.id, category: phone.id, name: "Phone", paid: 9200, expected: 8000 }]])
  })
  it("a row's entries add up to it, and what isn't filed has a guess", () => {
    const { groceries, h, hobbies } = smallHome({ estimate: true }), r = rowFor(h, hobbies), all = entriesIn(h, today, december, new Set(r.categories))
    expect([Money.sum(all.map((e) => e.out)), r.spent + r.scheduled, unfiledIn(h, today).map((u) => [u.row.payee, u.amount, u.guess])]).toEqual([4500, 4500, [["corner store ", 3000, groceries.id]]])
  })
  it("one that's filed in part has no guess, as filing the whole would move that part too", () => {
    const { chequing, groceries, h, phone } = smallHome(), one = paid(chequing, -100, "2026-12-08")
    if (one.kind !== "recorded") throw new Error("not a recorded one")
    const [side] = one.postings, split = { ...one, postings: [side!, { to: "category" as const, category: phone.id, amount: $(80) }, { to: "unfiled" as const, amount: $(20) }] }
    const guessed = (e: Entry) => unfiledIn(withEntries(h, paid(chequing, -5, "2026-11-20", groceries), e), today).filter((u) => u.row.entry === e.id).map((u) => [u.amount, u.guess])
    expect([guessed(one), guessed(split)]).toEqual([[[10000, groceries.id]], [[2000, undefined]]])
  })
})

describe("a mortgage payment that nothing can split", () => {
  it("is planned whole, and once: it's one of the regular payments too, and nothing is due any more once $0 is owed", () => {
    const chequing = account("Chequing", 4000, "2026-12-09"), house = account("Mortgage", 0, "2026-12-09", { kind: "mortgage", includeInCash: false }), home = top("Mortgage", { role: "mortgage" })
    const plannedWith = (day: number, isPaid: boolean, more: Partial<Parameters<typeof homeWith>[0]> = {}) => {
      const due = bill("Mortgage payment", 1500, monthly(day), chequing, { category: home.id }), on = `2026-12-${String(day).padStart(2, "0")}`
      const h: Household = { ...homeWith({ accounts: [chequing, house], categories: [home], items: [due], entries: isPaid ? [paid(chequing, -1500, on, home, { item: due.id, nominal: d(on) })] : [], ...more }), mortgage: { ...mortgageOf(house, chequing, { paymentSchedule: monthly(day) }), paymentRuleID: due.id } }
      const node = budgetFor(h, today)(today).nodes.find((n) => n.category.id === home.id)!
      return [node.section, node.planned]
    }
    expect([plannedWith(1, true), plannedWith(20, false), plannedWith(1, true, { plans: [plan(home, 200)] })]).toEqual([["fixed", 150_000], ["fixed", 0], ["fixed", 150_000]])
  })

  it("isn't day to day in the months a forecast spends either, so no more than the payment leaves", () => {
    const chequing = account("Chequing", 4000, "2026-12-09"), house = account("Mortgage", -300_000, "2026-12-09", { kind: "mortgage", includeInCash: false }), home = top("Mortgage", { role: "mortgage" }), food = top("Food")
    const h: Household = { ...homeWith({ accounts: [chequing, house], categories: [home, food], items: [], plans: [plan(home, 2000), plan(food, 300)] }), mortgage: mortgageOf(house, chequing, { paymentSchedule: monthly(1) }) }
    expect(budgetFor(h, today)(d("2027-02-01")).nodes.find((n) => n.category.id === home.id)!.section).toBe("fixed")
    expect(spentIn(h, "2027-02")).toBe(300)
  })
})

describe("counted on top", () => {
  it("BU-73, BU-74: says why, and lets the budget plan it", () => {
    const { chequing, fun, groceries, h: base, phone } = smallHome({ estimate: true })
    const takeout = bill("Takeout", 150, everyWeeks(1, "2026-12-04"), chequing, { category: phone.id, isEstimate: true }), club = bill("Club", 260, monthly(20), chequing, { category: fun.id }), small = bill("Cinema", 20, monthly(20), chequing, { category: fun.id })
    const daily = after(base, showUnder(base, fun.id, "dayToDay")), soon = bill("Snacks", 90, { ...monthly(20), start: d("2027-01-05") }, chequing, { isEstimate: true }), h = withItems(daily, takeout, club, small, soon), all = countedOnTop(h, today)
    expect([takeout, club, small, soon].map((i) => { const why = all.get(i.id); return why && onTopWords(why, today) })).toEqual([
      "Counted on top of your budget: filed under Phone, a bill", "Counted on top of your budget: not marked as an estimate, and more than the $200 plan for Fun", undefined, "Counted on top of your budget: starts Jan 5, 2027"])
    const done = letTheBudgetPlan(h, takeout, all.get(takeout.id)!, groceries.id, today), now = Result.getOrThrow(change(h, done.command))
    expect([countedOnTop(now, today).has(takeout.id), outlook(now, today).dayToDay!.replaced.has(takeout.id), done.says]).toEqual([false, true, "Your budget plans Takeout now: it's filed under Groceries. Cash flow spends your day-to-day plans instead of it."])
    const kept = Result.getOrThrow(change(h, { domain: "scheduling", command: { kind: "editItem", item: takeout.id, today, edit: { keptWithBudget: true } } }))
    expect(countedOnTop(kept, today).has(takeout.id)).toBe(false)
    // An estimate that would be planned by the budget stays on top as well, once that's been asked for.
    const { h: home, items } = smallHome({ estimate: true }), on = Result.getOrThrow(change(home, { domain: "scheduling", command: { kind: "editItem", item: items.everyday!.id, today, edit: { keptWithBudget: true } } }))
    expect([home, on].map((x) => outlook(x, today).dayToDay!.replaced.size)).toEqual([1, 0])
  })
})
