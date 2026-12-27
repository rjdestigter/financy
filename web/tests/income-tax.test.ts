import { describe, expect, it } from "vitest"
import type { Province } from "../src/contexts/calendar/index.ts"
import {
  type Bracket, federalBasicAmount, incomeTax, newYear, type PayTables, provincialBasicAmount, published, seniorsClaim, type TaxingProvince,
  taxWithoutWork, toCents, withhold, withholdingTables, type YearSoFar, yearTables
} from "../src/contexts/payroll/index.ts"
import { $, d } from "./support/build.ts"

/*
 * Income tax, CPP and EI, by the CRA's formulas. The salaries are made up; what they come to was checked against the CRA's
 * own payroll calculator, or is worked out by hand from the formulas.
 */

const provinces: ReadonlyArray<TaxingProvince> = ["AB", "BC", "MB", "NB", "NL", "NS", "NT", "NU", "ON", "PE", "SK", "YT"]
const on = (t: PayTables, taxable: number, baseContributions: number, ei: number) => incomeTax(t, { taxable, baseContributions, ei, employment: taxable })
/** One pay, twice a month, with no benefits. */
const pay = (t: PayTables, dollars: number, soFar: YearSoFar = newYear) =>
  withhold({ gross: $(dollars), benefits: $(0), insurableBenefits: $(0), rrsp: $(0) }, soFar, 24, t)

const holdsTogether = (name: string, brackets: ReadonlyArray<Bracket>): void => {
  expect(brackets[0], name).toMatchObject({ from: 0, less: 0 })
  brackets.slice(1).forEach((b, i) => {
    const below = brackets[i]!
    expect(b.from, name).toBeGreaterThan(below.from)
    expect(Math.abs(below.less + (b.rate - below.rate) * b.from - b.less), `${name}, from ${b.from}`).toBeLessThanOrEqual(1)
  })
}

describe("the tables", () => {
  it("hold together, so a figure typed wrong shows up (PT-25)", () => {
    for (const t of published) {
      holdsTogether(`${t.year} federal`, t.federal.brackets)
      expect(Object.keys(t.provinces).toSorted()).toEqual(provinces.toSorted())
      expect(Object.keys(t.seniors.provinces).toSorted()).toEqual(provinces.toSorted())
      const all = [t.provinces, ...t.withheld.map((w) => w.provinces)]
      all.forEach((some) => Object.entries(some).forEach(([p, tax]) => holdsTogether(`${t.year} ${p}`, tax.brackets)))
    }
  })
  it("are carried forward past the newest year (PT-27)", () => {
    expect(yearTables(2029, "AB")).toEqual({ ...yearTables(2027, "AB"), isCarriedForward: true })
    expect(yearTables(2027, "AB").isCarriedForward).toBe(false)
    expect(withholdingTables(d("2028-03-01"), "BC").provincial.brackets[0]!.rate).toBe(0.056)
  })
  it("are withheld with at other rates for part of 2026 (PT-26)", () => {
    const lowest = (t: PayTables) => t.provincial.brackets[0]!.rate
    expect(lowest(withholdingTables(d("2026-06-30"), "BC"))).toBe(0.0506)
    expect(lowest(withholdingTables(d("2026-07-01"), "BC"))).toBe(0.0614)
    expect(lowest(yearTables(2026, "BC"))).toBe(0.056)
    // British Columbia's reduction was gone above $41,722 before July, and above $44,952 from then.
    expect(on(withholdingTables(d("2026-03-13"), "BC"), 42_000, 0, 0).provincial).toBeCloseTo(0.0506 * (42_000 - 13_216), 6)
    expect(on(withholdingTables(d("2026-07-01"), "BC"), 42_000, 0, 0).provincial).toBeCloseTo(0.0614 * (42_000 - 13_216) - (805 - 16_430 * 0.0356), 6)
    const basicIn = (t: PayTables) => t.provincial.basic
    expect([d("2026-01-15"), d("2026-12-15")].map((day) => basicIn(withholdingTables(day, "NL"))))
      .toEqual([{ kind: "fixed", amount: 11_188 }, { kind: "fixed", amount: 15_000 }])
    expect(basicIn(yearTables(2026, "NL"))).toEqual({ kind: "fixed", amount: 13_094 })
    expect(withholdingTables(d("2026-02-01"), "PE").provincial.brackets).toHaveLength(5)
    expect(withholdingTables(d("2026-08-01"), "PE").provincial.brackets.at(-1)!.rate).toBe(0.21)
    // Everywhere else, they're the year's all year.
    expect(withholdingTables(d("2026-02-01"), "ON")).toEqual(yearTables(2026, "ON"))
  })
  it("use Alberta's tax for Quebec, with Quebec's own contributions", () => {
    const quebec = yearTables(2027, "QC"), alberta = yearTables(2027, "AB")
    expect(quebec.taxedBy).toBe("AB")
    expect(on(quebec, 60_000, 2_700, 900)).toEqual(on(alberta, 60_000, 2_700, 900))
    expect(quebec.contributions).not.toEqual(alberta.contributions)
    provinces.forEach((p) => expect(yearTables(2027, p).contributions).toBe(alberta.contributions))
    expect(yearTables(2027, "ON", "QC")).toEqual({ ...yearTables(2027, "ON"), contributions: quebec.contributions })
  })
})

