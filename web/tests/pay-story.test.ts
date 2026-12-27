import { describe, expect, it } from "vitest"
import { changesFrom, noteBeside } from "../src/application/pay/changes.ts"
import { contributionBox } from "../src/application/pay/contribution-words.ts"
import { depositOf, paysThrough } from "../src/application/pay/job-pays.ts"
import { payStory, type PayStory, shareKinds } from "../src/application/pay/story.ts"
import { againstBefore, datedWords, deductionsOf, howSure, keptWords, stepsWords, taxWords, yearsEvents, yearsWords } from "../src/application/pay/story-words.ts"
import { effectWords, roomWords, slidTo, stepsReadOut, stepWords } from "../src/application/pay/what-if-words.ts"
import { roomLeft, yearsTax } from "../src/application/pay/year-tax.ts"
import { type Household, jobsOf } from "../src/contexts/household/index.ts"
import {
  contribution, type ContributionKind, deductionsOf as takenOff, finishedBy, grossOf, inDollars, type Job, netOf, settledAt, steadyNet, type TaxStep, takes, toCents, totalOf, totalsOfYear, whatIf, whenDone
} from "../src/contexts/payroll/index.ts"
import { type Day, Days, Money } from "../src/shared-kernel/index.ts"
import { $, account, d, income, ledger, twiceMonthly } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"
import { filed, jobOf, type Said, statement } from "./support/pay.ts"

/* A coming pay told plainly, and worked out line by line. The sample household, and jobs made up here. */

const theDemo = demo(), theJob = jobsOf(theDemo)[0]!
const story = (h: Household, paid: string, job = jobsOf(h)[0]!): PayStory => {
  const p = paysThrough(h, job, Days.addDays(d(paid), 10)).find((x) => x.working && x.pay.payDate === d(paid))
  return payStory(h, job, p!.payday!)!
}
const ahead = (h: Household, job: Job, year: number): ReadonlyArray<PayStory> =>
  paysThrough(h, job, Days.day(year, 12, 31)).filter((p) => p.working && Days.civil(p.pay.payDate).year === year).map((p) => payStory(h, job, p.payday!)!)
const labels = (s: PayStory) => s.changes.map((c) => c.label)
const sum = (all: ReadonlyArray<number>): number => all.reduce((a, b) => a + b, 0)

const chequing = account("Chequing", 5000, "2026-10-01")
/** A job paid twice a month, and nothing else. */
const homeWith = (more: Partial<Job>, start = "2026-01-01", home: Household["daysOff"]["province"] = "AB"): Household => {
  const item = income("Prairie Tools", 2000, { ...twiceMonthly(15, "last"), shift: "before", start: d(start) }, chequing), { mortgage: _, retirement: __, ...h } = theDemo
  return { ...h, ledger: ledger([chequing]), scheduling: { items: [item] }, daysOff: { ...h.daysOff, province: home }, payroll: { main: jobOf({ employer: "Prairie Tools", ruleID: item.id, ...more }) } }
}
const from = (day: string, dollars: number) => ({ from: d(day), gross: $(dollars) })
const area = (steps: ReadonlyArray<TaxStep>, a: number, b: number): number => sum(steps.map((s) => s.rate * Math.max(0, Math.min(b, s.to) - Math.max(a, s.from))))

