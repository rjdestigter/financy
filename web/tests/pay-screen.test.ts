import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { comingPays, columnsOf, jobFigures, jobWords, listedOf, startOf } from "../src/application/pay/coming.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import type { Dealing } from "../src/application/dealing.ts"
import {
  canRemove, editJob, forgetRaise, grossHint, lastDayHint, lastDayOf, newRaise, periodsHint, raiseHint, raiseRows, recordRaise, removalWords, removeJob, removeRaise, replacedWords, rrspHint,
  setGross, setLastDay, setYearEnd, usualLastDay
} from "../src/application/pay/job-changes.ts"
import { depositOf, paysThrough, sizeOfPay } from "../src/application/pay/job-pays.ts"
import { boxOf, mathGroups, mathNotes, taxMath } from "../src/application/pay/math-words.ts"
import { payStory } from "../src/application/pay/story.ts"
import { heldFigures, yearsTax } from "../src/application/pay/year-tax.ts"
import { countedWords, quebecNotice, roomLeftWords, taxRows, taxSubtitle, taxYears } from "../src/application/pay/year-tax-words.ts"
import { change, type Household, jobsOf } from "../src/contexts/household/index.ts"
import { deductionsOf, grossOf, grossOn, type Job } from "../src/contexts/payroll/index.ts"
import { Days, Money } from "../src/shared-kernel/index.ts"
import { marksOf, pinched, zoomedTo } from "../src/ui/tax-steps-zoom.ts"
import { $, account, d, income, ledger, row, settling, twiceMonthly } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"
import { filed, jobOf, statement } from "./support/pay.ts"

/* What the Pay screen says and changes, on the sample household and on jobs made up here. */

const today = d("2026-12-09"), theDemo = demo(), theJob = jobsOf(theDemo)[0]!
const does = (h: Household, dealt: Dealing): { readonly h: Household; readonly says: string } => {
  const { command, says } = Result.getOrThrow(dealt)
  return { h: Result.getOrThrow(change(h, command)), says }
}
const whyNot = (dealt: Dealing): string | undefined => (Result.isFailure(dealt) ? dealt.failure.message : undefined)
const mainOf = (h: Household): Job => jobsOf(h)[0]!

const chequing = account("Chequing", 5000, "2026-10-01")
const homeWith = (more: Partial<Job> = {}, { province = "AB", start = "2026-01-01" }: { readonly start?: string; readonly province?: Household["daysOff"]["province"] } = {}): Household => {
  const item = income("Prairie Tools deposit", 2000, { ...twiceMonthly(15, "last"), shift: "before", start: d(start) }, chequing), { mortgage: _, retirement: __, ...h } = theDemo
  return {
    ...h, ledger: ledger([chequing]), scheduling: { items: [item] }, daysOff: { ...h.daysOff, province },
    payroll: { main: jobOf({ employer: "Prairie Tools", ruleID: item.id, salary: [{ from: d("2026-01-01"), gross: $(3000) }], ...more }) }
  }
}

