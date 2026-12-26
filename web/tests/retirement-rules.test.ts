import { describe, expect, it } from "vitest"
import type { Province } from "../src/contexts/calendar/index.ts"
import { taxWithoutWork, yearTables } from "../src/contexts/payroll/index.ts"
import {
  ageOn, birthday, builtIn, birthOf, cppByStatement, cppEstimate, cppFrom, endDay, firstMinimumYear, gis, holderOf, isPension, lastAge, oasAt, oasPaidBack, partnersOwn, payLeftOut, type PlanIncome,
  provincialSupplement, type RetirementPlan, returnsOf, rulesOf, type ReturnYear, type TaxRules, yearlyMaximum, yearlyMinimum, yearsTax, withRules
} from "../src/contexts/retirement/index.ts"
import { Money, type PartId } from "../src/shared-kernel/index.ts"
import { d } from "./support/build.ts"

/* The government's rules a retirement plan goes by, held against published figures and the Mac app's own checks. Every person is made up. */

const plan = (birth: string, more: Partial<RetirementPlan> = {}): RetirementPlan => ({
  birth: d(birth), retireAge: 65, lifeExpectancy: 90, cppStartAge: 65, oasStartAge: 65, yearsInCanada: 40, pensions: [], inflation: 0.021, retirementReturn: 0.045, ...more
})
const partner = (birth: string, name = "") => ({ name, birth: d(birth), cppStartAge: 65, oasStartAge: 65, yearsInCanada: 40, pensions: [] })
const within = (off: number, pairs: ReadonlyArray<readonly [number, number]>) => { for (const [is, should] of pairs) expect(Math.abs(is - should), `${is} for ${should}`).toBeLessThanOrEqual(off) }

describe("the days a plan runs on", () => {
  it("RI-01: ends at the birthday after the last age, which is never in the past", () => {
    const today = d("2026-12-07"), ends = [69, 70, 71].map((age) => plan("1956-01-01", { lifeExpectancy: age })).map((p) => [lastAge(p, today), endDay(p, today)])
    expect(ends).toEqual([[70, d("2027-01-01")], [70, d("2027-01-01")], [71, d("2028-01-01")]])
  })
  it("someone born on February 29 turns an age on the 28th in other years", () => {
    const birth = d("1960-02-29")
    expect([birthday(birth, 65), birthday(birth, 68)]).toEqual([d("2025-02-28"), d("2028-02-29")])
    expect(["2025-02-27", "2025-02-28", "2028-02-28", "2028-02-29"].map((day) => ageOn(birth, d(day)))).toEqual([64, 65, 67, 68])
  })
})

describe("the figures it's based on", () => {
  it("are only the plan's own while they differ from the built-in ones", () => {
    const one = plan("1960-06-01"), other = withRules(one, { careerStartAge: 25 })
    expect(rulesOf(other)).toEqual({ ...builtIn, careerStartAge: 25 })
    expect(withRules(other, { careerStartAge: builtIn.careerStartAge })).toEqual(one)
  })
})

describe("whose something is", () => {
  it("is all yours without a partner, and half each when it's joint", () => {
    const alone = plan("1960-06-01"), two = plan("1960-06-01", { partner: partner("1964-02-01") })
    expect((["partner", "joint", undefined] as const).map((o) => returnsOf(alone, o))).toEqual(Array(3).fill([{ who: "you", share: 1 }]))
    expect([returnsOf(two, undefined), returnsOf(two, "partner"), returnsOf(two, "joint")].map((all) => all.map((x) => [x.who, x.share]))).toEqual([[["you", 1]], [["partner", 1]], [["you", 0.5], ["partner", 0.5]]])
    expect([holderOf(two, "joint"), holderOf(two, "partner"), holderOf(alone, "partner"), birthOf(two, "partner")]).toEqual(["you", "partner", "you", d("1964-02-01")])
    expect([partnersOwn(two, "CPP"), partnersOwn(plan("1960-06-01", { partner: partner("1964-02-01", " Sam ") }), "CPP")]).toEqual(["Your partner's CPP", "Sam's CPP"])
  })
  it("RI-17: rent beside a pension is no pension, nor is what isn't taxed", () => {
    const one: PlanIncome = { id: "p" as PartId, name: "P", annual: Money.cents(1), fromAge: 65, indexed: true, taxable: true }
    expect([one, { ...one, pension: false }, { ...one, taxable: false }, { ...one, taxable: false, pension: true }].map(isPension)).toEqual([true, false, false, false])
  })
})