describe("what changed from the pay before", () => {
  it("adds up to the change to the cent, on every coming pay, as the dollars of $100 and the tax steps do (PT-41, UB-09)", () => {
    const all = [...ahead(theDemo, theJob, 2026), ...ahead(theDemo, theJob, 2027)]
    expect(all.length).toBeGreaterThan(20)
    for (const s of all) {
      const { pay, payDate, w } = { pay: s.it.pay, payDate: Days.toIso(s.it.pay.payDate), w: s.it.working.withholding }, tax = w.federal + w.provincial
      expect(sum(s.changes.map((c) => c.amount)), payDate).toBe(pay.net - s.before!.pay.net)
      expect(s.changes.every((c) => c.amount !== 0), payDate).toBe(true)
      expect(sum(shareKinds.map((k) => s.shares[k])), payDate).toBe(10_000)
      expect(Math.abs(sum(s.steps.map((x) => x.tax)) - tax), payDate).toBeLessThan(0.02)
      expect(Math.abs(area(s.steps, 0, w.taxable) - tax), payDate).toBeLessThan(0.02)
      expect(s.steps[0]!.from, payDate).toBe(0)
      expect(s.steps.at(-1)!.to, payDate).toBe(w.taxable)
      s.steps.slice(1).forEach((x, i) => expect([x.from, x.rate === s.steps[i]!.rate], payDate).toEqual([s.steps[i]!.to, false]))
    }
  })
  it("has the same top step on a pay of millions, which is looked at in larger pieces", () => {
    const { it: { working }, steps } = story(homeWith({ salary: [from("2026-01-01", 9_000_000)] }), "2027-01-15"), { federal, provincial, taxable } = working.withholding
    expect([steps[0]!.from, steps.at(-1)!.to, steps.at(-1)!.rate]).toEqual([0, taxable, expect.closeTo(0.48, 4)])
    expect(Math.abs(sum(steps.map((x) => x.tax)) - federal - provincial)).toBeLessThan(1)
  })
  it("on the first pay of a year is CPP and EI starting again, and the raise (PT-42, UB-10)", () => {
    const s = story(theDemo, "2027-01-15")
    expect([s.before!.pay.payDate, s.before!.working !== undefined, s.basedOn]).toEqual([d("2026-12-31"), true, d("2026-11-30")])
    expect(labels(s)).toEqual(["CPP and EI start again each January", "Your 2.5% raise", "Income tax and RRSP"])
    expect([s.steps[0]!.rate, Math.round(s.steps[0]!.to), s.steps.at(-1)!.rate]).toEqual([0, expect.closeTo(23_057, -1), expect.closeTo(0.305, 3)])
    expect([s.rrspSaves, s.hundredMoreCosts]).toEqual([expect.closeTo(4950, -1), expect.closeTo(6950, -1)])
    expect(shareKinds.map((k) => s.shares[k])).toEqual([6920, 400, 1810, 750, 120])
    const { next, year } = s, paid = (kind: "cpp2") => year.filter((p) => takes(p, kind))
    expect([finishedBy(year, "ei"), finishedBy(year, "cpp")].map((p) => p?.pay.payDate)).toEqual([d("2027-09-15"), d("2027-09-29")])
    expect(paid("cpp2").map((p) => p.pay.payDate)).toEqual([d("2027-10-15"), d("2027-10-29"), d("2027-11-15")])
    expect(sum(paid("cpp2").map((p) => totalOf(p.pay, "cpp2")))).toBe(42_800)
    expect([whenDone(year)[0]?.pay.payDate, steadyNet(year), next && Days.civil(next.pay.payDate).year]).toEqual([d("2027-11-30"), 309_874, 2028])
  })
  it("says what finishes, and nothing of two pays alike", () => {
    const on = (day: string) => labels(story(theDemo, day))
    expect(on("2027-09-15")).toContain("EI finishes this pay")
    expect(on("2027-09-29")).toEqual(expect.arrayContaining(["EI done for the year", "CPP finishes this pay"]))
    expect(on("2027-10-15")).toContain("CPP done; a second, smaller CPP amount starts")
    expect(on("2027-11-30")).toContain("The second CPP amount is done")
    expect(on("2027-12-15")).toEqual([])
  })
  it("names the raise only when it's all of the difference (PT-43)", () => {
    const usual = (day: string, extra: ReadonlyArray<Said> = []) => statement(day, ["Regular", "earning", 3000], ...extra, ["Income tax", "incomeTax", 600])
    for (const bonus of [0, 100]) {
      const h = homeWith({ yearlyRaise: 0.1, raiseMonth: 12 }), job = filed(jobsOf(h)[0]!, usual("2026-11-13"), usual("2026-11-30", bonus > 0 ? [["Bonus", "earning", bonus]] : []))
      const s = story({ ...h, payroll: { main: job } }, "2026-12-15")
      expect(s.changes.find((c) => c.amount === grossOf(s.it.pay) - grossOf(s.before!.pay))?.label, String(bonus)).toBe(bonus === 0 ? "Your 10% raise" : "More pay")
    }
  })
  it("names a raise that was recorded, or a cut, on the pay it starts with", () => {
    const h = homeWith({ salary: [from("2026-01-01", 3000), from("2027-03-01", 3200), from("2027-05-01", 3100)] })
    expect(labels(story(h, "2027-03-15"))).toContain("The raise you recorded from Mar 1, 2027")
    expect(labels(story(h, "2027-05-14"))).toContain("The pay change you recorded from May 1, 2027")
    expect(labels(story(h, "2027-04-15"))).toEqual([])
  })
  it("doesn't say they start again in a January when neither had stopped", () => {
    const said = labels(story(homeWith({ salary: [from("2026-01-01", 2000)], yearlyRaise: 0.05 }), "2027-01-15"))
    expect(said).toEqual(expect.arrayContaining(["Your 5% raise", "CPP", "EI"]))
    expect(said.join()).not.toContain("again")
  })
  it("takes a few pays without CPP for a pause, not the end of it (PT-44)", () => {
    const h = homeWith({ salary: [from("2027-01-01", 4000), from("2027-03-01", 100), from("2027-05-01", 4000)] }, "2027-01-01")
    expect(labels(story(h, "2027-02-26")).join()).not.toContain("finishes")
    const during = story(h, "2027-03-15")
    expect(totalOf(during.it.pay, "cpp")).toBe(0)
    expect(labels(during)).toContain("CPP")
    expect(labels(during).join()).not.toContain("done")
  })
  it("counts a job's raises from when it starts", () => {
    expect(labels(story(homeWith({ salary: [from("2026-12-01", 4000)], yearlyRaise: 0.03 }, "2027-03-01"), "2028-01-14"))).toContain("Your 3% raise")
  })
  it("says the second CPP amount goes on when it started with the pay that finished the first", () => {
    const seen = Array.from({ length: 8 }, (_, i) => homeWith({ salary: [from("2027-01-01", 3800 + i * 50)] }, "2027-01-01")).flatMap((h) => ahead(h, jobsOf(h)[0]!, 2027))
      .filter(({ before, it }) => before && takes(before, "cpp") && takes(before, "cpp2") && !takes(it, "cpp"))
    expect(seen.length).toBeGreaterThan(0)
    for (const s of seen) expect(labels(s).join()).not.toContain("starts")
  })
  it("tells a line that comes or goes by its name", () => {
    const usual: ReadonlyArray<Said> = [["Regular", "earning", 3000], ["Income tax", "incomeTax", 600]]
    const h = homeWith({}), job = filed(jobsOf(h)[0]!, statement("2026-11-13", ...usual), statement("2026-11-30", ...usual, ["Parking", "deduction", 40])), now = { ...h, payroll: { main: job } }
    expect(labels(story(now, "2026-12-15"))).toContain("No Parking this pay")
    expect(labels(story(now, "2026-12-31"))).toContain("Parking starts")
  })
  it("in Quebec speaks of QPP, and has no tax steps (PT-48)", () => {
    const paid = statement("2026-11-30", ["Salaire régulier", "earning", 4000], ["Impôt fédéral", "incomeTax", 310], ["RRQ", "cpp", 180], ["AE", "ei", 39.3], ["RQAP", "qpip", 12.9])
    const h = homeWith({}, "2026-01-01", "ON"), job = filed(jobsOf(h)[0]!, paid), all = ahead({ ...h, payroll: { main: job } }, job, 2027)
    const said = all.flatMap(labels).join()
    expect([all.every((s) => s.steps.length === 0 && s.above.length === 0), said.includes("QPP"), said.includes("CPP")]).toEqual([true, true, false])
    const [first] = all
    expect(first!.lines.find((l) => l.kind === "incomeTax")!.note).toBe("federal and Alberta's: Quebec's own aren't built yet")
    expect(first!.lines.find((l) => l.kind === "qpip")).toMatchObject({ amount: $(12.9), note: "carried from your statements, not worked out" })
    expect(deductionsOf(first!).map((x) => x.name)).toEqual(["Income tax", "QPP", "EI", "QPIP"])
  })
})