describe("a pay that isn't coming", () => {
  const h = homeWith(), job = mainOf(h), item = depositOf(h, job)!, skipped = d("2026-11-15")
  const given = (more: Partial<typeof item>): Household => ({ ...h, scheduling: { items: [{ ...item, ...more }] } })
  const days = (of: Household) => paysThrough(of, mainOf(of), d("2027-01-31")).filter((p) => p.pay.payDate >= d("2026-10-31")).map((p) => Days.toIso(p.pay.payDate))
  it("is in no year's tax and in no list, and the ones after it don't count its CPP", () => {
    const without = given({ skipped: [skipped] })
    expect(yearsTax(h, 2026)?.employment).toBe($(72_000))
    expect(yearsTax(without, 2026)?.employment).toBe($(69_000))
    expect(days(h).filter((day) => !days(without).includes(day))).toEqual(["2026-11-13"])
    expect(comingPays(without, job, d("2026-11-01"))[0]?.payday).toBe(d("2026-11-30"))
    expect(payStory(without, job, skipped)).toBeUndefined()
  })
  it("still says what it would have been, so it can be put back", () => {
    const of = (it: Household) => sizeOfPay(it, d("2026-12-31"))(item, { nominal: skipped, turn: 1 })
    expect(of(given({ skipped: [skipped] }))).toEqual(of(h))
  })
  it("counts when its deposit is recorded after all, or its statement is there", () => {
    const without = given({ skipped: [skipped] }), paid = statement("2026-11-13", ["Regular", "earning", 3000])
    expect(yearsTax({ ...without, payroll: { main: filed(job, paid) } }, 2026)?.employment).toBe($(72_000))
    const settled = ledger([chequing], [row(chequing, 2400, "2026-11-13", settling(item, "2026-11-15"))])
    expect(yearsTax({ ...without, ledger: settled }, 2026)?.employment).toBe($(72_000))
  })
  it("is one of two on a day, when only one is skipped", () => {
    const nov30 = d("2026-11-30"), both = { schedule: { ...twiceMonthly(30, "last"), start: d("2026-01-01") } }, on = (of: Household) => paysThrough(of, mainOf(of), d("2026-12-31")).filter((p) => p.payday === nov30).map((p) => p.turn)
    const without = given({ ...both, skipped: [nov30] })
    expect([on(given(both)), on(without), on(given({ ...both, skipped: [nov30, nov30] }))]).toEqual([[1, 2], [2], []])
    const paid = ledger([chequing], [row(chequing, 2400, "2026-11-30", settling(item, "2026-11-30"))])
    expect([on({ ...without, ledger: paid }), on({ ...given({ ...both, skipped: [nov30, nov30] }), ledger: paid })]).toEqual([[1], [1]])
    expect(Money.subtract(yearsTax(given(both), 2026)!.employment, yearsTax(without, 2026)!.employment)).toBe($(3000))
  })
  it("is in the year it was moved to", () => {
    const moved = given({ moved: [{ from: d("2026-12-31"), to: d("2027-01-04") }] })
    expect([yearsTax(h, 2026)?.workedOut, yearsTax(moved, 2026)?.workedOut]).toEqual([24, 23])
    expect(days(moved)).toContain("2027-01-04")
  })
  it("is none after the last statement while the deposit is paused", () => {
    const paid = filed(job, statement("2026-10-30", ["Regular", "earning", 3000])), paused = given({ isActive: false })
    expect(yearsTax({ ...paused, payroll: { main: paid } }, 2026)).toMatchObject({ fromStatements: 1, workedOut: 19 })
    expect(comingPays({ ...paused, payroll: { main: paid } }, paid, today)).toEqual([])
    expect(yearsTax(paused, 2026)).toBeUndefined()
  })
})

