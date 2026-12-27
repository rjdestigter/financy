import { describe, expect, it } from "vitest"
import { householdForecast, notCounted } from "../src/application/household-forecast.ts"
import { planAhead, planOf } from "../src/application/retirement/plan-ahead.ts"
import { answerTheRest, after, questionIn } from "../src/application/retirement/playing.ts"
import { accountsAt } from "../src/application/retirement/words.ts"
import { balanceAt, type Forecast, type ForecastItem, type PlanYear, planYears } from "../src/contexts/forecast/index.ts"
import { withholding } from "../src/contexts/forecast/money-out.ts"
import type { Household } from "../src/contexts/household/index.ts"
import type { Account, AccountKind, Registration } from "../src/contexts/ledger/index.ts"
import { taxWithoutWork, yearTables } from "../src/contexts/payroll/index.ts"
import { birthday, gis, type HomeSale, type PlanIncome, type RetirementPlan, yearlyMaximum } from "../src/contexts/retirement/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { type Cents, Days, Money, type PartId, type ScheduledItemId } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, income, ledger, monthly, mortgageOf, on, transfer } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* The retirement plan in the forecast. Every household is made up. */

const start = "2026-12-05", today = d(start)
const plan = (birth: string, more: Partial<RetirementPlan> = {}): RetirementPlan => ({
  birth: d(birth), retireAge: 60, lifeExpectancy: 90, cppAt65: $(0), cppStartAge: 70, oasStartAge: 70, yearsInCanada: 0, pensions: [], inflation: 0,
  retirementReturn: 0.045, moves: { cushion: $(3000), day: 1 }, ...more
})
const home = (accounts: ReadonlyArray<Account>, items: ReadonlyArray<ScheduledItem>, retirement: RetirementPlan | undefined, more: Partial<Household> = {}): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return {
    ...h, ledger: { ...ledger(accounts), categories: h.ledger.categories }, scheduling: { items }, payroll: {}, budget: { plans: [] }, billing: [], ...(retirement ? { retirement } : {}), ...more
  }
}
const pot = (name: string, dollars: number, registration?: Registration, kind: AccountKind = "investment"): Account =>
  account(name, dollars, start, { kind, ...(registration ? { registration } : {}) })
const chequing = (dollars = 10_000) => account("Chequing", dollars, start)
const run = (h: Household, months: number) => householdForecast(h, today, { through: Days.addMonths(today, months), scenario: "expected" })

const of = (f: Forecast, kind: ForecastItem["source"]["kind"]) => f.items.filter((i) => i.source.kind === kind)
const its = (f: Forecast, item: ScheduledItem) => f.items.filter((i) => i.source.kind === "scheduled" && i.source.item === item.id)
const dollars = (items: ReadonlyArray<ForecastItem>) => items.map((i) => i.amount / 100)
const total = (items: ReadonlyArray<ForecastItem>) => Money.sum(items.map((i) => i.amount)) / 100
const balance = (f: Forecast, a: Account, day: string) => balanceAt(f, a.id, d(day))! / 100
const atEnd = (f: Forecast, a: Account) => f.daily.get(a.id)!.at(-1)! / 100
const held = (f: Forecast) => 0 - total(of(f, "taxHeldBack"))
const keptOf = (gross: number) => withholding($(gross)) / 100
const inYear = (items: ReadonlyArray<ForecastItem>, year: number) => items.filter((i) => Days.civil(i.day).year === year)
const yearsOf = (h: Household): ReadonlyArray<PlanYear> => {
  const ahead = planAhead(h, today)!
  return planYears(householdForecast(h, today, { through: birthday(ahead.plan.birth, ahead.plan.lifeExpectancy + 1), scenario: "expected" }), ahead, h.ledger.accounts)
}