describe("the year around a pay", () => {
  it("has a bonus paid on a day of its own, which a pay isn't told against", () => {
    const usual = (day: string) => statement(day, ["Regular", "earning", 3000], ["Income tax", "incomeTax", 600]), h = homeWith({})
    const job = filed(jobsOf(h)[0]!, usual("2026-11-13"), usual("2026-11-30"), statement("2026-12-11", ["Bonus", "earning", 10_000], ["Income tax", "incomeTax", 4000]))
    const s = story({ ...h, payroll: { main: job } }, "2026-12-15")
    expect(s.before!.pay.payDate).toBe(d("2026-11-30"))
    expect(s.year.some((p) => p.pay.payDate === d("2026-12-11"))).toBe(true)
    expect(totalsOfYear(s.year).gross).toBe(sum(paysThrough(h, job, d("2026-12-31")).filter((p) => Days.civil(p.pay.payDate).year === 2026).map((p) => grossOf(p.pay))))
  })
  it("has no story for a day without a pay, or for a pay with its statement", () => {
    const newest = theJob.statements.toSorted((a, b) => b.payDate - a.payDate)[0]!
    expect([payStory(theDemo, theJob, d("2027-01-03")), payStory(theDemo, theJob, newest.payDate)]).toEqual([undefined, undefined])
  })
})

