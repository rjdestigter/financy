import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { businessCalendar } from "../src/contexts/calendar/index.ts"
import {
  employmentOf, grossOf, handlePayroll, isInsurable, isOneTime, type Job, type JobPay, netOf, type PaidBy, type PayrollCommand, type PayStatement, paydayStatement,
  paysOf, problemWithStatement, raisedBy, raisesOf, replacedRaise, statementNear, totalOf, withoutBonusInSalary, yearEnd, yearOf
} from "../src/contexts/payroll/index.ts"
import { Days, Money } from "../src/shared-kernel/index.ts"
import { $, d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"
import { coming, doing, filed, jobOf, paidTwiceMonthly, type Said, statement } from "./support/pay.ts"

/* A job's pays, worked out from its statements. The households and figures are made up. */

const twice = paidTwiceMonthly("2026-01-01")
const byYear = (job: Job, by: PaidBy, year: number): ReadonlyArray<JobPay> => paysOf(job, by, d(`${year}-12-31`)).filter((p) => yearOf(p) === year)
const estimate = (job: Job, by: PaidBy, year: number) =>
  yearEnd(year, [{ job, pays: byYear(job, by, year) }], by.home, { income: Money.zero, rrsp: Money.zero })!
const refusal = (job: Job, command: PayrollCommand) => {
  const done = handlePayroll({ main: job }, command)
  return Result.isFailure(done) ? done.failure.message : undefined
}
const nearest = (job: Job, by: PaidBy, day: string) =>
  coming(job, by, Days.addDays(d(day), 10)).find((p) => Math.abs(p.pay.payDate - d(day)) <= 3)?.pay

// ── $3,000 twice a month, 4% to an RRSP that's matched, $50 of premiums ─────────────────────────────────────────────

const regular: Said = ["Regular", "earning", 3000]
const usual = (tax: number, rrsp = 120): ReadonlyArray<Said> =>
  [["Income tax", "incomeTax", tax], ["RRSP", "rrsp", rrsp], ["Employer RRSP", "benefit", rrsp], ["Health & dental", "deduction", 50]]
const matched = filed(jobOf(), statement("2026-10-15", regular, ...usual(600)), statement("2026-10-30", regular, ...usual(600)))

describe("the sample household's pays", () => {
  it("are worked out the way its statements have them", () => {
    const h = demo(), job = h.payroll.main!, item = h.scheduling.items.find((i) => i.id === job.ruleID)!
    const by: PaidBy = { schedule: item.schedule, calendar: businessCalendar(h.daysOff), home: h.daysOff.province }
    const newest = job.statements.toSorted((a, b) => a.payDate - b.payDate)
    // Every statement but the first two of a year, worked out from the ones before it.
    const wrong = newest.flatMap((s, i) => {
      if (i < 2) return []
      const ahead = coming({ ...job, statements: newest.slice(0, i) }, by, s.payDate).at(-1)!.pay
      return ahead.payDate === s.payDate && ahead.net === s.net ? [] : [`${s.payDate}: ${ahead.payDate} ${ahead.net} for ${s.net}`]
    })
    expect(wrong).toEqual([])
  })
})

describe("coming pays", () => {
  it("are the same each payday, until the year's most is paid (PT-37)", () => {
    const job = filed(jobOf(), statement("2026-10-30", ["Regular", "earning", 3000, 60_000], ["Income tax", "incomeTax", 600]))
    const year = estimate(job, twice, 2026)
    expect(year).toMatchObject({ fromStatements: 1, workedOut: 23, employment: $(72_000) })
    expect(byYear(job, twice, 2026).filter((p) => p.pay.payDate <= d("2026-01-31")).map((p) => [grossOf(p.pay), p.working === undefined]))
      .toEqual([[$(3000), false], [$(3000), false]])
  })
  it("add up, and each is on a payday", () => {
    for (const { pay, payday } of byYear(matched, twice, 2027)) {
      expect(netOf(pay)).toBe(pay.net)
      expect(payday).toBeDefined()
    }
  })
  it("copy a benefit only when it's on the last two pays", () => {
    const gift = filed(matched, statement("2026-11-13", regular, ...usual(600), ["Gift card", "benefit", 100]))
    expect(coming(gift, twice, d("2026-12-15")).at(-1)!.pay.items.map((i) => i.name)).not.toContain("Gift card")
    const parking = [["Parking", "benefit", 40]] satisfies ReadonlyArray<Said>
    const both = filed(jobOf(), statement("2026-10-15", regular, ...parking), statement("2026-11-13", regular, ...parking))
    expect(coming(both, twice, d("2026-12-15")).at(-1)!.pay.items.map((i) => i.name)).toContain("Parking")
  })
  it("take each statement once, when it comes days after the payday (PT-12)", () => {
    const weekly: PaidBy = { ...twice, schedule: { ...twice.schedule, recurrence: { kind: "weekly", weeks: 1, anchor: d("2026-10-02") }, shift: "keep", start: d("2026-10-01"), end: { kind: "on", day: d("2026-10-09") } } }
    const job = filed(jobOf(), ...["2026-10-06", "2026-10-13"].map((day) => statement(day, regular, ["Income tax", "incomeTax", 600])))
    expect(estimate(job, weekly, 2026)).toMatchObject({ fromStatements: 2, workedOut: 0, employment: $(6000) })
  })
  it("are none without a salary to go by (PT-17)", () => {
    const only = filed(jobOf(), statement("2026-11-06", ["Bonus", "earning", 10_000], ["Income tax", "incomeTax", 4000]))
    expect(only.salary).toEqual([])
    expect(coming(only, twice, d("2027-12-31"))).toEqual([])
    const set = filed(jobOf({ salary: [{ from: d("2026-01-01"), gross: $(3000) }], rrspRate: 0.05 }), statement("2026-11-06", ["Bonus", "earning", 10_000]))
    expect(set).toMatchObject({ salary: [{ from: d("2026-01-01"), gross: $(3000) }], rrspRate: 0.05 })
  })
  it("never take money out of the account, whatever goes into the RRSP", () => {
    for (const rrspRate of [0.7, 0.9, 1]) {
      const pays = byYear({ ...jobOf({ salary: [{ from: d("2026-01-01"), gross: $(3000) }] }), rrspRate, employerRRSPRate: 0.04 }, twice, 2026)
      expect(pays).toHaveLength(24)
      for (const { pay } of pays) {
        expect(pay.net).toBeGreaterThanOrEqual(0)
        expect(netOf(pay)).toBe(pay.net)
      }
    }
    const [all] = byYear({ ...jobOf({ salary: [{ from: d("2026-01-01"), gross: $(3000) }] }), rrspRate: 1 }, twice, 2026)
    expect([all!.pay.net, totalOf(all!.pay, "rrsp")]).toEqual([0, $(3000 - 169.82 - 48.9)])
    // Premiums of a full pay, on one that's cut to next to nothing.
    const cut = { ...matched, salary: [...matched.salary, { from: d("2026-12-01"), gross: $(40) }] }
    expect(byYear(cut, twice, 2026).at(-1)!.pay.net).toBe(0)
  })
  it("start at the gross that was set, when the job starts later (PT-02)", () => {
    const later = paidTwiceMonthly("2029-02-01"), job = jobOf({ salary: [{ from: d("2026-12-05"), gross: $(3000) }], yearlyRaise: 0.05 })
    const pays = paysOf(job, later, d("2030-12-31"))
    expect(pays[0]!.pay.payDate).toBe(d("2029-02-15"))
    expect(grossOf(pays[0]!.pay)).toBe($(3000))
    expect(grossOf(pays.at(-1)!.pay)).toBe($(3150))
    expect(yearEnd(2026, [{ job, pays: byYear(job, later, 2026) }], "AB", { income: Money.zero, rrsp: Money.zero })).toBeUndefined()
  })
})

describe("a bonus", () => {
  const cases: ReadonlyArray<readonly [string, PayStatement, number]> = [
    ["beside the regular pay", statement("2026-11-13", regular, ["Bonus", "earning", 10_000], ...usual(4500)), 0],
    ["listed first", statement("2026-11-13", ["Bonus", "earning", 10_000], regular, ...usual(4500)), 0],
    ["with RRSP taken off it too", statement("2026-11-13", regular, ["Bonus", "earning", 10_000], ...usual(4500, 520)), 400],
    ["on its own", statement("2026-11-06", ["Bonus", "earning", 10_000], ["Income tax", "incomeTax", 4000]), 0]
  ]
  it.each(cases)("%s isn't salary, and is in the year once (PT-13)", (_, s, match) => {
    const job = filed(matched, s), next = coming(job, twice, d("2026-12-31")).filter((p) => p.pay.payDate > s.payDate).map((p) => p.pay)
    expect(next.length).toBeGreaterThan(2)
    for (const pay of next) {
      expect([grossOf(pay), totalOf(pay, "rrsp"), totalOf(pay, "benefit"), totalOf(pay, "deduction"), pay.items[0]!.name])
        .toEqual([$(3000), $(120), $(120), $(50), "Regular"])
    }
    expect(estimate(job, twice, 2026).employment - estimate(matched, twice, 2026).employment).toBe($(10_000 + match))
  })
  it("a few days before a payday leaves that day's pay to come (PT-14)", () => {
    const before = filed(matched, statement("2026-11-13", regular, ...usual(600)), statement("2026-11-30", regular, ...usual(600)))
    const after = filed(before, statement("2026-12-11", ["Bonus", "earning", 10_000], ["Income tax", "incomeTax", 4000]))
    const dec15 = paysOf(after, twice, d("2026-12-31")).find((p) => p.payday === d("2026-12-15"))!
    expect([grossOf(dec15.pay), dec15.working !== undefined]).toEqual([$(3000), true])
    const [was, is] = [estimate(before, twice, 2026), estimate(after, twice, 2026)]
    expect([is.employment - was.employment, is.fromStatements - was.fromStatements, is.workedOut - was.workedOut]).toEqual([$(10_000), 1, 0])
  })
  it.each(["2026-10-22", "2026-10-16", "2026-08-15"])("on %s counts towards the year's CPP (PT-16)", (day) => {
    const pay = (on: string, name: string, gross: number, tax: number, cpp: number) =>
      statement(on, [name, "earning", gross], ["Income tax", "incomeTax", tax], ["CPP", "cpp", cpp])
    const job = filed(jobOf(), ...["2026-08-14", "2026-10-15", "2026-10-30"].map((on) => pay(on, "Regular", 3000, 600, 169.82)))
    const also = filed(job, pay(day, "Bonus", 10_000, 4000, 500)), was = estimate(job, twice, 2026), is = estimate(also, twice, 2026)
    expect([is.fromStatements, is.workedOut, is.employment - was.employment]).toEqual([4, was.workedOut, $(10_000)])
    expect(was.cpp).toBeLessThan(is.cpp)
    expect(is.cpp).toBe($(4230.45))
    const last = (j: Job) => totalOf(byYear(j, twice, 2026).at(-1)!.pay, "cpp")
    expect(last(also)).toBeLessThan(last(job))
    expect(byYear(also, twice, 2026).filter((p) => p.payday !== undefined).map((p) => grossOf(p.pay))).toEqual(Array(24).fill($(3000)))
  })
  it("goes by its name, in English and French", () => {
    const isOnce = (name: string) => isOneTime({ name, kind: "earning", amount: $(1000) })
    const once = ["Bonus", "ANNUAL BONUS", "Sign-on bonus", "Back pay", "Back-Pay", "Backpay", "Retro pay", "Retroactive pay", "Boni", "BONI ANNUEL", "Prime",
      "Prime de rendement", "Prime de fin d’année", "PRIME DE FIN D'ANNEE", "Rétro", "Paie rétroactive", "Salaire retroactif", "Rappel de salaire", "Arriérés de salaire"]
    const again = ["Sabbatical", "Vacation", "Vacances", "Overtime", "Temps supplémentaire", "Commission", "Spot award", "Feedback payment", "Prime de quart",
      "Prime de nuit", "Rappel au travail", "Call-back pay", "Call back pay"]
    expect(once.filter((n) => !isOnce(n))).toEqual([])
    expect(again.filter(isOnce)).toEqual([])
    expect(isInsurable({ name: "Bonus points", kind: "benefit", amount: $(1) })).toBe(true)
    expect(isInsurable({ name: "Prime", kind: "benefit", amount: $(1) })).toBe(false)
  })
  it("beside a raise with back pay leaves the raise", () => {
    const job = filed(matched, statement("2026-11-13", ["Regular", "earning", 3200], ["Retro pay", "earning", 400], ...usual(800, 128)))
    expect(nearest(job, twice, "2026-11-30")).toMatchObject({ items: expect.arrayContaining([expect.objectContaining({ name: "Regular", amount: $(3200) })]) })
  })
  it("that a statement turns out to be takes back the salary learned from it", () => {
    const wrong = filed(matched, statement("2026-11-13", ["Regular", "earning", 10_000], ["Income tax", "incomeTax", 4000]))
    const right = filed(wrong, statement("2026-11-13", ["Bonus", "earning", 10_000], ["Income tax", "incomeTax", 4000]))
    expect(right.salary).toEqual(matched.salary)
    expect(right.statements).toHaveLength(3)
  })
})

describe("filing a statement", () => {
  it("is refused when it doesn't add up (PT-05)", () => {
    const s = statement("2026-10-30", ["Regular", "earning", 6000], ["Federal Tax", "incomeTax", 2000])
    expect(problemWithStatement(s)).toBeUndefined()
    expect(problemWithStatement({ ...s, net: $(4000.01) })).toContain("not the net pay of $4,000.01")
    expect(refusal(jobOf(), { kind: "fileStatement", at: 0, statement: { ...s, net: $(4000.01) } })).toContain("Check each item")
  })
  it("takes pay that's taken back off the gross, and off what the RRSP is a share of (PT-06, PT-07)", () => {
    const s = statement("2026-10-30", ["Regular", "earning", 4000], ["Unpaid leave", "earning", -200], ["Income tax", "incomeTax", 600], ["CPP", "cpp", 200],
      ["EI", "ei", 45], ["RRSP", "rrsp", 152], ["Employer RRSP", "benefit", 152])
    expect([grossOf(s), s.net]).toEqual([$(3800), $(2803)])
    expect(filed(jobOf(), s)).toMatchObject({ rrspRate: 0.04, employerRRSPRate: 0.04, salary: [{ from: s.payDate, gross: $(4000) }] })
  })
  it("late says the same as in order, and what's known now stays", () => {
    const oct = statement("2026-10-15", ["Regular", "earning", 3000]), less = statement("2026-11-13", ["Regular", "earning", 2500]), nov = statement("2026-11-30", ["Regular", "earning", 4000])
    const steps = (...in_: ReadonlyArray<PayStatement>) => filed(jobOf(), ...in_).salary
    expect(steps(nov, oct)).toEqual(steps(oct, nov))
    expect(steps(nov, oct).map((s) => s.gross)).toEqual([$(3000), $(4000)])
    expect(steps(nov, less, oct)).toEqual(steps(oct, less, nov))
    // One that's less, between two alike, is only for its own time.
    const same = statement("2026-11-30", ["Regular", "earning", 3000])
    expect(steps(oct, same, less)).toEqual(steps(oct, less, same))
  })
  it("again for the same day keeps its place and its document", () => {
    const [first] = matched.statements, again = statement("2026-10-15", regular, ...usual(610))
    const job = filed({ ...matched, statements: matched.statements.with(0, { ...first!, document: "stub.pdf" }) }, again)
    expect(job.statements).toHaveLength(2)
    expect(job.statements[0]).toMatchObject({ id: first!.id, document: "stub.pdf", net: again.net })
  })
  it("goes to the nearest payday, within four days (PT-10)", () => {
    const job = filed(jobOf(), statement("2026-12-11", ["Bonus", "earning", 3000]), statement("2026-12-18", regular))
    expect(statementNear(job, d("2026-12-13"))?.payDate).toBe(d("2026-12-11"))
    expect(paydayStatement(job, d("2026-12-15"))?.payDate).toBe(d("2026-12-18"))
    expect(statementNear(job, d("2026-12-23"))).toBeUndefined()
  })
})

// ── Raises ──────────────────────────────────────────────────────────────────────────────────────────────────────────

const paid = (day: string, gross: number): PayStatement =>
  statement(day, ["Regular", "earning", gross], ["Income tax", "incomeTax", gross * 0.15], ["CPP", "cpp", gross * 0.05], ["EI", "ei", gross * 0.016])
const raise = (from: string, gross: number): PayrollCommand => ({ kind: "recordRaise", at: 0, raise: { from: d(from), gross: $(gross) } })
const having = (job: Job, ...commands: ReadonlyArray<PayrollCommand>): Job => doing({ main: job }, ...commands).main!
const rising = { ...filed(jobOf(), paid("2026-11-30", 4000)), yearlyRaise: 0.03 }
const grossNear = (job: Job, day: string) => { const pay = nearest(job, twice, day); return pay && grossOf(pay) }

describe("a raise", () => {
  it("is recorded only for after what's known (PT-20)", () => {
    expect(refusal(rising, raise("2026-11-30", 4200))).toContain("Pick a later day")
    expect(refusal(rising, raise("2026-11-01", 4200))).toContain("Pick a later day")
    expect(refusal(rising, raise("2027-03-01", 0))).toBeDefined()
    expect(refusal(rising, raise("2027-03-01", 10_000_001))).toContain("$10,000,000")
    expect(refusal(jobOf(), raise("2027-03-01", 4200))).toContain("Set the gross")
    expect(raisesOf(having(rising, raise("2027-03-01", 4150), raise("2027-03-01", 4200)))).toEqual([{ from: d("2027-03-01"), gross: $(4200) }])
  })
  it("takes the place of the yearly one until it's there (PT-18)", () => {
    expect(grossNear(rising, "2027-01-15")).toBe($(4120))
    const job = having(rising, raise("2027-03-01", 4200))
    expect(["2027-01-15", "2027-02-26", "2027-03-15", "2027-12-31", "2028-01-14"].map((day) => grossNear(job, day)))
      .toEqual([$(4000), $(4000), $(4200), $(4200), $(4326)])
    const without = having(job, { kind: "removeRaise", at: 0, from: d("2027-03-01") })
    expect(raisesOf(without)).toEqual([])
    expect(grossNear(without, "2027-03-15")).toBe($(4120))
  })
  it("stays until a statement from its day on takes over (PT-21)", () => {
    const planned = having(rising, raise("2027-03-01", 4200)), before = filed(planned, paid("2026-12-15", 4000), paid("2026-12-31", 4050))
    expect(raisesOf(before)).toEqual([{ from: d("2027-03-01"), gross: $(4200) }])
    expect([grossNear(before, "2027-01-15"), grossNear(before, "2027-03-15")]).toEqual([$(4050), $(4200)])
    const after = filed(before, paid("2027-03-15", 4180))
    expect(raisesOf(after)).toEqual([])
    expect(grossNear(after, "2027-03-31")).toBe($(4180))
    expect(replacedRaise(after)).toMatchObject({ raise: { gross: $(4200) }, statement: { payDate: d("2027-03-15") } })
  })
  it("that a statement confirms counts yearly raises from it", () => {
    const job = filed(having(rising, raise("2027-03-01", 4200)), paid("2028-01-14", 4200))
    expect([raisesOf(job), grossNear(job, "2028-02-15"), grossNear(job, "2029-01-15")]).toEqual([[], $(4200), $(4326)])
    expect(replacedRaise(job)).toBeUndefined()
  })
  it("isn't what a later statement says of the salary", () => {
    const job = filed(rising, paid("2027-03-15", 4300))
    expect([raisesOf(job), grossNear(job, "2027-01-15")]).toEqual([[], $(4120)])
  })
  it("recorded before the first statement stays, and the gross that was set goes", () => {
    const set = having(jobOf({ salary: [{ from: d("2026-12-05"), gross: $(4000) }] }), raise("2027-06-01", 4500))
    const job = filed(set, paid("2026-11-30", 4300))
    expect(raisesOf(job)).toEqual([{ from: d("2027-06-01"), gross: $(4500) }])
    expect([grossNear(job, "2026-12-15"), grossNear(job, "2027-06-15")]).toEqual([$(4300), $(4500)])
    // At the raise's own gross, the statement still says it for its own day.
    const same = having(filed(set, paid("2026-11-30", 4500)), { kind: "removeRaise", at: 0, from: d("2027-06-01") })
    expect(same.salary).toEqual([{ from: d("2026-11-30"), gross: $(4500) }])
    expect(replacedRaise(filed(jobOf({ salary: [{ from: d("2026-12-05"), gross: $(4000) }] }), paid("2026-12-15", 4300)))).toBeUndefined()
  })
  it("stays when the gross is set", () => {
    const set = having(jobOf({ salary: [{ from: d("2026-06-01"), gross: $(4000) }] }), raise("2027-06-01", 4400), { kind: "setGross", at: 0, gross: $(4100), today: d("2026-12-05") })
    expect(set.salary).toEqual([{ from: d("2026-12-05"), gross: $(4100) }, { from: d("2027-06-01"), gross: $(4400) }])
    expect(refusal(rising, { kind: "setGross", at: 0, gross: $(4100), today: d("2026-12-05") })).toBeDefined()
  })
  it("that was replaced is said until it's forgotten or another statement comes", () => {
    const job = filed(having(rising, raise("2027-03-01", 4200)), paid("2027-03-15", 4000))
    expect(replacedRaise(job)?.raise).toEqual({ from: d("2027-03-01"), gross: $(4200) })
    expect(replacedRaise(filed(job, paid("2027-03-31", 4000)))).toBeUndefined()
    expect(replacedRaise(filed(job, statement("2027-03-20", ["Bonus", "earning", 1000])))).toBeUndefined()
    const forgotten = having(job, { kind: "forgetReplacedRaise", at: 0 })
    expect(replacedRaise(forgotten)).toBeUndefined()
    expect(grossNear(forgotten, "2027-03-31")).toBe($(4000))
    const bonusAfterAll = filed(filed(having(rising, raise("2027-03-01", 4200)), paid("2027-03-15", 4180)), statement("2027-03-15", ["Bonus", "earning", 4180]))
    expect(raisesOf(bonusAfterAll)).toEqual([{ from: d("2027-03-01"), gross: $(4200) }])
    expect(replacedRaise(demo().payroll.main!)).toBeUndefined()
  })
  it("isn't recorded where a bonus was at that gross (PT-22)", () => {
    const job = filed(rising, statement("2026-12-15", ["Bonus", "earning", 4200], ["Income tax", "incomeTax", 1200]))
    expect(refusal(job, raise("2026-12-15", 4200))).toContain("bonus")
    expect(withoutBonusInSalary(having(job, raise("2026-12-15", 4210))).salary).toContainEqual({ from: d("2026-12-15"), gross: $(4210) })
  })
  it("each year stops at the most a pay can be (PT-23)", () => {
    const huge = coming({ ...rising, yearlyRaise: 5 }, twice, d("2060-12-31"))
    expect(grossOf(huge.at(-1)!.pay)).toBe($(10_000_000))
    for (const base of [0, 4000, 10_000_000, 20_000_000].map($)) {
      for (const by of [-3, -1, -0.5, 0.02, 1, 5, 1e300, Infinity]) {
        const grown = [0, 1, 13, 34, 200, 5000].map((n) => raisedBy(base, by, n))
        expect(grown.every((g) => g >= 0 && g <= Math.max(base, $(10_000_000)))).toBe(true)
        if (by > 0) expect(grown).toEqual(grown.toSorted((a, b) => a - b))
        if (by <= -1) expect(grown.slice(1).every((g) => g === 0)).toBe(true)
      }
    }
  })
})

describe("a bonus that an older app took for salary", () => {
  const asSaved = (job: Job, s: PayStatement): Job => ({
    ...job, salary: [...job.salary.filter((x) => x.from < s.payDate), { from: s.payDate, gross: grossOf(s) }], rrspRate: totalOf(s, "rrsp") / grossOf(s)
  })
  it.each([
    ["beside", statement("2026-11-13", regular, ["Bonus", "earning", 10_000], ...usual(4500))],
    ["on its own", statement("2026-11-06", ["Bonus", "earning", 10_000], ["Income tax", "incomeTax", 4000])]
  ])("%s is put right, once", (_, s) => {
    const right = filed(matched, s), put = withoutBonusInSalary(asSaved(right, s))
    expect(put).toMatchObject({ salary: right.salary, rrspRate: right.rrspRate })
    expect(withoutBonusInSalary(put)).toEqual(put)
  })
  it("leaves a job alone that has no one-time pay, or nothing else", () => {
    const byHand = { ...matched, rrspRate: 0.07, salary: [...matched.salary, { from: d("2026-12-01"), gross: $(3333) }] }
    expect(withoutBonusInSalary(byHand)).toEqual(byHand)
    const only = asSaved(jobOf(), statement("2026-11-06", ["Bonus", "earning", 10_000]))
    expect(withoutBonusInSalary({ ...only, statements: [statement("2026-11-06", ["Bonus", "earning", 10_000])] }).salary).toEqual(only.salary)
  })
})

// ── Quebec ──────────────────────────────────────────────────────────────────────────────────────────────────────────

describe("a job in Quebec", () => {
  const home = { ...paidTwiceMonthly("2026-01-01"), home: "ON" } as const
  const jobWith = (gross: number, ...more: ReadonlyArray<Said>) =>
    filed(jobOf(), statement("2026-11-30", ["Salaire régulier", "earning", gross], ["Impôt fédéral", "incomeTax", 310], ["RRQ", "cpp", 180], ["AE", "ei", 39.3], ...more))
  const qpip: Said = ["RQAP", "qpip", 14.82]
  const total = (pays: ReadonlyArray<JobPay>, kind: "cpp" | "cpp2" | "ei") => Money.sum(pays.map((p) => totalOf(p.pay, kind)))

  it("takes QPP and Quebec's EI, though the household is in Ontario (PT-31, PT-34)", () => {
    const [first] = byYear(jobWith(3000, qpip), home, 2027)
    expect([totalOf(first!.pay, "cpp"), totalOf(first!.pay, "ei"), totalOf(first!.pay, "cpp2")]).toEqual([$(179.81), $(38.7), 0])
    expect(first!.pay.items.map((i) => i.name)).toEqual(["Salaire régulier", "Impôt fédéral", "RRQ", "AE", "RQAP"])
    const [inOntario] = byYear(jobWith(3000), home, 2027)
    expect([totalOf(inOntario!.pay, "cpp"), totalOf(inOntario!.pay, "ei")]).toEqual([$(164.11), $(49.2)])
  })
  it("stops at Quebec's most, and nothing comes back (PT-31, PT-51)", () => {
    const high = jobWith(9000, qpip), pays = byYear(high, home, 2027)
    expect(pays).toHaveLength(24)
    expect([total(pays, "cpp"), total(pays, "cpp2"), total(pays, "ei")]).toEqual([$(4611.6), $(428), $(913.32)])
    expect(estimate(high, home, 2027)).toMatchObject({ overpaid: 0, cpp: $(4611.6), cpp2: $(428), ei: $(913.32), enhanced: $(4611.6 / 6.3 + 428), taxedBy: "ON" })
    expect(total(byYear(jobWith(3000), home, 2027), "ei")).toBe($(1161.12))
  })
  it("has no QPIP once a statement of the year has none, until January (PT-35)", () => {
    const [nov15, nov30] = [["2026-11-13", qpip], ["2026-11-30"]] as const
    const line = (day: string, ...more: ReadonlyArray<Said>) => statement(day, ["Salaire régulier", "earning", 3000], ...more)
    const job = filed(jobOf(), line(nov15[0], nov15[1]), line(nov30[0]))
    expect(nearest(job, home, "2026-12-15")!.items.some((i) => i.kind === "qpip")).toBe(false)
    expect(totalOf(nearest(job, home, "2027-01-15")!, "qpip")).toBe($(14.82))
  })
})

// ── The year's tax ──────────────────────────────────────────────────────────────────────────────────────────────────

describe("the year-end estimate", () => {
  it("gives no CPP or EI back with one job (PT-49)", () => {
    const s = statement("2026-10-30", ["Regular", "earning", 6000], ["Income tax", "incomeTax", 1400], ["CPP", "cpp", 200, 2000], ["CPP2", "cpp2", 0, 0], ["EI", "ei", 50, 600])
    const year = estimate(filed(jobOf(), s), twice, 2026)
    expect(year.overpaid).toBe(0)
    expect(year.cpp).toBeLessThanOrEqual($(4230.45))
    expect(year.ei).toBeLessThanOrEqual($(1123.07))
  })
  it("gives back what two employers took past the year's most (PT-01)", () => {
    const main = filed(jobOf(), paid("2026-11-30", 4000)), second = jobOf({ employer: "Second Cup of Tea", periodsPerYear: 12, salary: [{ from: d("2027-01-31"), gross: $(1500) }], yearlyRaise: 0.02 })
    const monthly: PaidBy = { ...twice, schedule: { ...twice.schedule, recurrence: { kind: "monthly", on: { kind: "last" } }, start: d("2027-01-31") } }
    const pays = byYear(second, monthly, 2027)
    expect(pays.map((p) => p.pay).every((p) => totalOf(p, "incomeTax") === 0 && p.net === $(1500) - totalOf(p, "cpp") - totalOf(p, "ei"))).toBe(true)
    expect(grossOf(byYear(second, monthly, 2028)[0]!.pay)).toBe($(1530))
    const both = yearEnd(2027, [{ job: main, pays: byYear(main, twice, 2027) }, { job: second, pays }], "AB", { income: Money.zero, rrsp: Money.zero })!
    expect(both).toMatchObject({ jobs: 2, employment: $(96_000 + 18_000) })
    expect(both.overpaid).toBeGreaterThan(0)
    expect(both.refund).toBe(both.withheld + both.overpaid - both.federal - both.provincial)
  })
  it("counts other income, and RRSP that isn't from pay", () => {
    const pays = byYear(matched, twice, 2027), of = (income: number, rrsp: number) => yearEnd(2027, [{ job: matched, pays }], "AB", { income: $(income), rrsp: $(rrsp) })!
    expect(of(1000, 0).taxable - of(0, 0).taxable).toBe($(1000))
    expect(of(0, 5000).refund).toBeGreaterThan(of(0, 0).refund)
    expect(of(0, 0).employment).toBe(Money.sum(pays.map((p) => employmentOf(p.pay))))
  })
})

describe("jobs", () => {
  it("move up when the main one goes, which leaves its year-end figures (PT-03)", () => {
    const main = { ...matched, otherIncome: $(500), rrspRoom: $(9000), rrspRoomYear: 2027 }, second = jobOf({ employer: "Second" })
    const one = doing({}, { kind: "addJob", job: main }, { kind: "addJob", job: second }, { kind: "removeJob", at: 0 })
    expect(one).toEqual({ main: { ...second, otherIncome: $(500), rrspRoom: $(9000), rrspRoomYear: 2027 } })
    expect(doing(one, { kind: "removeJob", at: 0 })).toEqual({})
  })
  it("aren't two with one deposit", () => {
    const ruleID = demo().payroll.main!.ruleID!, h = { main: jobOf({ ruleID }) }
    expect(Result.isFailure(handlePayroll(h, { kind: "addJob", job: jobOf({ ruleID }) }))).toBe(true)
    expect(doing(h, { kind: "editJob", at: 0, details: { ruleID: undefined, yearlyRaise: 0.02 } }).main).toEqual(jobOf({ yearlyRaise: 0.02 }))
  })
})