describe("the sample household's plan", () => {
  it("RI-44: its years, to the cent", () => {
    const h = demo(), now = d("2026-12-07"), ahead = planAhead(h, now)!
    const f = householdForecast(h, now, { through: birthday(ahead.plan.birth, ahead.plan.lifeExpectancy + 1), scenario: "expected" })
    const said = planYears(f, ahead, h.ledger.accounts).filter((y) => [40, 65, 72, 90].includes(y.age))
      .map((y) => [y.age, ...[y.work, y.cpp, y.oas, y.pensions, y.savings, y.tax, y.spending, y.saved, y.everyday].map((c) => c / 100)])
    expect(said).toEqual([
      [40, 137_745.62, 0, 0, 0, 0, 31_223.7, 84_103.45, 143_280.67, -161.08],
      [65, 0, 18_091.8, 0, 3_787.39, 68_319.42, 0, 90_073.45, 1_194_225.53, 5_966.27],
      [72, 0, 18_091.8, 10_467.6, 3_274.73, 61_113, 8_389.35, 89_502.9, 981_881.56, 5_982.57],
      [90, 0, 18_091.8, 11_514.36, 2_252.7, 80_604.17, 667.19, 113_461.24, 878_842.39, 5_798.83]
    ])
    expect(f.shortDays).toEqual([])
    // RI-64: the day after its one job ends.
    expect([Days.toIso(planOf(h)!.retireDate!), planOf(h)!.retireAge]).toEqual(["2049-05-01", 62])
  })
  it("RI-42: its home sold early, with the mortgage still owing", () => {
    const h = demo(), sale: HomeSale = { ...h.retirement!.homeSale!, date: d("2029-04-14") }, now = d("2026-12-07")
    const f = householdForecast({ ...h, retirement: { ...h.retirement!, homeSale: sale } }, now, { through: d("2030-04-07"), scenario: "expected" })
    const [sold] = of(f, "homeSold"), [got] = of(f, "homeProceeds"), after = (i: ForecastItem) => i.day >= sale.date!
    expect([Days.toIso(sold!.day), got!.account]).toEqual(["2029-04-14", sale.intoAccountID])
    const owed = -sold!.amount - Math.round(-sold!.amount * 0.05) - got!.amount
    expect(owed).toBe(f.payoff!.rows.findLast((r) => r.day <= sale.date!)!.balance)
    expect([sale.homeAccountID, h.mortgage!.accountID].map((id) => [balanceAt(f, id, sale.date!), balanceAt(f, id, d("2029-08-01"))])).toEqual([[0, 0], [0, 0]])
    expect(f.items.filter((i) => after(i) && (i.source.kind === "mortgagePayment" || (i.source.kind === "scheduled" && sale.stops.includes(i.source.item))))).toEqual([])
    const [first, ...later] = of(f, "rent")
    expect([Days.toIso(first!.day), first!.amount]).toEqual(["2029-05-01", Math.round(-380_000 * Math.pow(1.021, (first!.day - now) / 365.25))])
    expect(later.every((r, i) => r.amount < [first!, ...later][i]!.amount)).toBe(true)
  })
})

