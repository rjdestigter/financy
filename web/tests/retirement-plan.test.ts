import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { earliestStop, foundRoom, foundStop, moneyLasts, roomToSpend } from "../src/application/retirement/helpers.ts"
import { planOf } from "../src/application/retirement/plan-ahead.ts"
import { allMoney, planView } from "../src/application/retirement/plan-view.ts"
import { added, changedPlan, extraSpending, forLife, incomeWithNoEnd, jobsEndedAt, lumpMoved, movedTo, onDay, spendingWithNoEnd, type Tried, withTheHome } from "../src/application/retirement/trying.ts"
import { change, type Household, plannedIn } from "../src/contexts/household/index.ts"
import { ageOn, birthday, retireDay } from "../src/contexts/retirement/index.ts"
import { placedOn, type ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { Days, Money, type ScheduledItemId } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, income, ledger, monthly, row, settling } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* What the Plan screen shows of the sample household, moving what's on its timeline, and its two helpers. */

const today = d("2026-12-07")
let made = 0
const id = () => `20000000-0000-4000-9000-${String(++made).padStart(12, "0")}`
const having = (h: Household, tried: Tried | undefined): Household => Result.getOrThrow(change(h, tried!.command))
const item = (h: Household, name: string): ScheduledItem => h.scheduling.items.find((i) => i.name === name)!
const endOf = (h: Household, name: string) => item(h, name).schedule.end
const ending = (iso: string) => ({ kind: "on", day: d(iso) })
const withoutSale = (h: Household): Household => having(h, changedPlan(h, "", ({ homeSale: _, ...plan }) => plan))

describe("what the plan shows", () => {
  it("RI-64: only the returns decide whether it lasts without selling the home", () => {
    const h = withoutSale(demo()), plan = planOf(h)!
    expect([ageOn(plan.birth, retireDay(plan)), Days.toIso(retireDay(plan))]).toEqual([62, "2049-05-01"])
    expect((["conservative", "expected", "optimistic"] as const).map((s) => planView(h, today, s)!.runsOut === undefined)).toEqual([false, true, true])
  }, 30_000)
  it("counts every account in one answer, and says when it runs out and comes back", () => {
    const h = demo(), view = planView(h, today, "expected")!, last = view.years.at(-1)!
    expect([view.runsOut, view.question, view.gaps]).toEqual([undefined, undefined, []])
    expect([view.leftAtEnd, last.age]).toEqual([allMoney(last), 92])
    // Months are drawn through the birthday after the last age. The first is today, with what's in the accounts now.
    expect([view.river.bands.length, view.river.ages.length - 1, view.river.totals[0]]).toEqual([
      h.ledger.accounts.filter((a) => ["chequing", "savings", "investment"].includes(a.kind)).length, (2080 - 2026) * 12 + 4 - 12, [...view.byAge[0]!.balances.values()].reduce<number>((n, c) => n + c, 0) - h.ledger.accounts.filter((a) => !["chequing", "savings", "investment"].includes(a.kind)).reduce((n, a) => n + (view.byAge[0]!.balances.get(a.id) ?? 0), 0)
    ])
    expect(view.worth).toHaveLength(241)
    expect(view.worth.every((w) => w.net === w.cash + w.invested + w.assets - w.owed)).toBe(true)
  }, 30_000)

  it("what's saved for retirement goes in, comes out and grows until work stops", () => {
    const h = demo(), { flows, saved } = planView(h, today, "expected")!
    expect(saved.map((s) => h.ledger.accounts.find((a) => a.id === s.account)!.name)).toEqual(["TFSA", "RRSP", "Group RRSP"])
    for (const s of saved) expect(Math.abs(s.now + s.goingIn - s.takenOut + s.growth - s.then)).toBeLessThanOrEqual(1)
    expect(saved.map((s) => s.goingIn - s.takenOut)).toEqual(saved.map((s) => Money.sum(flows.filter((f) => f.account === s.account).map((f) => f.total))))
    expect(saved.every((s) => s.thenInTodays < s.then)).toBe(true)
  }, 30_000)

  it("RI-65: a bar for everything that repeats, by its own dates", () => {
    const h = demo(), { bars, sale } = planView(h, today, "expected")!, bar = (name: string) => bars.find((b) => b.name === name)!
    expect(bar("Prairie Ridge Engineering")).toMatchObject({ isIncome: true, to: d("2049-04-30"), ends: { least: 40, most: 93 }, note: "Take-home pay" })
    expect(bar("Prairie Ridge Engineering").starts).toBeUndefined()
    expect([bar("CPP").starts, bar("Old Age Security").starts, bar("CPP").to]).toEqual([{ least: 60, most: 70 }, { least: 65, most: 70 }, undefined])
    expect([bar("Home sold").from, bar("Rent").from, bar("Rent").monthly, bar("Home sold").monthly]).toEqual([sale!.day, sale!.day, $(3800), sale!.proceedsToday])
    expect([bar("Enmax").note, bar("Enmax").ends, bar("Mortgage").note, bar("Car loan payment").note]).toEqual(["Until the home's sold", undefined, "Until it's paid off", "Until it's paid off"])
    expect([bar("Little Explorers Daycare").ends === undefined, bar("Telus").to, bar("Telus").hasNoEnd]).toEqual([false, undefined, true])
    expect(bars.findIndex((b) => !b.isIncome)).toBeGreaterThan(bars.findLastIndex((b) => b.isIncome))
    const transfers = new Set(h.scheduling.items.filter((i) => i.flow.kind === "transfer" && i.sizing).map((i) => i.id))
    expect(bars.some((b) => b.of.kind === "item" && transfers.has(b.of.item))).toBe(false)
  }, 30_000)
})