describe("each province's own rules", () => {
  it("Ontario's health premium, surtax and reduction", () => {
    const t = yearTables(2027, "ON")
    const middling = on(t, 60_000, 2_700, 984)
    expect(middling.federal).toBeCloseTo(5_305.58, 2)
    expect(middling.provincial).toBeCloseTo(2_978.2775, 4)
    expect(on(t, 20_000, 900, 300).provincial).toBe(0)
    expect(on(t, 30_000, 1_300, 450).provincial).toBeCloseTo(1_056.9445, 4)
    expect(on(t, 200_000, 3_477, 1_161.12).provincial).toBeCloseTo(24_043.9473, 3)
  })
  it("British Columbia's reduction, less as income rises", () => {
    const t = yearTables(2027, "BC")
    expect(on(t, 30_000, 1_300, 450).provincial).toBeCloseTo(309.612, 3)
    expect(on(t, 50_000, 2_300, 820).provincial).toBeCloseTo(1_885.184, 3)
  })
  it("Manitoba's basic amount phases out, and Yukon's is the federal one (PT-36)", () => {
    const manitoba = yearTables(2027, "MB").provincial
    expect([150_000, 250_001, 300_000, 450_000].map((income) => provincialBasicAmount(manitoba, income, 0))).toEqual([15_780, 11_834.92, 7_890, 0])
    const yukon = yearTables(2027, "YT")
    expect(provincialBasicAmount(yukon.provincial, 60_000, federalBasicAmount(yukon.federal, 60_000))).toBe(16_879)
    expect(on(yukon, 60_000, 2_700, 984).provincial).toBeCloseTo(2_425.408, 3)
  })
  it("the federal basic amount falls between the fourth bracket and the fifth", () => {
    const { federal } = yearTables(2027, "AB")
    expect([186_157, (186_157 + 265_203) / 2, 265_203, 900_000].map((income) => federalBasicAmount(federal, income))).toEqual([16_879, (16_879 + 15_214) / 2, 15_214, 15_214])
  })
})