describe("what the plan pays", () => {
  const pension = (name: string, annual: number, more: Partial<PlanIncome> = {}): PlanIncome => ({ id: `${name}-${annual}` as PartId, name, annual: $(annual), fromAge: 60, indexed: false, taxable: true, ...more })
  it("RI-20: a pension that isn't indexed pays the same every month", () => {
    const f = run(home([chequing()], [], plan("1960-06-15", { inflation: 0.021, pensions: [pension("Works", 30_000)] })), 60)
    expect([of(f, "planIncome").length, new Set(dollars(of(f, "planIncome")))]).toEqual([60, new Set([2500])])
  })
  it("RI-21: one that rises by part of inflation has lost ground by the time it starts, and goes on losing it", () => {
    const years = yearsOf(home([chequing()], [], plan("1980-03-10", { retireAge: 65, inflation: 0.021, pensions: [pension("Partial", 2000, { fromAge: 65, indexShare: 0.6 })] })))
    const at = (age: number) => years.find((y) => y.age === age)!.pensions / 100
    expect(at(64)).toBe(0)
    expect(at(65) / 2000).toBeCloseTo(0.86, 2)
    expect(at(85)).toBeLessThan(at(65))
    expect(at(85)).toBeGreaterThan(1380)
  })
  it("RI-22, RI-23: a pension is itself, whatever it's called", () => {
    const f = run(home([chequing()], [], plan("1960-06-15", { cppAt65: $(12_000), pensions: [pension("CPP", 1200), pension("CPP", 2400), pension("Rent", 3600)] })), 1)
    expect(of(f, "planIncome").map((i) => [i.name, i.amount / 100])).toEqual([["CPP", 100], ["CPP", 200], ["Rent", 300]])
    expect([of(f, "cpp"), of(f, "rent"), new Set(f.items.map((i) => i.id)).size]).toEqual([[], [], f.items.length])
  })
  it("GIS goes by next year's income as scheduled, then by the year before's", () => {
    const rent = income("Rent from the basement", 100, monthly(5), chequing()), a = chequing(), rrif = pot("RRIF", 100_000, "rrif")
    const h = home([a, rrif], [{ ...rent, flow: { kind: "income", account: a.id } }], plan("1960-06-15", { oasStartAge: 65, yearsInCanada: 40 }))
    const f = run(h, 24), at = (day: string) => of(f, "gis").find((i) => i.day === d(day))!.amount
    const minimum = -total(inYear(of(f, "minimum"), 2027))
    // A 24th of it, at 66.
    expect(minimum).toBeCloseTo(100_000 / 24, 2)
    expect([at("2027-03-27"), at("2028-03-27")]).toEqual([Money.rounded(gis(1200, "single") * 100), Money.rounded(gis(1200 + minimum, "single") * 100)])
  })
  it("RI-24: how far the forecast looks doesn't change GIS", () => {
    const h = home([chequing()], [], plan("1960-06-15", { oasStartAge: 65, yearsInCanada: 40, pensions: [pension("Works", 30_000)] }))
    expect([12, 120].map((months) => [of(run(h, months), "oas").length > 0, of(run(h, months), "gis")])).toEqual([[true, []], [true, []]])
    // Income that only comes late next year counts from the first month.
    const a = chequing(), later = home([a], [income("Sale of a boat", 9000, on("2027-11-20"), a)], plan("1960-06-15", { oasStartAge: 65, yearsInCanada: 40 }))
    expect(of(run(later, 4), "gis")[0]!.amount).toBe(of(run(later, 40), "gis")[0]!.amount)
  })
  it("a couple gets GIS each, and one of them alone until the other has OAS", () => {
    const partner = (birth: string) => ({ name: "Kim", birth: d(birth), cppStartAge: 65, oasStartAge: 65, yearsInCanada: 40, pensions: [] })
    const couple = (birth: string) => run(home([chequing()], [], plan("1955-01-01", { oasStartAge: 65, yearsInCanada: 40, partner: partner(birth) })), 50)
    const paid = (f: Forecast, day: string) => [...of(f, "gis"), ...of(f, "supplement")].filter((i) => i.day === d(day)).map((i) => [i.name, i.amount / 100])
    const each = Math.round(5918 / 24 * 100) / 100
    expect(paid(couple("1956-01-01"), "2027-03-27")).toEqual([["GIS", 685.56], ["Kim's GIS", 685.56], ["Alberta Seniors Benefit", each], ["Kim's Alberta Seniors Benefit", each]])
    const younger = couple("1965-06-01")
    expect(paid(younger, "2027-03-27")).toEqual([["GIS", Math.round(gis(0, "one") * 100) / 100]])
    expect(paid(younger, "2030-06-27").map(([name]) => name)).toContain("Kim's GIS")
  })
})