describe("what if", () => {
  const s = story(theDemo, "2027-01-15"), { taxable } = s.it.working.withholding
  it("more RRSP saves the tax that the steps shade, and a raise takes it", () => {
    expect([s.reach, s.above[0]!.from, s.above.at(-1)!.to]).toEqual([{ raise: 20_000, rrsp: 20_000 }, taxable, taxable + 20_000])
    expect(whatIf(s.it, 0)).toMatchObject({ change: 0, tax: 0, net: 0 })
    expect(Math.abs(whatIf(s.it, -2400).net / 24 - s.hundredMoreCosts / 100)).toBeLessThan(0.05)
    const rrsp = whatIf(s.it, -5000), raise = whatIf(s.it, 5000)
    expect(Math.abs(-rrsp.tax - area(s.steps, taxable - 5000, taxable))).toBeLessThan(0.5)
    expect(rrsp.net).toBeCloseTo(5000 + rrsp.tax, 9)
    expect([raise.contributions, raise.rrsp, raise.matched]).toEqual([0, expect.closeTo(200, 2), expect.closeTo(200, 2)])
    expect(Math.abs(raise.tax - area(s.above, taxable, taxable + 5000))).toBeLessThan(0.5)
    expect(whatIf(s.it, -1e9).change).toBe(-taxable)
  })
  it("a raise below the year's most brings CPP and EI", () => {
    const small = story(homeWith({ salary: [from("2026-01-01", 2000)] }), "2027-01-15"), raise = whatIf(small.it, 1000), at = small.it.working.withholding.taxable
    expect(raise.contributions).toBeCloseTo(73.9, 2)
    expect(raise.net).toBeCloseTo(1000 - raise.tax - raise.contributions, 9)
    expect(Math.abs(raise.tax - area(small.above, at, at + 1000))).toBeLessThan(0.5)
  })
  it("goes as far as there's RRSP room, and still to a raise when there's none (PT-45)", () => {
    const used = yearsTax(theDemo, 2027)!.rrsp, withRoom = (room: number, year = 2027) => {
      const job = { ...theJob, rrspRoom: Money.cents(room), rrspRoomYear: year }
      return story({ ...theDemo, payroll: { ...theDemo.payroll, main: job } }, "2027-01-15")
    }
    expect([roomLeft(theDemo, 2027), used > 0]).toEqual([undefined, true])
    const roomy = withRoom(used + 3_000_037)
    expect([roomy.reach.rrsp, settledAt(roomy.reach, -1e9), settledAt(roomy.reach, -29_800), settledAt(roomy.reach, -1234), settledAt(roomy.reach, 1e9)]).toEqual([30_000, -30_000, -30_000, -1000, 20_000])
    for (const [room, end, inside] of [[2500, -25, 0], [12_300, -123, -100], [987_654, -9876, -8900]] as const) {
      const { reach } = withRoom(used + room)
      expect([reach.rrsp, settledAt(reach, end), settledAt(reach, end - 1), settledAt(reach, end * 0.9)]).toEqual([-end, end, end, inside])
    }
    const over = withRoom(used - 50_000)
    expect([over.room, over.reach.rrsp, settledAt(over.reach, -2000), settledAt(over.reach, 2000)]).toEqual([-50_000, 0, 0, 2000])
    expect(roomWords(over, 2027)).toBe("You've put $500 more into your RRSP for 2027 than your room allows.")
    expect(effectWords(withRoom(used), whatIf(s.it, 0))).toBe("You've used your RRSP room for 2027. Slide to see what a raise would do.")
    expect(withRoom(1_000_000_000).reach.rrsp).toBe(Math.floor(taxable))
    expect(withRoom(used, 2026).room).toBeUndefined()
  })
  it("is said in a sentence", () => {
    expect(effectWords(s, whatIf(s.it, -5000))).toBe("Put $5,000 more a year into your RRSP and you'd pay $1,525 less income tax, so your deposits go down by only $3,475 (about $145 a pay).")
    expect(effectWords(s, whatIf(s.it, 5000))).toMatch(/^With a \$5,000 raise your deposits go up by \$3,\d{3} a year \(about \$1\d\d a pay\), and \$200 more goes into your RRSP, with \$200 more from your employer\. \$1,\d{3} goes to income tax\.$/)
    expect([slidTo(0), slidTo(-2000), slidTo(2000)]).toEqual(["No change", "$2,000 more RRSP a year", "A $2,000 raise a year"])
    expect(stepWords(s.steps[0]!, taxable)).toMatch(/^Your first \$23,0\d\d: no income tax$/)
    expect(stepWords(s.steps.at(-1)!, taxable)).toMatch(/^\$[\d,]+ to \$[\d,]+: 30\.5¢ on each dollar, \$[\d,]+ tax$/)
    expect(stepsReadOut(s, whatIf(s.it, 0))).toMatch(/^Your \$[\d,]+ taxed: \$[\d,]+ income tax for the year$/)
  })
})