describe("CPP and OAS", () => {
  it("RI-07: less for starting early, and more for waiting", () => {
    within(0.001, [[cppFrom(10_000, 60), 6_400], [cppFrom(10_000, 65), 10_000], [cppFrom(10_000, 70), 14_200], [cppFrom(10_000, 75), 14_200]])
    const oas = (age: number, start = 65, yearsInCanada = 40) => oasAt(age, { full: 9_150, start, yearsInCanada })
    within(0.001, [[oas(64), 0], [oas(65), 9_150], [oas(70, 70), 9_150 * 1.36], [oas(69, 70), 0], [oas(65, 65, 20), 4_575], [oas(75, 65, 20), 5_032.5], [oas(66, 65, 50), 9_150]])
  })
  it("RI-08: a statement's three figures say what's between them", () => {
    const at = (start: number) => cppByStatement({ at60: 780 * 12, at65: 1_200 * 12, at70: 1_730 * 12 }, start)
    within(0.001, [[at(60), 9_360], [at(62), 11_376], [at(65), 14_400], [at(68), 18_216], [at(70), 20_760]])
  })
  it("is worked out from pay when no statement says", () => {
    const of = { gross: 74_600, most: 18_091.8, mostPensionable: 74_600, careerStart: 22, careerPayShare: 0.85, stopWorking: 60, start: 65 }
    expect(cppEstimate(of)).toMatchObject({ payShare: 0.85, years: 38 })
    within(0.001, [[cppEstimate(of).at65, 18_091.8 * 0.85 * 38 / 39], [cppEstimate({ ...of, gross: 200_000, stopWorking: 70, start: 70 }).at65, 18_091.8], [cppEstimate({ ...of, stopWorking: 20 }).at65, 0]])
  })
  it("OAS is paid back past the threshold, and never more than all of it", () => {
    within(0.001, [[oasPaidBack(95_323, 9_150, 95_323), 0], [oasPaidBack(105_323, 9_150, 95_323), 1_500], [oasPaidBack(400_000, 9_150, 95_323), 9_150]])
  })
})

/* Rows of Ontario's GAINS tables for October to December 2026. They round each part down to whole steps, so each can be off by up to a dollar. */
describe("what's added with little income", () => {
  const gains = (income: number, who: "single" | "both" | "one") => provincialSupplement({ province: "ON", who, income, incomeInAlberta: income, gis: gis(income, who) })?.monthly ?? 0
  it("RI-10, RI-11: GIS and Ontario's GAINS are as published", () => {
    const rows = {
      single: [[0, 1_138.9, 92], [1_008, 1_096.9, 71], [2_016, 1_054.9, 50], [5_016, 867.9, 0], [10_016, 554.9, 0], [14_016, 378.49, 0], [23_016, 3.49, 0], [23_112, 0, 0]],
      both: [[2_016, 643.56, 71], [6_016, 539.56, 29.5], [8_016, 477.56, 8.5], [20_016, 218.57, 0], [29_664, 17.57, 0], [30_528, 0, 0]],
      one: [[6_016, 1_117.9, 92], [12_192, 990.9, 60.5], [16_656, 851.9, 14], [24_192, 649.49, 0], [50_016, 111.49, 0]]
    } as const
    for (const who of ["single", "both", "one"] as const) for (const [income, month, more] of rows[who]) within(1.5, [[gis(income, who), month], [gains(income, who), more]])
  })
  it("part of someone's pay isn't counted", () => {
    expect([3_000, 8_000, 40_000, -5].map(payLeftOut)).toEqual([3_000, 6_500, 10_000, 0])
  })
  it("Alberta and Saskatchewan add theirs, and nothing is made up for the others", () => {
    const from = (province: Province, who: "single" | "both" | "one", income: number, gis: number) => provincialSupplement({ province, who, income, incomeInAlberta: income, gis })?.monthly
    within(0.01, [[from("AB", "single", 10_000, 0)!, (3_946 - 1_714) / 12], [from("AB", "both", 0, 0)!, 5_918 / 24], [from("SK", "single", 2_280, 500)!, 180], [from("SK", "one", 11_808, 500)!, 0], [from("AB", "single", 90_000, 0)!, 0]])
    expect([from("AB", "one", 0, 1_000), from("SK", "single", 2_280, 0), from("BC", "single", 0, 1_000), from("QC", "both", 0, 1_000)]).toEqual(Array(4).fill(undefined))
  })
})