describe("what can come out of an account", () => {
  const born = plan("1966-01-01"), at = "2027-01-10"
  const kinds = [undefined, "wholeBalance"] as const
  it("RI-25: it stops at zero, and tax is only on what came out", () => {
    for (const registration of ["rrsp", "tfsa", undefined] as const) {
      const a = chequing(), from = pot("Pot", 12_000, registration), move = transfer("Out", 5000, monthly(10), from, a, { schedule: { ...monthly(10), start: d(at) } })
      const f = run(home([a, from], [move], born), 12), kept = (i: ForecastItem) => of(f, "taxHeldBack").find((t) => t.source.kind === "taxHeldBack" && t.source.from === i.id)?.amount ?? 0
      expect(its(f, move).map((i) => -(i.amount + kept(i)) / 100)).toEqual([5000, 5000, 2000])
      expect([atEnd(f, from), held(f)]).toEqual([0, registration === "rrsp" ? 2 * keptOf(5000) + keptOf(2000) : 0])
    }
  })
  it("RI-26: tax is held back wherever it goes but to another account of the kind", () => {
    for (const sizing of kinds) for (const [kind, registration, owed, isWithdrawal] of [
      ["investment", "tfsa", 0, true], ["investment", undefined, 0, true], ["creditCard", undefined, -25_000, true], ["loan", undefined, -25_000, true], ["investment", "rrif", 0, false], ["investment", "rrsp", 0, false]
    ] as const) {
      const from = pot("Pot", 20_000, "rrsp"), to = pot("Other", owed, registration, kind), h = home([chequing(), from, to], [transfer("Out", 20_000, on(at), from, to, sizing ? { sizing } : {})], born)
      const f = run(h, 2)
      expect([held(f), balance(f, from, at), balance(f, to, at)]).toEqual([isWithdrawal ? 6000 : 0, 0, owed + (isWithdrawal ? 14_000 : 20_000)])
      expect(yearsOf(h).some((y) => y.tax > 0)).toBe(isWithdrawal)
    }
  })
  it("RI-27: nothing comes out of a LIRA until it's a LIF, and it isn't money to spend", () => {
    for (const sizing of [...kinds, "asNeeded"] as const) {
      const a = chequing(), lira = pot("LIRA", 50_000, "lira"), out = transfer("Out", 5000, monthly(10), lira, a, sizing ? { sizing } : {})
      const f = run(home([a, lira], [out, bill("Roof", 11_000, on("2027-01-05"), a)], born), 6)
      expect([atEnd(f, lira), its(f, out), f.shortDays[0]]).toEqual([50_000, [], d("2027-01-05")])
    }
    const lira = pot("LIRA", 50_000, "lira"), lif = pot("LIF", 0, "lif"), f = run(home([chequing(), lira, lif], [transfer("Unlock", 0, on(at), lira, lif, { sizing: "wholeBalance" })], born), 2)
    expect([balance(f, lif, at), held(f)]).toEqual([50_000, 0])
  })
  it("RI-28: a LIF past its yearly maximum can't be spent, so the plan is short", () => {
    const a = chequing(5000), lif = pot("LIF", 500_000, "lif"), from = { ...monthly(1), start: d("2027-01-01") }
    const f = run(home([a, lif], [bill("Living", 6000, from, a), transfer("Top up", 0, from, lif, a, { sizing: "asNeeded" })], plan("1956-01-01", { retireAge: 65 })), 12)
    expect([f.shortDays[0], balance(f, lif, "2027-08-01") > 400_000]).toEqual([d("2027-08-01"), true])
    expect(500_000 - balance(f, lif, "2027-08-01")).toBeCloseTo(500_000 * yearlyMaximum(71), 1)
  })
  it("RI-29: a LIF's maximum is one for every way out together", () => {
    const a = chequing(3000), lif = pot("LIF", 100_000, "lif"), other = pot("Plain", 0), from = { ...monthly(5), start: d("2027-01-01") }
    const f = run(home([a, lif, other], [
      transfer("Fixed", 3000, on("2027-01-05"), lif, other), bill("Bill", 1000, on("2027-01-07"), lif), transfer("As needed", 0, on("2027-01-08"), lif, a, { sizing: "asNeeded" }),
      bill("Living", 2000, on("2027-01-20"), a), transfer("All", 0, { ...from, start: d("2027-02-01") }, lif, other, { sizing: "wholeBalance" })
    ], born), 12)
    expect(balance(f, lif, "2026-12-31") - balance(f, lif, "2027-12-01")).toBeCloseTo(100_000 * yearlyMaximum(60 + 1), 1)
  })
  it("RI-34: a bill an account can't pay comes out of the everyday account, or nobody pays it and the day is short", () => {
    const a = chequing(), fund = pot("Fund", 1200), rent = bill("Bill", 1000, monthly(10), fund), f = run(home([a, fund], [rent], born), 4)
    expect(its(f, rent).map((i) => [i.account, i.amount / 100])).toEqual([[fund.id, -1000], ...[1, 2, 3].map(() => [a.id, -1000])])
    expect(atEnd(f, fund)).toBe(200)
    for (const [registration, saved] of [["lira", 50_000], [undefined, 1000]] as const) for (const bank of [[], [pot("Savings", 10_000, undefined, "savings")]]) {
      const from = pot("Pot", saved, registration), it = bill("Bill", 4000, on(at), from), g = run(home([...bank, from], [it], undefined), 2)
      expect([atEnd(g, from), g.shortDays, its(g, it)[0]?.account]).toEqual([saved, bank.length > 0 ? [] : [d(at)], bank[0]?.id])
    }
  })
})