describe("coming pays", () => {
  const coming = comingPays(theDemo, theJob, today)
  it("run on from today to the end of a year, each with what changes", () => {
    expect([coming[0], coming.at(-1)].map((p) => Days.toIso(p!.pay.payDate))).toEqual(["2026-12-15", "2028-12-29"])
    expect(coming.slice(0, 4).map((p) => p.note)).toEqual([undefined, undefined, "New year: CPP and EI start again", undefined])
    expect(coming.filter((p) => Days.civil(p.pay.payDate).year === 2027).map((p) => p.note).filter((n) => n !== undefined)).toEqual([
      "New year: CPP and EI start again", "EI maxed out", "CPP maxed out", "CPP2 maxed out"
    ])
  })
  it("show ten, then the rest of the tenth one's year", () => {
    const first = listedOf(coming, false), all = listedOf(coming, true)
    expect([first.shown.length, first.more, first.year]).toEqual([10, 16, 2027])
    expect([all.shown.length, Days.toIso(all.shown.at(-1)!.pay.payDate)]).toEqual([26, "2027-12-31"])
    expect(listedOf([], false)).toEqual({ shown: [], more: 0, year: undefined })
  })
  it("on one day are each their own, when something stops between them", () => {
    const h = homeWith({ salary: [{ from: d("2026-01-01"), gross: $(3200) }] }), nov30 = d("2026-11-30"), same: Household = { ...h, scheduling: { items: h.scheduling.items.map((i) => ({ ...i, schedule: { ...twiceMonthly(30, "last"), shift: "keep", start: d("2026-01-01") } })) } }
    const two = paysThrough(same, mainOf(same), d("2026-12-31")).filter((p) => p.payday === nov30).map((p) => p.pay.net)
    expect(two).toHaveLength(2)
    const item = depositOf(same, mainOf(same))!, size = sizeOfPay(same, d("2026-12-31"))
    expect([1, 2].map((turn) => size(item, { nominal: nov30, turn })?.amount)).toEqual(two)
    expect([1, 2].map((turn) => payStory(same, mainOf(same), nov30, turn)?.it.pay.net)).toEqual(two)
    expect(comingPays(same, mainOf(same), nov30).slice(0, 2).map((p) => [p.payday, p.turn])).toEqual([[nov30, 1], [nov30, 2]])
    expect(two[0]).not.toBe(two[1])
  })
  it("say nothing's maxed out when it's only less pay", () => {
    const h = homeWith({ salary: [{ from: d("2026-01-01"), gross: $(4000) }, { from: d("2027-03-01"), gross: $(100) }, { from: d("2027-04-01"), gross: $(4000) }] })
    const notes = comingPays(h, mainOf(h), today).filter(({ payday }) => payday >= d("2027-03-01") && payday <= d("2027-04-15")).map((p) => p.note)
    expect(notes).toEqual(["Pay changes", undefined, "Pay changes"])
  })
  it("that leave nothing to deposit still go into the RRSP", () => {
    const rrsp = account("Group RRSP", 0, "2026-10-01"), none = statement("2026-12-15", ["Regular", "earning", 3000], ["RRSP", "rrsp", 3000])
    const h = homeWith({ rrspAccountID: rrsp.id }), both: Household = { ...h, ledger: ledger([chequing, rrsp]), payroll: { main: filed(mainOf(h), none) } }
    expect(householdForecast(both, today).items.filter((i) => i.nominal === d("2026-12-15")).map((i) => [i.name, i.amount])).toEqual([["Payroll RRSP contribution", $(3000)]])
  })
  it("have columns that come to the net", () => {
    for (const { pay } of coming) {
      const c = columnsOf(pay)
      expect(c.gross - c.incomeTax - c.pension - c.insurance - c.other).toBe(c.net)
    }
  })
  it("there are none for a job that's deposited by nothing", () => {
    const { ruleID: _, ...job } = theJob
    expect(comingPays(theDemo, job, today)).toEqual([])
    expect(jobWords(theDemo, job)).toMatch(/^Deposited by no scheduled item · 24 pays a year/)
  })
  it("are summed up at the top", () => {
    expect(jobFigures(theDemo, theJob, coming, today).map((f) => [f.label, f.value, f.note])).toEqual([
      ["Next pay", "$3,023.39", "Dec 15, 2026"], ["Gross a pay", "$3,958.33", "$95,000 a year"], ["Deposited in 2026", "$60,422", "22 statements"], ["2026 owing, estimated", "$22", "See the estimate below"]
    ])
  })
  it("of a job that hasn't begun say when it does, and nothing of this year's tax", () => {
    const h = homeWith({}, { start: "2027-04-01" }), job = mainOf(h), pays = comingPays(h, job, today)
    expect(startOf(h, job, today)).toBe(d("2027-04-01"))
    expect(Days.toIso(pays.at(-1)!.pay.payDate)).toBe("2028-12-29")
    expect(jobFigures(h, job, pays, today).map((f) => f.label)).toEqual(["First pay", "Gross a pay", "Starts"])
    expect([taxYears(h, job, today), taxSubtitle(h, job, today)]).toEqual([[2027, 2028], expect.stringMatching(/^From 2027, when this job starts\. What you'll owe/)])
    expect(grossHint(h, job, today)).toBe("Before tax, when it starts on Apr 1, 2027. Raises come after that.")
  })
})

describe("a job, changed by hand", () => {
  it("says what each change does", () => {
    const h = homeWith()
    expect(does(h, editJob(h, 0, { employer: " Prairie Tool Works " })).says).toBe("Renamed “Prairie Tools” to “Prairie Tool Works”.")
    expect(does(h, editJob(h, 0, { yearlyRaise: 0.021 })).says).toBe("Prairie Tools's pay goes up 2.1% each year in the forecast.")
    expect(does(h, editJob(h, 0, { raiseMonth: undefined })).says).toBe("Raises from Prairie Tools come each January.")
    expect(does(h, editJob(h, 0, { rrspRate: 0.05 })).h.payroll.main!.rrspRate).toBe(0.05)
    expect(does(h, setGross(h, 0, $(3500), today))).toMatchObject({ says: "Pays are worked out from $3,500.00 before anything is taken off." })
    expect(whyNot(editJob(h, 0, { employer: " " }))).toBe("Say who pays you.")
    expect(whyNot(editJob(h, 0, { rrspRate: 1.5 }))).toBe("An RRSP contribution is between 0% and 100% of the pay.")
    expect(whyNot(editJob(h, 0, { yearlyRaise: -0.05 }))).toBe("A raise each year is zero or more. Record a pay cut with its day instead.")
    expect(whyNot(editJob(h, 3, { employer: "X" }))).toBe("That job isn't there any more.")
  })
  it("ends on the last day its deposits do", () => {
    const h = homeWith(), at = usualLastDay(h, mainOf(h), 0, today), { h: ends, says } = does(h, setLastDay(h, 0, d("2027-06-30"), today))
    expect(at).toBe(d("2036-12-09"))
    expect(says).not.toBe("")
    expect([lastDayOf(ends, mainOf(ends)), depositOf(ends, mainOf(ends))!.schedule.end]).toEqual([d("2027-06-30"), { kind: "on", day: d("2027-06-30") }])
    expect(Days.toIso(comingPays(ends, mainOf(ends), today).at(-1)!.pay.payDate)).toBe("2027-06-30")
    expect(lastDayOf(does(ends, setLastDay(ends, 0, undefined, today)).h, mainOf(ends))).toBeUndefined()
    expect(whyNot(setLastDay(h, 0, d("2025-06-30"), today))).toBe("The job starts on Jan 1, 2026. Pick a later day.")
    const { ruleID: _, ...job } = mainOf(h)
    expect(whyNot(setLastDay({ ...h, payroll: { main: job } }, 0, d("2027-06-30"), today))).toBe("Choose what this pay is deposited by first.")
  })
  it("starts its end the day before retiring, for the main job of someone with a plan", () => {
    const at = usualLastDay(theDemo, theJob, 0, today), { birth, retireAge } = theDemo.retirement!
    expect(Days.addDays(at, 1)).toBe(Days.addMonths(birth, retireAge * 12))
    expect(usualLastDay(theDemo, theJob, 1, today)).toBe(d("2036-12-09"))
    const { h } = does(theDemo, setLastDay(theDemo, 0, at, today))
    expect(lastDayHint(h, mainOf(h), today)).toBe(`Pay stops after this day, at ${retireAge - 1}. Other income follows its own dates.`)
  })
  it("has hints that go by what's known of it", () => {
    const h = homeWith(), job = mainOf(h)
    expect(periodsHint(h, job)).toBe("Tax is worked out per pay from this.")
    expect(periodsHint(h, { ...job, periodsPerYear: 26 })).toMatch(/^Its deposit item is .*, 24 a year\.$/)
    expect(raiseHint(h, job, today)).toMatch(/^None: forecast pays stay at today's amount\. Inflation in your plan is \d/)
    expect(raiseHint(h, { ...job, yearlyRaise: 0.02, raiseMonth: 4 }, today)).toBe("From April each year, from today's gross.")
    expect(raiseHint(theDemo, theJob, today)).toBe("From January each year, on the pay after your last statement. A new statement resets it.")
    expect(rrspHint(job)).toBe("Nothing comes off this pay into an RRSP.")
    expect(rrspHint({ ...job, rrspRate: 0.05 })).toBe("Not counted: the forecast leaves out what comes off your pay into a group RRSP.")
  })
  it("goes with its statements, and leaves its item", () => {
    const h = homeWith(), withTwo: Household = { ...h, payroll: { ...h.payroll, others: [jobOf({ employer: "Evening shifts" })] } }
    expect(canRemove(mainOf(h), 0)).toBe(true)
    expect(canRemove(theJob, 0)).toBe(false)
    expect(removalWords(h, mainOf(h))).toBe("Its deposit item, “Prairie Tools deposit”, stays and goes back to its own amount.")
    expect(removalWords(h, filed(mainOf(h), statement("2026-11-13", ["Regular", "earning", 3000])))).toContain(" Its 1 pay statement is removed.")
    const { h: now, says } = does(withTwo, removeJob(withTwo, 1))
    expect([jobsOf(now).length, now.scheduling.items.length, says]).toEqual([1, 1, "Removed Evening shifts. What it's deposited by is still scheduled."])
  })
})

describe("raises someone knows of", () => {
  it("start out on the first of next month, or after what's known", () => {
    const job = mainOf(homeWith())
    expect(newRaise(job, today)).toEqual({ from: d("2027-01-01"), gross: $(3000) })
    expect(newRaise(filed(job, statement("2027-01-15", ["Regular", "earning", 3000])), today).from).toBe(d("2027-01-16"))
  })
  it("are listed with how much more each is, and go again", () => {
    const h = homeWith(), { h: now, says } = does(h, recordRaise(h, 0, { from: d("2027-01-01"), gross: $(3090) }))
    expect(says).toBe("Prairie Tools pays $3,090.00 before anything is taken off from Jan 1, 2027.")
    expect(raiseRows(mainOf(now))).toEqual([{ from: d("2027-01-01"), gross: $(3090), more: "+3%" }])
    expect(grossOf(comingPays(now, mainOf(now), today)[2]!.pay)).toBe($(3090))
    expect(raiseRows(mainOf(does(now, removeRaise(now, 0, d("2027-01-01"))).h))).toEqual([])
    expect(whyNot(recordRaise(h, 0, { from: d("2027-01-01"), gross: $(10_000_001) }))).toBe("More than $10,000,000 a pay isn't forecast.")
  })
  it("that a later statement took over are said to be, until forgotten (UB-14)", () => {
    const h = homeWith(), raised = does(h, recordRaise(h, 0, { from: d("2027-01-01"), gross: $(3090) })).h
    const later: Household = { ...raised, payroll: { main: filed(mainOf(raised), statement("2027-01-15", ["Regular", "earning", 3000])) } }
    expect(grossOn(mainOf(later), d("2027-02-15"))).toBe($(3000))
    expect(replacedWords(mainOf(later))).toEqual({
      gross: $(3090), text: "Your Jan 15, 2027 statement shows $3,000.00 a pay, not the $3,090.00 raise you recorded from Jan 1, 2027. Coming pays follow the statement. If the raise is still coming, record it again."
    })
    expect(replacedWords(mainOf(does(later, forgetRaise(later, 0)).h))).toBeUndefined()
  })
})

describe("the year's tax", () => {
  it("is told line by line, and comes to the refund", () => {
    const e = yearsTax(theDemo, 2026)!, amount = (name: string) => taxRows(e).find((r) => r.name === name)!.amount
    expect(taxRows(e).map((r) => r.name)).toEqual([
      "Employment income", "Other income", "RRSP deduction", "Enhanced CPP and CPP2", "Taxable income", "Federal tax", "Alberta tax", "Tax for the year", "Taken off your pay"
    ])
    expect(taxRows(e)[0]!.note).toBe("Pay and taxable benefits: 22 statements, 2 pays forecast")
    expect(amount("Employment income") + amount("Other income") + amount("RRSP deduction") + amount("Enhanced CPP and CPP2")).toBe(amount("Taxable income"))
    expect(amount("Taken off your pay") + e.overpaid - amount("Tax for the year")).toBe(e.refund)
    expect(countedWords(e)).toContain("and Alberta's supplemental credit. Other credits")
    // What Wealthsimple says is a line of its own.
    const held = taxRows(e, heldFigures(theDemo, 2026)), of = (name: string) => held.find((r) => r.name === name)!
    expect(of("Wealthsimple income")).toEqual({ name: "Wealthsimple income", amount: $(73.73), note: "Interest $73.73 and dividends $0.00 outside registered accounts, so far" })
    expect(of("Wealthsimple income").amount + of("Other income").amount).toBe(amount("Other income"))
  })
  it("takes what's typed for it, and says what's left of the RRSP limit", () => {
    const { h } = does(theDemo, setYearEnd(theDemo, { extraRRSP: $(12_000) })), left = (x: Household) => roomLeftWords(x, yearsTax(x, 2026)!)
    expect(left(theDemo)).toEqual({ isOver: false, text: "RRSP room for 2026: $18,450 from your notice of assessment; $10,930 left after these contributions." })
    expect(left(h)?.isOver).toBe(true)
    expect(left(does(h, setYearEnd(h, { rrspRoom: undefined, rrspRoomYear: undefined })).h)).toBeUndefined()
    expect(yearsTax(h, 2026)!.refund).toBeGreaterThan(yearsTax(theDemo, 2026)!.refund)
  })
  it("in Quebec says whose rules it goes by (UB-12)", () => {
    expect([quebecNotice(homeWith()), quebecNotice(homeWith({}, { province: "QC" }))]).toEqual([undefined, expect.stringMatching(/^Income tax is worked out with Alberta's rules for now/)])
  })
})

describe("the math", () => {
  const stories = (h: Household) => paysThrough(h, mainOf(h), d("2027-12-31")).filter((p) => p.working).map((p) => payStory(h, mainOf(h), p.payday!)!)
  it("has every line that comes to the net, and a box for each contribution (UB-11)", () => {
    for (const s of stories(theDemo)) {
      const groups = mathGroups(s), of = (name: string) => Money.sum(groups.find((g) => g.name === name)!.lines.map((l) => l.amount))
      expect([of("Pay"), of("Taken off")]).toEqual([grossOf(s.it.pay), deductionsOf(s.it.pay)])
      for (const kind of ["cpp", "ei"] as const) expect(boxOf(s, kind)!.bar.reduce((a, b) => a + b, 0)).toBeLessThanOrEqual(1.0001)
      expect(boxOf(s, "rrsp")).toBeUndefined()
    }
  })
  it("goes through income tax step by step", () => {
    const [s] = stories(theDemo)
    expect(taxMath(s!)).toEqual({
      steps: [{ label: "Pay and taxable benefits", amount: "$4,123.51" }, { label: "− RRSP, yours and the match", amount: "$316.66" }],
      taxable: { aPay: "$3,806.85", times: "24 pays", aYear: "$91,364 a year" },
      taxes: [
        { label: "Federal: about $14,926 on the brackets, less credits", aYear: "$11,762.32", aPay: "$490.10" }, { label: "Alberta: about $7,912 on the brackets, less credits", aYear: "$5,719.51", aPay: "$238.31" }
      ],
      says: "The next dollar of taxable income is taxed at 30.5% (20.5% federal, 10% Alberta), credits and Alberta's own rules included; on average it's 19.13%. Credits: the basic personal amount, CPP, EI and the Canada employment amount, and Alberta's supplemental credit."
    })
    expect(mathNotes(theDemo, s!)[0]).toBe("With CPP done for the year, its enhanced part no longer comes off taxable income, so income tax goes up a little.")
  })
  it("says whose own rules come after the brackets", () => {
    const [s] = stories(homeWith({}, { province: "ON" }))
    expect(taxMath(s!).taxes[1]!.label).toMatch(/^Ontario: about \$[\d,]+ on the brackets, then credits and Ontario's own rules, below$/)
  })
})

describe("zooming into the tax steps", () => {
  it("stays inside them, at least $200 wide, and is no zoom when it's all of them", () => {
    expect(zoomedTo(20_000, 40_000, 100_000)).toEqual({ from: 20_000, to: 40_000 })
    expect(zoomedTo(50_000, 50_010, 100_000)).toEqual({ from: 49_905, to: 50_105 })
    expect(zoomedTo(99_990, 100_000, 100_000)).toEqual({ from: 99_800, to: 100_000 })
    expect([zoomedTo(-5, 100_001, 100_000), zoomedTo(0, 100, 150)]).toEqual([undefined, undefined])
  })
  it("by pinching keeps what's under the fingers where it is", () => {
    expect(pinched({ from: 0, to: 100_000 }, 0.25, 2, 100_000)).toEqual({ from: 12_500, to: 62_500 })
    expect(pinched({ from: 12_500, to: 62_500 }, 0.25, 0.1, 100_000)).toBeUndefined()
  })
  it("has round amounts under it", () => {
    expect(marksOf({ from: 0, to: 112_000 })).toEqual([0, 20_000, 40_000, 60_000, 80_000, 100_000])
    expect(marksOf({ from: 49_905, to: 50_105 })).toEqual([50_000, 50_100])
  })
})