describe("one pay", () => {
  it("rounds half a cent up, however the computer holds it (PT-30)", () => {
    expect([0.0163 * 1_250, -0.0163 * 1_250, 16.314996, -16.314996, 0.004999, 1_234_567.885, 1_234_567.884].map(toCents))
      .toEqual([2_038, -2_038, 1_631, -1_631, 0, 123_456_789, 123_456_788])
    expect(pay(withholdingTables(d("2026-03-13"), "AB"), 1_250).ei).toBe($(20.38))
    expect(pay(withholdingTables(d("2026-03-13"), "AB"), 1_000.92).ei).toBe($(16.31))
  })
  it("comes to what the CRA's calculator has, everywhere in 2027 (PT-28)", () => {
    const amounts = [1_250, 3_000, 9_000], federal = [55.80, 313.33, 1_782.73], cpp = [63.49, 164.11, 509.11], ei = [20.50, 49.20, 147.60]
    const provincial: Readonly<Record<TaxingProvince, ReadonlyArray<number>>> = {
      AB: [15.86, 153.01, 803.82], BC: [11.89, 143.58, 900.01], MB: [54.92, 249.78, 1_231.68], NB: [54.70, 240.89, 1_182.20],
      NL: [45.27, 247.15, 1_214.38], NS: [57.26, 305.61, 1_408.85], NT: [22.89, 137.62, 834.13], NU: [13.02, 95.44, 622.55],
      ON: [43.48, 165.70, 1_117.75], PE: [51.40, 274.45, 1_351.89], SK: [28.76, 211.82, 998.36], YT: [25.51, 141.50, 773.24]
    }
    for (const p of provinces) {
      amounts.forEach((gross, i) => {
        const w = pay(withholdingTables(d("2027-01-15"), p), gross)
        expect([w.incomeTax, w.cpp, w.cpp2, w.ei], `${p} ${gross}`).toEqual([$(federal[i]! + provincial[p][i]!), $(cpp[i]!), 0, $(ei[i]!)])
      })
    }
  })
  it("and in 2026, before and after July's changes", () => {
    const cases: ReadonlyArray<readonly [Province, string, number, number, number, number, number, number?]> = [
      ["BC", "2026-12-15", 3_000, 319.59, 150.69, 169.82, 48.90], ["NL", "2026-12-15", 3_000, 319.59, 252.17, 169.82, 48.90],
      ["PE", "2026-12-15", 3_000, 319.59, 274.06, 169.82, 48.90], ["ON", "2026-12-15", 3_000, 319.59, 167.98, 169.82, 48.90],
      // A cent apart: the CRA's calculator rounds the pay's whole tax, and this rounds each part of it.
      ["PE", "2026-12-15", 9_000, 1_802.96, 1_357.66, 526.82, 146.70, 1],
      ["BC", "2026-12-15", 1_250, 58.22, 10.29, 65.70, 20.38], ["BC", "2026-03-13", 1_250, 58.22, 13.25, 65.70, 20.38],
      ["NL", "2026-03-13", 3_000, 319.59, 265.98, 169.82, 48.90], ["PE", "2026-03-13", 9_000, 1_802.96, 1_346.26, 526.82, 146.70],
      ["PE", "2026-03-13", 5_991.79, 984.15, 780.41, 347.83, 97.67]
    ]
    for (const [p, day, gross, federal, provincial, cpp, ei, within = 0] of cases) {
      const w = pay(withholdingTables(d(day), p), gross)
      expect(Math.abs(w.incomeTax - $(federal + provincial)), `${p} ${day} ${gross}`).toBeLessThanOrEqual(within)
      expect([w.cpp, w.cpp2, w.ei]).toEqual([$(cpp), 0, $(ei)])
    }
  })
  it("shows its working (the spec's worked pay)", () => {
    const w = pay(withholdingTables(d("2027-01-15"), "AB"), 3_000)
    expect(w).toMatchObject({ incomeTax: $(466.34), cpp: $(164.11), cpp2: 0, ei: $(49.20), federal: 7_519.84, provincial: 3_672.31 })
    expect(w.enhanced).toBeCloseTo(28.54087, 5)
    expect(w.taxable).toBeCloseTo(71_315.01913, 5)
    expect(w.credits.base).toBeCloseTo(3_253.65913, 5)
    expect(w.credits.ei).toBe(1_161.12)
  })
  it("stops CPP and EI at the year's most, and starts CPP2 (PT-29)", () => {
    const t = yearTables(2026, "AB")
    const taken = (soFar: readonly [cpp: number, cpp2: number, ei: number, pensionable: number], benefits: number) => {
      const w = withhold({ gross: $(6_000), benefits: $(benefits), insurableBenefits: $(180), rrsp: $(360) },
        { cpp: $(soFar[0]), cpp2: $(soFar[1]), ei: $(soFar[2]), pensionable: $(soFar[3]) }, 24, t)
      return [w.incomeTax, w.cpp, w.cpp2, w.ei]
    }
    expect(taken([720, 0, 200, 12_360], 180)).toEqual([$(1_372.59), $(359.03), 0, $(100.73)])
    expect(taken([4_030.45, 0, 1_093.07, 72_000], 180)).toEqual([$(1_330.66), $(200), $(143.20), $(30)])
    expect(taken([4_230.45, 416, 1_123.07, 90_000], 205)).toEqual([$(1_403.31), 0, 0, 0])
  })
  it("takes QPP and Quebec's EI in Quebec (PT-31)", () => {
    const w = pay(withholdingTables(d("2027-01-15"), "QC"), 3_000)
    expect([w.cpp, w.cpp2, w.ei]).toEqual([$(179.81), 0, $(38.70)])
    expect(w.enhanced).toBeCloseTo(179.81 / 6.3, 6)
  })
})

describe("tax without work", () => {
  it("claims for age from 65, less above an income, and for a pension", () => {
    const { provinces: by } = yearTables(2026, "AB").seniors
    expect(seniorsClaim(by.AB, { income: 40_000, pension: 5_000, age: 66 })).toBe(6_345 + 1_753)
    expect(seniorsClaim(by.AB, { income: 60_000, pension: 5_000, age: 66 })).toBeCloseTo(6_345 - 0.15 * 12_766 + 1_753, 6)
    expect(seniorsClaim(by.AB, { income: 40_000, pension: 500, age: 64 })).toBe(500)
    expect(seniorsClaim(by.SK, { income: 200_000, pension: 0, age: 65 })).toBe(2_569)
    expect(seniorsClaim(by.SK, { income: 20_000, pension: 0, age: 64 })).toBe(0)
  })
  it("comes to the year's tax in each province's rules (PT-52)", () => {
    const tax = (p: Province, income: number, pension: number, age: number) => {
      const t = taxWithoutWork(yearTables(2026, p), { income, pension, age })
      return t.federal + t.provincial
    }
    expect(tax("ON", 40_000, 10_000, 70)).toBeCloseTo(1_727.60 + 953.0865 + 450, 3)
    expect(tax("AB", 45_000, 10_000, 70)).toBeCloseTo(2_427.60 + 1_130.64, 3)
    expect(tax("SK", 50_000, 0, 66)).toBeCloseTo(7_000 - 0.14 * (16_452 + 8_672.80) + 5_250 - 0.105 * (20_381 + 4_990.05 + 2_569), 3)
    expect(tax("SK", 50_000, 0, 64)).toBeGreaterThan(tax("SK", 50_000, 0, 66))
    expect(tax("QC", 45_000, 10_000, 70)).toBe(tax("AB", 45_000, 10_000, 70))
    expect([tax("NU", 0, 0, 70), tax("ON", 15_000, 0, 70)]).toEqual([0, 0])
  })
})