describe("a year's minimum", () => {
  const minimums = (f: Forecast, year: number) => dollars(inYear(of(f, "minimum"), year)).map((n) => -n)
  const own = (from: Account, to: Account, dollars: number, day: string) => transfer("From the RRIF", dollars, on(day), from, to)
  it("RI-30: a twelfth a month from next year on, with nothing held back", () => {
    const f = run(home([chequing(), pot("RRIF", 700_000, "rrif")], [], plan("1970-01-01")), 13)
    const paid = minimums(f, 2027)
    expect([paid.length, Math.round(paid.reduce((a, b) => a + b, 0) * 100) / 100, held(f), minimums(f, 2026)]).toEqual([12, 21_212.12, 0, []])
  })
  it("RI-31: an RRSP's first is in the year its owner turns 72", () => {
    const f = run(home([chequing(), pot("RRSP", 700_000, "rrsp")], [], plan("1970-01-01")), 12 * 16)
    expect([Days.toIso(of(f, "minimum")[0]!.day), minimums(f, 2042)]).toEqual(["2042-01-01", Array(12).fill(3150)])
    // A partner's goes by theirs.
    const partner = { name: "Sam", birth: d("1956-05-01"), cppStartAge: 65, oasStartAge: 65, yearsInCanada: 40, pensions: [] }
    const g = run(home([chequing(), { ...pot("RRSP", 700_000, "rrsp"), owner: "partner" }], [], plan("1970-01-01", { partner })), 30)
    expect(Days.toIso(of(g, "minimum")[0]!.day)).toBe("2028-01-01")
  })
  it("RI-06: a registered account that's marked joint is yours, and so is the tax on it", () => {
    const partner = { name: "Sam", birth: d("1960-05-01"), cppStartAge: 65, oasStartAge: 65, yearsInCanada: 0, pensions: [] }
    const billed = (owner: Account["owner"]) => {
      const a = chequing(), rrsp = { ...pot("RRSP", 500_000, "rrsp"), ...(owner ? { owner } : {}) }
      const f = run(home([a, rrsp], [own(rrsp, a, 40_000, "2027-03-10")], plan("1960-01-01", { partner, splitPension: false })), 20)
      return f.items.filter((i) => i.name.endsWith("for 2027")).map((i) => [i.name, i.amount])
    }
    expect(billed("you")).toHaveLength(1)
    expect([billed("joint"), billed(undefined)]).toEqual([billed("you"), billed("you")])
    expect(billed("partner")).toHaveLength(1)
  })
  it("your own withdrawals count toward it whenever they fall", () => {
    const with_ = (day: string, dollars: number) => {
      const a = chequing(), rrif = pot("RRIF", 700_000, "rrif"), mine = own(rrif, a, dollars, day), f = run(home([a, rrif], [mine], plan("1970-01-01")), 14)
      return { months: minimums(f, 2027).length, out: Math.round((minimums(f, 2027).reduce((x, y) => x + y, 0) - its(f, mine)[0]!.amount / 100 + held(f)) * 100) / 100, held: held(f) }
    }
    expect(with_("2027-01-15", 10_000)).toEqual({ months: 12, out: 21_212.12, held: 0 })
    expect(with_("2027-12-10", 10_000)).toEqual({ months: 12, out: 21_212.12, held: 0 })
    // RI-33: only what's beyond the minimum has tax held back.
    expect(with_("2027-12-10", 30_000)).toEqual({ months: 0, out: 30_000, held: keptOf(30_000 - 21_212.12) })
  })
  it("RI-32: also the ones after the forecast's end, unless they won't happen", () => {
    const a = chequing(), rrif = pot("RRIF", 300_000, "rrif"), mine = transfer("From the RRIF", 1500, monthly(10), rrif, a), who = plan("1956-01-01")
    const extra = (item: ScheduledItem, more: Partial<RetirementPlan> = {}) => minimums(run(home([a, rrif], [item], { ...who, ...more }), 6), 2027).length
    expect(extra(mine)).toBe(0)
    expect(extra({ ...mine, skipped: [8, 9, 10, 11, 12].map((m) => Days.day(2027, m, 10)) })).toBeGreaterThan(0)
    expect(extra({ ...mine, schedule: { ...mine.schedule, end: { kind: "on", day: d("2027-06-30") } } })).toBeGreaterThan(0)
  })
  it("a loan's payments count for what's left on it", () => {
    const a = chequing(), rrif = pot("RRIF", 300_000, "rrif"), loan = pot("Loan", -1000, undefined, "loan"), who = plan("1965-06-01")
    const f = run(home([a, rrif, loan], [transfer("Loan", 1500, { ...monthly(10), start: d("2027-01-01") }, rrif, loan)], who), 13)
    expect(300_000 - balance(f, rrif, "2027-12-31")).toBeCloseTo(300_000 / 29, 1)
    expect(balance(f, loan, "2027-12-31")).toBe(0)
  })
})