describe("moving what's on the timeline", () => {
  const moving = (h: Household, name: string, edge: "start" | "end", age: number): Household => {
    const { bars } = planView(h, today, "expected")!
    return having(h, movedTo(h, bars.find((b) => b.name === name)!, edge, age, today))
  }
  it("RI-65: a start is on the birthday, an end the day before, and past the last age there's none", () => {
    const h = demo(), at60 = moving(h, "Prairie Ridge Engineering", "end", 60)
    expect(endOf(at60, "Prairie Ridge Engineering")).toEqual(ending("2047-04-13"))
    const others = (x: Household) => x.scheduling.items.filter((i) => i.name !== "Prairie Ridge Engineering")
    expect(others(at60)).toEqual(others(h))
    const both = moving(at60, "Bow Valley Health", "end", 60)
    expect(retireDay(planOf(both)!)).toBe(d("2047-04-14"))
    expect(endOf(moving(both, "Bow Valley Health", "end", 93), "Bow Valley Health")).toEqual({ kind: "never" })
  }, 60_000)
  it("keeps CPP and OAS within their ages, and moves the home's sale and a pension", () => {
    const h = demo(), pension = h.retirement!.pensions[0]!, move = (h: Household, of: Parameters<typeof movedTo>[1]["of"], edge: "start" | "end", age: number) => having(h, movedTo(h, { of, name: "It" }, edge, age, today))
    const steps = [[{ kind: "cpp" }, "start", 55], [{ kind: "oas" }, "start", 80], [{ kind: "homeSale" }, "start", 78], [{ kind: "pension", income: pension.id }, "start", 64], [{ kind: "pension", income: pension.id }, "end", 80]] as const
    const { cppStartAge, homeSale, oasStartAge, pensions } = steps.reduce((h, [of, edge, age]) => move(h, of, edge, age), h).retirement!
    expect([cppStartAge, oasStartAge, homeSale!.age, homeSale!.date, pensions[0]!.fromAge, pensions[0]!.toAge]).toEqual([60, 70, 78, birthday(h.retirement!.birth, 78), 64, 79])
  })
  it("ends an expense on a day, for life, or with the home", () => {
    const h = demo(), open = (h: Household) => spendingWithNoEnd(h, today).map((n) => n.item.name), [first] = spendingWithNoEnd(h, today)
    const { name } = first!.item
    expect(open(having(h, forLife(first!.item, today)))).not.toContain(name)
    expect(open(having(h, withTheHome(h, first!.item, true)))).not.toContain(name)
    expect(endOf(having(h, onDay(h, first!.item.id, "end", d("2040-05-31"), today)), name)).toEqual(ending("2040-05-31"))
    const tied = having(h, withTheHome(h, first!.item, true))
    expect(having(tied, withTheHome(tied, first!.item, false)).retirement!.homeSale!.stops).toEqual(h.retirement!.homeSale!.stops)
    // Income that isn't a job's or savings is asked about too.
    const rent: Household = { ...h, scheduling: { ...h.scheduling, items: [...h.scheduling.items, income("Basement suite", 900, monthly(1), h.ledger.accounts[0]!)] } }
    expect(incomeWithNoEnd(rent, today).map((n) => [n.item.name, n.monthly])).toEqual([["Basement suite", $(900)]])
  })
  it("UB-24: a lump you move is on its day, in dollars of today, or everything there is", () => {
    const h = demo(), [from, to] = h.ledger.accounts.filter((a) => a.kind === "savings") as [typeof h.ledger.accounts[number], typeof h.ledger.accounts[number]]
    const lump = { from: from.id, to: to.id, on: d("2030-03-15") }, some = having(h, lumpMoved(h, { ...lump, amount: $(10_000) }, today, id)).scheduling.items.at(-1)!
    const everything = having(h, lumpMoved(h, lump, today, id)).scheduling.items.at(-1)!
    expect([Days.toIso(placedOn(some.schedule)), some.rises, some.sizing, everything.sizing]).toEqual(["2030-03-15", { from: today }, undefined, "wholeBalance"])
  })
})