describe("the worksheet", () => {
  const all = [...ahead(theDemo, theJob, 2026), ...ahead(theDemo, theJob, 2027)]
  it("has the pay's own lines, each explained, with a sum only where it's true as shown (PT-46, UB-11)", () => {
    for (const { it: { pay }, lines } of all) {
      const shown = lines.filter((l) => l.amount !== 0).map((l) => [l.name, l.kind, l.amount]), day = Days.toIso(pay.payDate)
      expect(shown, day).toEqual(pay.items.filter((i) => i.amount !== 0).map((i) => [i.name, i.kind, i.amount]))
      expect(pay.net, day).toBe(grossOf(pay) - takenOff(pay))
      expect(lines.filter((l) => l.note === ""), day).toEqual([])
      for (const kind of ["incomeTax", "cpp", "ei"]) expect(lines.some((l) => l.kind === kind), day).toBe(true)
      for (const { amount, name, sum: it } of lines) if (it?.rate.endsWith("%")) expect(toCents((it.of - (it.less ?? 0)) / 100 * Number(it.rate.slice(0, -1)) / 100), `${day} ${name}`).toBe(amount)
    }
    expect(all.filter((s) => s.lines.some((l) => l.kind === "ei" && l.sum)).length).toBeGreaterThan(10)
  })
  it("says the pay that reaches a maximum takes the rest of it, and the next that it's paid (PT-47)", () => {
    const year = ahead(theDemo, theJob, 2027), line = (s: PayStory, kind: ContributionKind) => s.lines.find((l) => l.kind === kind)!
    for (const [kind, most] of [["ei", /\$1,\d{3}/], ["cpp", /\$4,\d{3}/]] as const) {
      const i = year.findIndex((s) => line(s, kind).amount === 0)
      expect(line(year[i]!, kind).note).toMatch(new RegExp(`^this year's ${most.source} maximum is paid$`))
      expect(line(year[i - 1]!, kind)).toMatchObject({ note: expect.stringMatching(new RegExp(`^the rest of this year's ${most.source} maximum$`)), sum: undefined })
    }
  })
  it("says the pay is from the gross that was set, with the raise as its factor", () => {
    const h = homeWith({ salary: [from("2026-12-05", 4000)], yearlyRaise: 0.03 }, "2027-03-01"), pay = (day: string) => story(h, day).lines[0]
    expect(pay("2028-02-15")).toMatchObject({ amount: $(4120), note: "the gross set for this job, raised in January", sum: { of: $(4000), rate: "1.03" } })
    expect(pay("2029-02-15")).toMatchObject({ note: "the gross set for this job, raised each January", sum: { rate: "1.03²" } })
    expect(pay("2027-03-15")).toMatchObject({ amount: $(4000), note: "the gross set for this job", sum: undefined })
  })
  it("gives a rate the places it needs", () => {
    const h = homeWith({ yearlyRaise: 0.02504 }), job = filed(jobsOf(h)[0]!, statement("2026-11-30", ["Regular", "earning", 4000], ["Income tax", "incomeTax", 600], ["Group RRSP", "rrsp", 100.19]))
    const { lines } = story({ ...h, payroll: { main: job } }, "2027-01-15")
    expect(lines.find((l) => l.kind === "earning")).toMatchObject({ amount: $(4100.16), sum: { rate: "1.02504" }, note: "salary on your Nov 30, 2026 statement, raised in January" })
    expect(lines.find((l) => l.kind === "rrsp")!.sum!.rate).toBe("2.5048%")
  })
  it("shows no sum for a pay too small for one", () => {
    const { lines } = story(homeWith({ salary: [from("2026-01-01", 0.25)] }), "2027-01-15"), of = (kind: ContributionKind) => lines.find((l) => l.kind === kind)!
    expect(of("cpp")).toMatchObject({ amount: 0, note: "under the $145.83 exemption a pay, so none", sum: undefined })
    expect(of("ei")).toMatchObject({ amount: 0, note: "pay" })
  })
})