describe("transfers as needed", () => {
  const january = (day: number) => ({ ...monthly(day), start: d("2027-01-01"), end: { kind: "on", day: d("2027-01-31") } as const })
  it("RI-35: a top-up allows for the tax held back from a withdrawal ahead", () => {
    const a = chequing(3000), savings = pot("Savings", 50_000, undefined, "savings"), rrsp = pot("RRSP", 500_000, "rrsp"), top = transfer("Top up", 0, january(4), savings, a, { sizing: "asNeeded" })
    const f = run(home([a, savings, rrsp], [transfer("From the RRSP", 10_000, january(15), rrsp, a), bill("Bills", 10_000, january(20), a), top], plan("1970-01-01")), 12)
    expect([dollars(its(f, top)), balance(f, a, "2027-01-20")]).toEqual([[-2000], 3000])
  })
  it("RI-36: one from a RRIF isn't taxed on what the minimum still owes, and allows for using it up", () => {
    const a = chequing(3000), rrif = pot("RRIF", 340_000, "rrif"), top = transfer("Top up", 0, january(4), rrif, a, { sizing: "asNeeded" })
    const small = run(home([a, rrif], [bill("Bills", 5000, january(20), a), top], plan("1970-01-01")), 3)
    expect([held(small), balance(small, a, "2027-01-20")]).toEqual([0, 3000])
    const f = run(home([a, rrif], [transfer("From the RRIF", 10_000, january(15), rrif, a), bill("Bills", 20_000, january(20), a), top], plan("1970-01-01")), 3)
    expect(balance(f, a, "2027-01-20")).toBeGreaterThanOrEqual(3000)
    expect(balance(f, a, "2027-01-20")).toBeLessThan(3001)
    expect(held(f)).toBeGreaterThan(0)
  })
  it("one looks a month ahead, and leaves what's coming to cover it", () => {
    const moved = (coming: boolean) => {
      const a = chequing(), savings = pot("Savings", 20_000, undefined, "savings"), rrsp = pot("RRSP", 100_000, "rrsp")
      const f = run(home([a, savings, rrsp], [
        transfer("Top up", 0, on("2027-01-10"), rrsp, a, { sizing: "asNeeded" }), bill("Roof", 12_000, on("2027-01-20"), a),
        ...(coming ? [transfer("All of it", 0, on("2027-01-15"), savings, a, { sizing: "wholeBalance" })] : [])
      ], plan("1966-01-01")), 3)
      return balance(f, rrsp, "2027-01-10") < 100_000
    }
    expect([moved(true), moved(false)]).toEqual([false, true])
  })
  it("one that takes what's too much leaves the comfortable amount, in the prices of its day", () => {
    const a = chequing(10_000), savings = pot("Savings", 0, undefined, "savings"), sweep = transfer("Sweep", 0, on("2031-12-05"), a, savings, { sizing: "asNeeded" })
    const f = run(home([a, savings], [sweep], plan("1966-01-01", { inflation: 0.02 })), 72), comfortable = Math.round(300_000 * Math.pow(1.02, (d("2031-12-05") - today) / 365.25))
    expect(its(f, sweep)).toMatchObject([{ amount: comfortable - 1_000_000, detail: "As needed: what's above the comfortable amount in Chequing" }])
  })
  it("RI-37: a skipped one is listed with what it would have moved, and moves nothing", () => {
    const a = chequing(3000), savings = pot("Savings", 50_000, undefined, "savings"), top = transfer("Top up", 0, on("2027-01-04"), savings, a, { sizing: "asNeeded", skipped: [d("2027-01-04")] })
    const f = run(home([a, savings], [top, bill("Bills", 2000, on("2027-01-20"), a)], plan("1970-01-01")), 3)
    expect([its(f, top), dollars(f.skipped), atEnd(f, savings), atEnd(f, a)]).toEqual([[], [-2000], 50_000, 1000])
  })
  it("RI-43: without a plan none moves anything", () => {
    const { retirement: _, ...h } = demo(), without = { ...h, scheduling: { items: h.scheduling.items.filter((i) => i.sizing !== "asNeeded") } }
    expect(run(h, 13).daily).toEqual(run(without, 13).daily)
  })
})