/** A salary that ends, spending for life, and some savings: small enough to look at many ways. */
const small = (spends: number): Household => {
  const chequing = account("Everyday", 8000, "2026-12-07"), savings = account("Savings", 60_000, "2026-12-07", { kind: "savings" })
  const { mortgage: _, retirement, ...h } = demo(), pay = income("Salary", 4500, monthly(15, { end: { kind: "on", day: d("2040-12-31") } }), chequing)
  const { homeSale: __, partner: ___, ...plan } = retirement!
  return {
    ...h, ledger: ledger([chequing, savings]), billing: [], payroll: { main: { ...h.payroll.main!, ruleID: pay.id, salary: [], statements: [] } } as Household["payroll"],
    scheduling: { items: [pay, bill("Living", spends, monthly(3), chequing), { ...item(demo(), "Everyday Chequing to High-Interest Savings"), flow: { kind: "transfer", from: chequing.id, to: savings.id }, schedule: monthly(1, { start: today, end: { kind: "on", day: d("2040-12-31") } }) }, { ...item(demo(), "Everyday Chequing to High-Interest Savings"), id: id() as ScheduledItemId, flow: { kind: "transfer", from: savings.id, to: chequing.id }, schedule: monthly(1, { start: d("2041-01-01") }) }] },
    retirement: { ...plan, pensions: [], moves: { cushion: $(5000), day: 1, scheduled: true } }
  }
}

describe("the two helpers", () => {
  it("RI-66: the most to spend lasts, and $50 a month more doesn't", () => {
    const h = small(2000), room = roomToSpend(h, today, "expected")!, spending = (extra: number) => having(h, added(extraSpending(h, Money.cents(extra), today, id)!, ""))
    expect(room).toBeGreaterThan(0)
    expect(room % 5000).toBe(0)
    expect([moneyLasts(spending(room), today, "expected"), moneyLasts(spending(room + 5000), today, "expected")]).toEqual([true, false])
    expect(item(spending(room), "Extra spending").schedule.start).toBe(d("2041-01-01"))
    expect(roomToSpend(spending(room + 100_000), today, "expected")).toBeUndefined()
    expect(foundRoom(h, room, today, "expected", id)).toMatchObject({ note: expect.stringContaining("a month more from Jan 1, 2041"), tried: { what: "what you spend" } })
    expect([foundRoom(h, Money.zero, today, "expected", id)!.tried, foundRoom(h, undefined, today, "expected", id)!.tried]).toEqual([undefined, undefined])
  }, 60_000)
  it("extra spending starts when pay that's only a deposit ends, and today when there's no pay", () => {
    const { payroll: _, ...h } = small(2000), starts = (items: ReadonlyArray<ScheduledItem>) => extraSpending({ ...h, payroll: {}, scheduling: { items } }, $(100), today, id)!.schedule.start
    expect([starts(h.scheduling.items), starts(h.scheduling.items.filter((i) => i.name !== "Salary"))]).toEqual([d("2041-01-01"), today])
  })
  it("RI-66: the jobs can't end a year sooner than the earliest", () => {
    const h = small(2000), age = earliestStop(h, today, "expected")!, at = (age: number) => having(h, jobsEndedAt(h, age, today))
    expect([moneyLasts(at(age), today, "expected"), moneyLasts(at(age - 1), today, "expected")]).toEqual([true, false])
    expect(foundStop(h, age, today, "expected")!.tried!.what).toBe("when your jobs end")
    expect(foundStop(at(age), age, today, "expected")!.tried).toBeUndefined()
    // One whose last day is a while before that birthday can't be set to it.
    const sooner = having(h, onDay(h, item(h, "Salary").id, "end", Days.addDays(birthday(h.retirement!.birth, age), -90), today))
    expect(foundStop(sooner, age, today, "expected")).toEqual({ note: expect.stringContaining("is the earliest your jobs can end already") })
    expect(earliestStop({ ...h, payroll: {} }, today, "expected")).toBeUndefined()
    const { retirement: _, ...without } = h
    expect([moneyLasts(without, today, "expected"), roomToSpend(without, today, "expected"), earliestStop(without, today, "expected")]).toEqual([undefined, undefined, undefined])
  }, 60_000)
})

describe("going back", () => {
  it("UB-22, UB-25: everything planned is as it was, ties included, and what happened meanwhile stays", () => {
    const h = demo(), rent = h.scheduling.items.find((i) => i.flow.kind === "expense" && i.schedule.recurrence.kind === "monthly" && i.schedule.end.kind === "never")!
    const from = h.ledger.accounts[0]!, paid = row(from, -20, "2026-12-01", settling(rent, "2026-12-01"))
    const before: Household = { ...h, ledger: { ...h.ledger, entries: [...h.ledger.entries, paid] } }
    const gone = Result.getOrThrow(change(before, { domain: "scheduling", command: { kind: "removeItems", items: [rent.id] } }))
    const tried = having(gone, movedTo(gone, { of: { kind: "cpp" }, name: "CPP" }, "start", 62, today)), later = row(from, -7, "2026-12-06")
    const now: Household = { ...tried, ledger: { ...tried.ledger, entries: [...tried.ledger.entries, later] } }
    const back = Result.getOrThrow(change(now, { domain: "planned", was: plannedIn(before) }))
    expect([back.scheduling, back.retirement, back.billing]).toEqual([before.scheduling, before.retirement, before.billing])
    expect(back.ledger.entries).toEqual([...before.ledger.entries, later])
  })
})