describe("CPP, CPP2 and EI as maths", () => {
  const first = story(theDemo, "2027-01-15"), on = (day: Day | undefined) => story(theDemo, Days.toIso(day!))
  it("the first pay of a year has whole sums, and says when each most is reached", () => {
    const cpp = contribution(first, "cpp"), ei = contribution(first, "ei"), second = contribution(first, "cpp2")
    expect([cpp.how, toCents((cpp.on - cpp.less) * cpp.rate), cpp.amount]).toEqual(["whole", cpp.amount, totalOf(first.it.pay, "cpp")])
    expect(cpp.parts!.base + cpp.parts!.enhanced).toBe(cpp.amount)
    expect([ei.how, toCents(ei.on * ei.rate), ei.parts]).toEqual(["whole", ei.amount, undefined])
    expect([cpp.before, ei.before]).toEqual([{ onStatements: 0, workedOut: 0 }, { onStatements: 0, workedOut: 0 }])
    expect([cpp.reached, ei.reached]).toEqual([d("2027-09-29"), d("2027-09-15")])
    expect(second).toMatchObject({ how: "nothing", amount: 0, startsOn: d("2027-10-15") })
    const kinds = first.lines.map((l) => l.kind)
    expect([kinds.indexOf("cpp2"), first.lines.find((l) => l.kind === "cpp2")!.note]).toEqual([kinds.indexOf("cpp") + 1, "not yet this year"])
    expect(contributionBox(second, false).instead).toMatch(/^CPP2 is on your year's pay between \$[\d,]+ and \$[\d,]+, and your pay this year hasn't passed \$[\d,]+ yet\. It starts with your Oct 15 pay\.$/)
  })
  it("the pay that reaches the most takes what's left, and the next takes none", () => {
    const at = on(contribution(first, "ei").reached), ei = contribution(at, "ei"), next = contribution(on(at.after[0]!.pay.payDate), "ei")
    expect([ei.how, ei.amount]).toEqual(["rest", toCents(ei.left)])
    expect(ei.before.workedOut + ei.left).toBeCloseTo(ei.most, 2)
    expect([next.how, next.amount, contributionBox(next, false).instead]).toEqual(["done", 0, expect.stringMatching(/maximum with your Sep 15 pay, so this pay takes none/)])
    const cpp = contribution(on(contribution(first, "cpp").reached), "cpp")
    expect([cpp.how, cpp.parts!.base + cpp.parts!.enhanced]).toEqual(["rest", cpp.amount])
    expect(contributionBox(cpp, false).rows.map((r) => r.label).join("\n")).toContain("But only")
  })
  it("the year before it is on statements or worked out, by a statement's own figures where it has them", () => {
    const s = story(theDemo, "2026-12-31"), ei = contribution(s, "ei")
    expect(ei.before.onStatements).toBeGreaterThan(0)
    expect(ei.before.onStatements + ei.before.workedOut).toBeCloseTo(inDollars(s.it.working.soFar.ei), 2)
    const h = homeWith({}), after = (...lines: ReadonlyArray<Said>) => {
      const job = filed(jobsOf(h)[0]!, statement("2026-11-13", ["Regular", "earning", 3000], ["Income tax", "incomeTax", 600], ...lines))
      return contribution(story({ ...h, payroll: { main: job } }, "2026-11-30"), "cpp")
    }
    expect(after(["CPP", "cpp", 150, 2000]).before).toEqual({ onStatements: 2000, workedOut: 0 })
    expect(after(["CPP", "cpp", 150]).before.onStatements).toBe(150)
  })
  it("pay under the exemption takes none, and says why", () => {
    const cpp = contribution(story(homeWith({ salary: [from("2026-01-01", 120)] }), "2027-01-15"), "cpp")
    expect([cpp.how, cpp.amount, cpp.on < cpp.less]).toEqual(["nothing", 0, true])
    expect(contributionBox(cpp, false).instead).toBe("Your pay and taxable benefits, $120.00, are under the $145.83 of each pay CPP skips (the first $3,500 a year), so this pay takes none.")
  })
})