describe("the year's tax", () => {
  const tables = yearTables(2026, "AB"), taxOn = (income: number, age: number) => {
    const { federal, provincial } = taxWithoutWork(tables, { income, pension: 0, age })
    return federal + provincial
  }
  it("RI-40: other income is billed each April from the year you retire, and never for a year before", () => {
    const a = chequing(), rent = income("Rent from the suite", 4000, { ...monthly(1), start: d("2026-01-01") }, a)
    const f = run(home([a], [rent], plan("1968-07-01", { retireAge: 60 })), 12 * 8), bills = of(f, "yearsTax")
    expect(bills.map((i) => Days.toIso(i.day))).toEqual(["2029-04-30", "2030-04-30", "2031-04-30", "2032-04-30", "2033-04-30", "2034-04-30"])
    // The amount for age counts from the year they turn 65.
    bills.forEach((i, k) => { expect(Math.abs(-i.amount / 100 - taxOn(48_000, 60 + k))).toBeLessThan(0.02) })
  })
  it("RI-41: a withdrawal while working brings only the tax it adds", () => {
    const h = demo(), a = h.ledger.accounts.find((x) => x.kind === "chequing")!, rrsp = h.ledger.accounts.find((x) => x.registration === "rrsp")!, without = { ...h, scheduling: { items: h.scheduling.items.filter((i) => i.sizing === undefined) } }
    expect(of(run(without, 36), "yearsTax")).toEqual([])
    const share = (dollars: number): number => {
      const out = transfer("Out", dollars, on("2028-06-15"), rrsp, a), f = run({ ...without, scheduling: { items: [...without.scheduling.items, out] } }, 36)
      const [owed] = of(f, "yearsTax")
      expect(owed!.day).toBe(d("2029-04-30"))
      return (held(f) - owed!.amount / 100) / dollars
    }
    const [small, large] = [share(1000), share(15_000)]
    expect(small).toBeGreaterThan(0.15)
    expect(large).toBeLessThan(0.55)
    expect(Math.abs(large - small)).toBeLessThan(0.12)
  })
  it("pay that's only a deposit had its tax taken off already", () => {
    const a = chequing(), pay = income("Prairie Tools payroll", 2000, { ...monthly(15), start: d("2026-01-01") }, a)
    expect(of(run(home([a], [pay], plan("1960-07-01")), 40), "yearsTax")).toEqual([])
  })
  it("what's left after tax comes back when more was held back than is owed", () => {
    const a = chequing(), rrsp = pot("RRSP", 50_000, "rrsp"), f = run(home([a, rrsp], [transfer("Out", 10_000, on("2027-03-01"), rrsp, a)], plan("1966-01-01")), 18)
    expect(of(f, "yearsTax").map((i) => [i.name, i.amount / 100])).toEqual([["Tax refund for 2027", 2000]])
  })
})

it("a home with no mortgage sold: what's set to stop does, and the money arrives untaxed", () => {
  const a = chequing(), house = account("House", 400_000, start, { kind: "asset" }), power = bill("Power", 100, monthly(3), a), savings = pot("Savings", 0, undefined, "savings")
  const sale: HomeSale = { homeAccountID: house.id, age: 61, date: d("2027-02-03"), sellingCosts: 0.05, rentMonthly: $(0), stops: [power.id as ScheduledItemId], intoAccountID: savings.id }
  const f = run(home([a, house, savings], [power], plan("1966-01-01", { homeSale: sale })), 18)
  expect([its(f, power).map((i) => Days.toIso(i.day)), atEnd(f, house), atEnd(f, savings), of(f, "rent"), of(f, "yearsTax")]).toEqual([["2027-01-03"], 0, 380_000, [], []])
  // With one that's owed on, what's left of it comes off.
  const owing = account("Mortgage", -200_000, start, { kind: "mortgage" }), g = run(home([a, house, savings, owing], [], plan("1966-01-01", { homeSale: sale }), { mortgage: mortgageOf(owing, a) }), 3)
  const left: Cents = g.payoff!.rows.findLast((r) => r.day <= sale.date!)!.balance
  expect(atEnd(g, savings)).toBe(380_000 - left / 100)
})