describe("what comes out of a RRIF or a LIF in a year", () => {
  it("has a least, by the holder's age", () => {
    within(0.00001, [[yearlyMinimum(65), 0.04], [yearlyMinimum(70), 0.05], [yearlyMinimum(71), 0.0528], [yearlyMinimum(72), 0.054], [yearlyMinimum(94), 0.1879], [yearlyMinimum(95), 0.2], [yearlyMinimum(103), 0.2]])
  })
  it("RI-14: and from a LIF a most", () => {
    within(0.00005, [[yearlyMaximum(55), 0.0651], [yearlyMaximum(65), 0.0738], [yearlyMaximum(71), 0.0845], [yearlyMaximum(80), 0.1282]])
    expect([88, 89, 90, 95].map((age) => yearlyMaximum(age) === 1)).toEqual([false, true, true, true])
  })
  it("starts next year, or for an RRSP when its holder turns 72", () => {
    const today = d("2026-12-07")
    expect((["rrif", "lif", "tfsa", "fhsa", "lira", undefined] as const).map((r) => firstMinimumYear(r, d("1960-06-01"), today))).toEqual([2027, 2027, undefined, undefined, undefined, undefined])
    expect([firstMinimumYear("rrsp", d("1964-02-01"), today), firstMinimumYear("rrsp", d("1950-02-01"), today)]).toEqual([2036, 2027])
  })
})

describe("a year's tax", () => {
  const taxOn = (province: Province): TaxRules["taxOn"] => (of) => {
    const { federal, provincial } = taxWithoutWork(yearTables(2026, province), of)
    return federal + provincial
  }
  const from = 95_323, rules = (canSplit: boolean): TaxRules => ({ taxOn: taxOn("AB"), oasPaidBackFrom: from, canSplit })
  const high: ReturnYear = { income: 120_000, pension: 40_000, oas: 9_150, settled: 0, age: 70 }, low: ReturnYear = { income: 15_000, pension: 0, oas: 9_150, settled: 0, age: 66 }
  it("of one person is their own, with the OAS that's paid back", () => {
    const one = yearsTax([high], rules(true))
    expect(one.moved).toBe(0)
    within(0.01, [[one.tax, taxOn("AB")({ income: 120_000, pension: 40_000, age: 70 }) + (120_000 - from) * 0.15]])
  })
  it("RI-16: a couple's comes down by moving some of a pension, at most half, whoever has it", () => {
    const apart = yearsTax([high, low], rules(false)), split = yearsTax([high, low], rules(true)), back = yearsTax([low, high], rules(true))
    expect([apart.moved, split.moved > 0, split.moved <= 20_000, split.tax < apart.tax - 1_000]).toEqual([0, true, true, true])
    within(0.01, [[back.tax, split.tax], [back.moved, -split.moved]])
    expect(yearsTax([{ ...high, pension: 0 }, low], rules(true)).moved).toBe(0)
  })
  it("RI-41: pay that was taxed already only sets the bracket", () => {
    const pay: ReturnYear = { income: 100_000, pension: 0, oas: 0, settled: 100_000, age: 60 }, more = { ...pay, income: 110_000 }, on = (income: number) => taxOn("AB")({ income, pension: 0, age: 60 })
    within(0.001, [[yearsTax([pay], rules(true)).tax, 0], [yearsTax([more], rules(true)).tax, on(110_000) - on(100_000)]])
  })
  it("RI-19: goes by the province's own amounts for age and a pension", () => {
    within(0.001, [
      [taxOn("ON")({ income: 40_000, pension: 10_000, age: 70 }), 1_727.6 + 953.0865 + 450], [taxOn("AB")({ income: 45_000, pension: 10_000, age: 70 }), 2_427.6 + 1_130.64],
      [taxOn("SK")({ income: 50_000, pension: 0, age: 66 }), 7_000 - 0.14 * (16_452 + 8_672.8) + 5_250 - 0.105 * (20_381 + 4_990.05 + 2_569)]
    ])
    expect(taxOn("QC")({ income: 45_000, pension: 10_000, age: 70 })).toBe(taxOn("AB")({ income: 45_000, pension: 10_000, age: 70 }))
  })
})