describe("its words", () => {
  it("tell the first pay of 2027", () => {
    const s = story(theDemo, "2027-01-15")
    expect({
      dated: datedWords(s), against: againstBefore(s), kept: keptWords(s), tax: taxWords(s), steps: stepsWords(s), deductions: deductionsOf(s).map((x) => [x.name, x.amount / 100, ...x.says]),
      events: yearsEvents(s), year: yearsWords(s), sure: howSure(s)
    }).toMatchInlineSnapshot(`
      {
        "against": "$216.04 less than the pay before it, Dec 31, 2026 (also an estimate):",
        "dated": "Jan 15, 2027 · an estimate, from your latest pay statement (Nov 30, 2026)",
        "deductions": [
          [
            "Income tax",
            735.62,
          ],
          [
            "CPP",
            234.63,
            "Counting this pay, you've paid $234.63 of this year's $4,209. Your Sep 29 pay finishes it.",
            "Because you earn more than $76,700 a year, a second, smaller CPP amount follows: $428 in all, on your Oct 15, Oct 29 and Nov 15 pays. Then CPP stops until January.",
          ],
          [
            "EI",
            69.2,
            "Counting this pay, you've paid $69.20 of this year's $1,161. Your Sep 15 pay finishes it.",
          ],
          [
            "Group RRSP",
            162.29,
            "No tax comes off it now; you pay tax when you take it out. That lowers this pay's tax by about $49.50.",
            "Your employer adds $162.29 on top, which doesn't come out of your pay.",
          ],
          [
            "Health & dental",
            48.2,
            "The same amount as on your Nov 13, 2026 statement.",
          ],
        ],
        "events": "EI done Sep 15 · CPP done Sep 29 · second CPP amount Oct 15 to Nov 15 · from Nov 30: $3,098.74 a pay · all of it starts again in January",
        "kept": "You keep $2,969.64 of your $4,057.29 pay: $2,807.35 deposited and $162.29 in your RRSP",
        "steps": [
          "The more you earn in a year, the more tax each extra dollar pays. Your first $23,057 pays none: most of that is an amount nearly everyone gets, and the CPP and EI you pay add the rest. Your last $30,242 pays 30.5¢ a dollar.",
          "On average, $18.10 of every $100 you earn goes to income tax. But your last dollars pay 30.5¢ each, so putting $100 more into your RRSP lowers this pay by only $69.50.",
        ],
        "sure": "How sure is this? Income tax, CPP and EI are worked out from 2027's government rates; your salary, RRSP and Health & dental come from your pay statements; the 2.5% raise each January is what you set. Your real pay can differ by a few dollars.",
        "tax": "Your pay comes to about $97,400 a year. About $4,700 of it doesn't count for income tax, mostly your RRSP. Tax on the rest, $92,665, comes to $17,655 a year at this rate. Each of your 24 pays takes an equal share: $735.62.",
        "year": "In 2027 this job pays you $97,375 and you keep $72,820: $68,925 deposited and $3,895 in your RRSP.",
      }
    `)
  })
  it("tell a pay with nothing to go by but its gross", () => {
    const s = story(homeWith({ salary: [from("2026-01-01", 2000)] }), "2026-12-15"), first = story(homeWith({ salary: [from("2027-01-01", 2000)] }, "2027-01-01"), "2027-01-15")
    expect([datedWords(s), againstBefore(s), keptWords(s)]).toEqual([
      "Dec 15, 2026 · an estimate, from the gross you set for this job", "The same as the pay before it, Nov 30, 2026 (also an estimate).", `Of your $2,000.00 pay, ${Money.formatMoney(s.it.pay.net)} is deposited`
    ])
    expect(againstBefore(first)).toBe("Add a pay statement from this job to include its benefits and other deductions.")
    expect(netOf(first.it.pay)).toBe(first.it.pay.net)
  })
  it("point out what changes in the list of pays", () => {
    const pays = paysThrough(theDemo, theJob, d("2027-12-31")).filter((p) => Days.civil(p.pay.payDate).year === 2027 || p.pay.payDate === d("2026-12-31"))
    const notes = pays.slice(1).flatMap((p, i) => { const note = noteBeside(pays[i]!.pay, p); return note === undefined ? [] : [[Days.toIso(p.pay.payDate), note]] })
    expect(notes).toMatchInlineSnapshot(`
      [
        [
          "2027-01-15",
          "New year: CPP and EI start again",
        ],
        [
          "2027-09-29",
          "EI maxed out",
        ],
        [
          "2027-10-15",
          "CPP maxed out",
        ],
        [
          "2027-11-30",
          "CPP2 maxed out",
        ],
      ]
    `)
  })
  it("come from the job's own schedule", () => {
    const s = story(theDemo, "2027-01-15")
    expect(changesFrom(s.before!, s, theJob, depositOf(theDemo, theJob)!.schedule.start)).toEqual(s.changes)
  })
})

it("speaks of the second CPP amount as over once its pays are", () => {
  expect(deductionsOf(story(theDemo, "2027-12-15")).flatMap((x) => x.says).join(" "))
    .toContain("a second, smaller CPP amount followed: $428 in all, on your Oct 15, Oct 29 and Nov 15 pays. Then CPP stopped until January.")
})