describe("which accounts a plan's figures are about", () => {
  it("counts a job's pay as income, also into an account that's chosen as saved for retirement", () => {
    const h = demo(), pay = h.scheduling.items.find((i) => i.id === h.payroll.main!.ruleID)!, into = pay.flow.kind === "income" ? pay.flow.account : undefined
    const chosen = { ...h, retirement: { ...h.retirement!, accounts: [into!, ...h.ledger.accounts.filter((a) => a.kind === "investment").map((a) => a.id)] } }
    const [was, now] = [h, chosen].map((x) => yearsOf(x)[1]!)
    expect(was!.work).toBeGreaterThan(0)
    expect([now!.work, now!.tax]).toEqual([was!.work, was!.tax])
  })
  it("a contribution into a registered account is never taxed as income, whichever accounts are chosen", () => {
    const a = chequing(), rrsp = pot("RRSP", 10_000, "rrsp"), saving = income("Group plan", 500, monthly(20), rrsp)
    const tax = (accounts: ReadonlyArray<Account> | undefined) => yearsOf(home([a, rrsp], [saving], plan("1980-01-01", { lifeExpectancy: 50, ...(accounts ? { accounts: accounts.map((x) => x.id) } : {}) }))).map((y) => [y.work, y.tax])
    expect(tax([a])).toEqual(tax(undefined))
  })
  it("takes savings below zero off all your money", () => {
    const a = chequing(1000), savings = pot("Savings", -600, undefined, "savings"), [first] = yearsOf(home([a, savings], [], plan("1960-01-01")))
    expect([first!.saved, first!.everyday]).toEqual([$(-600), $(1000)])
  })
  it("has cash among the money of an age, and in its net worth", () => {
    const a = chequing(1000), wallet = pot("Wallet", 250, undefined, "cash"), h = home([a, wallet], [], plan("1960-01-01"))
    const now = { age: 66, day: today, balances: new Map([[a.id, $(1000)], [wallet.id, $(250)]]) }, { money, net, others } = accountsAt(h, now, now)
    expect([money.map((m) => m.account.name), others, net]).toEqual([["Chequing", "Wallet"], [], $(1250)])
  })
  it("says when an as-needed transfer never moves anything", () => {
    const a = chequing(), [b, c] = [pot("One", 5000), pot("Two", 5000)], sweep = (from: Account, to: Account) => transfer("Sweep", 0, monthly(1, { start: today }), from, to, { sizing: "asNeeded" })
    const said = (item: ScheduledItem, p: RetirementPlan | undefined) => notCounted(home([a, b, c], [item], p))
    expect(said(sweep(b, a), undefined)).toEqual(["as-needed transfers, which need a retirement plan"])
    expect(said(sweep(b, c), plan("1960-01-01"))).toEqual(["as-needed transfers that don't touch your everyday account"])
    expect([said(sweep(b, a), plan("1960-01-01")), said({ ...sweep(b, a), isActive: false }, undefined)]).toEqual([[], []])
  })
  it("a LIF that gave its year's maximum isn't offered again for the same stretch", () => {
    const a = chequing(5000), lif = pot("LIF", 500_000, "lif"), tfsa = pot("TFSA", 100_000, "tfsa")
    const h = home([a, lif, tfsa], [bill("Living", 6000, monthly(3), a)], plan("1955-06-01", { lifeExpectancy: 73 })), ids = ["one", "two", "three", "four", "five", "six", "seven", "eight"]
    const on = (x: Household) => questionIn(x, householdForecast(x, today, { through: d("2029-06-01"), scenario: "expected" }))
    let made = 0
    const commands = answerTheRest(h, today, "expected", () => ids[made++] ?? `more-${made}`), one = after(h, commands[0]!), next = on(one)!
    expect(on(h)!.accounts.map((x) => x.name)).toEqual(["LIF", "TFSA"])
    expect([next.kind, next.accounts.map((x) => x.name)]).toEqual(["short", ["TFSA"]])
    expect(on(commands.reduce(after, h))).toBeUndefined()
  })
})
