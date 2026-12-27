import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { callTool } from "../src/application/assistant/calling.ts"
import { paysThrough } from "../src/application/pay/job-pays.ts"
import type { ToolName } from "../src/contexts/assistance/index.ts"
import type { Province } from "../src/contexts/calendar/index.ts"
import { change, type Household, jobsOf, newHousehold } from "../src/contexts/household/index.ts"
import { register, unsound } from "../src/contexts/ledger/index.ts"
import { grossOf, grossOn, totalOf } from "../src/contexts/payroll/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { Money, type Moment } from "../src/shared-kernel/index.ts"
import { allowing, call } from "./support/assistant.ts"
import { $, account, d, income, ledger, row, settling, twiceMonthly } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* Pay statements an assistant read, and the year's tax beside them. Everything is made up. */

const today = "2026-12-07"
const does = (h: Household, tool: ToolName, sent: object, on = today) => {
  const done = call(h, tool, sent, on)
  expect(done.ok, done.text).toBe(true)
  expect(unsound(done.h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(done.h))).household).toEqual(done.h)
  return done
}
const refused = (h: Household, tool: ToolName, sent: object): string => {
  const { ok, text } = call(h, tool, sent, today)
  expect(ok, text).toBe(false)
  expect(text).toMatch(/Nothing was (added|changed)\.$/)
  return text
}
let ids = 0
const chequing = account("Chequing", 3000, "2026-10-01")
/** A pay that comes twice a month, in a province. */
const home = (province: Province, employer = "Harbour Design", ...entries: ReturnType<typeof row>[]): Household => {
  const h = newHousehold(province, () => `ABCDEFAB-0000-4000-B000-${String(++ids).padStart(12, "0")}`)
  return { ...h, ledger: { ...ledger([chequing], entries), categories: h.ledger.categories }, scheduling: { items: [paidBy(employer)] }, budget: { plans: [] } }
}
const paidBy = (name: string) => income(name, 2000, { ...twiceMonthly(15, "last"), start: d("2026-01-01") }, chequing)

type Line = readonly [name: string, kind: string, amount: number, yearToDate?: number]
const pay = (employer: string, net: number, items: ReadonlyArray<Line>, more: object = {}) =>
  ({ employer, payDate: "2026-11-30", net, items: items.map(([name, kind, amount, yearToDate]) => ({ name, kind, amount, ...(yearToDate === undefined ? {} : { yearToDate }) })), ...more })
const quebec = pay("Atelier Nord", 2020.88, [
  ["Salaire régulier", "earning", 3000], ["Impôt fédéral", "incomeTax", 310], ["Impôt du Québec", "incomeTax", 390], ["RRQ", "cpp", 180], ["AE", "ei", 39.3], ["RQAP", "qpip", 14.82], ["Assurance collective", "deduction", 45]
])
const usual = pay("Harbour Design", 2155, [["Regular", "earning", 3000], ["Federal Tax", "incomeTax", 600], ["CPP", "cpp", 200], ["EI", "ei", 45]])

describe("a pay statement", () => {
  it("is filed with its job, and its deposit is split", () => {
    const { h, text, did } = does(home("QC", "Atelier Nord", row(chequing, 2020.88, "2026-11-30")), "add_pay_statement", quebec), [job] = jobsOf(h), s = job!.statements[0]!
    expect([totalOf(s, "incomeTax"), totalOf(s, "cpp"), totalOf(s, "qpip"), s.net]).toEqual([$(700), $(180), $(14.82), $(2020.88)])
    expect(register(h.ledger)[0]!.parts.map((p) => [p.line?.name, p.amount / 100, h.ledger.categories.find((c) => c.id === p.category)?.role])).toEqual([
      ["Salaire régulier", 3000, "salary"], ["Impôt fédéral", -310, "incomeTax"], ["Impôt du Québec", -390, "incomeTax"], ["RRQ", -180, "cpp"], ["AE", -39.3, "ei"], ["RQAP", -14.82, "ei"], ["Assurance collective", -45, "payrollBenefits"]
    ])
    const [filed, deposit, calculator, next] = text.split("\n")
    expect(filed).toBe("Filed the pay statement for Nov 30, 2026: $3,000.00 gross, $2,020.88 deposited.")
    expect(deposit).toBe("Its deposit is split into pay and deductions.")
    expect(calculator).toContain("Income tax wasn't compared: the calculator doesn't have the rates and credits in Quebec yet. QPIP wasn't compared: it isn't worked out yet.")
    expect(next).toMatch(/^Next pay \(Dec 15, 2026\) is expected to be \$[\d,.]+: income tax \$[\d,.]+, QPP \$[\d,.]+, EI \$[\d,.]+\. Income tax is worked out with Alberta's rules for now/)
    expect(did).toBe("filed your pay statement for Nov 30, 2026 ($2,020.88 deposited).")
  })

  it("PT-34: one from Quebec goes by Quebec's rules, wherever the household is", () => {
    expect(does(home("ON", "Atelier Nord"), "add_pay_statement", quebec).text).toContain("Quebec's own tax return isn't built yet")
    const ontario = does(home("ON"), "add_pay_statement", usual).text
    expect(ontario).toContain("Its deposit isn't here yet (Harbour Design, $2,155.00).")
    expect(ontario).toContain("The pay calculator differs: Income tax $600.00 on the statement, ")
    expect(ontario).not.toContain("Alberta")
  })

  it.each([true, false])("AO-43: CPP and EI at their maximums agree, with year-to-date figures (%s)", (hasToDate) => {
    const sent = pay("Harbour Design", 6000, [["Regular", "earning", 8000, 160_000], ["Income Tax", "incomeTax", 2000, 40_000], ["CPP", "cpp", 0, 4230.45], ["CPP2", "cpp2", 0, 416], ["EI", "ei", 0, 1123.07]].map((l) => (hasToDate ? l : l.slice(0, 3)) as unknown as Line), { payDate: "2026-10-30" })
    const { text } = does(home("AB"), "add_pay_statement", sent, "2026-11-02")
    expect(text).toMatch(/The pay calculator (agrees|differs: Income tax [^;]*\.$)/m)
  })

  it("the same day's takes its earlier copy's place", () => {
    const { h } = does(home("AB"), "add_pay_statement", usual), again = does(h, "add_pay_statement", pay("Harbour Design", 2145, [["Regular", "earning", 3000], ["Federal Tax", "incomeTax", 610], ["CPP", "cpp", 200], ["EI", "ei", 45]]))
    expect(again.text).toContain("$2,145.00 deposited, replacing the copy with that date.")
    expect(jobsOf(again.h)[0]!.statements).toHaveLength(1)
  })

  it("only says what a different deposit was when it may read", () => {
    const h = home("AB", "Harbour Design", { ...row(chequing, 2000, "2026-11-30", settling(paidBy("Harbour Design"), "2026-11-30")) }), said = (h: Household) => does(h, "add_pay_statement", usual)
    const linked: Household = { ...h, ledger: { ...h.ledger, entries: h.ledger.entries.map((e) => (e.kind !== "recorded" ? e : { ...e, postings: e.postings.map((p) => ("settles" in p && p.settles ? { ...p, settles: { ...p.settles, item: h.scheduling.items[0]!.id } } : p)) as unknown as typeof e.postings })) } }
    expect(said(linked).text).toContain("The Nov 30, 2026 deposit was not $2,155.00, so it's left as it is.")
    expect(said(linked).text).not.toContain("$2,000.00")
    expect(said(allowing(linked, { reading: true })).text).toContain("The Nov 30, 2026 deposit was $2,000.00, not $2,155.00")
  })

  const leave = (regular: number, off: number | undefined, more: object = {}) =>
    pay("Prairie Ridge Engineering", regular + (off ?? 0) - 1005, [["Regular", "earning", regular], ...(off === undefined ? [] : [["Unpaid leave", "earning", off] as const]), ["Federal Tax", "incomeTax", 600], ["CPP", "cpp", 200], ["EI", "ei", 45], ["Group RRSP", "rrsp", 160], ["Employer RRSP match", "benefit", 160]], more)

  it("pay taken back stays below zero, and isn't what the next pays are worked out from", () => {
    const { h } = does(demo(), "add_pay_statement", leave(4000, -200)), [job] = jobsOf(h), s = job!.statements.find((x) => x.payDate === d("2026-11-30"))!
    expect([grossOf(s), s.net, grossOn(job!, d("2026-12-15"))]).toEqual([$(3800), $(2795), $(4000)])
    const plain = does(demo(), "add_pay_statement", leave(4000, undefined)).h, next = (h: Household) => paysThrough(h, jobsOf(h)[0]!, d("2026-12-31")).find((p) => p.pay.payDate === d("2026-12-15"))!.pay
    expect([next(h).net, grossOf(next(h))]).toEqual([next(plain).net, $(4000)])
    // Deductions printed below zero are taken off all the same.
    const sent = leave(4000, undefined), negative = { ...sent, items: sent.items.map((i) => (i.kind === "earning" ? i : { ...i, amount: -i.amount })) }
    expect(jobsOf(does(demo(), "add_pay_statement", negative).h)[0]!.statements.find((x) => x.payDate === d("2026-11-30"))!.net).toBe($(2995))
  })

  it.each<[object, string]>([
    [{ payDate: "2026-11-31" }, "`payDate` should be a date like 2026-12-15."], [{ net: 2200 }, "Its earnings ($3,000.00) less deductions ($845.00) come to $2,155.00, not the net pay of $2,200.00. Check each item's kind and amount."],
    [{ net: 1e17 }, "`net` should be in dollars"], [{ employer: "" }, "It needs `employer`."], [{ items: [] }, "It has no earnings."], [{ items: [{ name: "Tips", kind: "tips", amount: 1 }] }, "`items[0].kind` should be earning, incomeTax, cpp,"],
    [{ items: [{ name: "Regular", kind: "earning", amount: "lots" }] }, "`items[0].amount` should be in dollars"], [{ net: -200, items: [{ name: "Unpaid leave", kind: "earning", amount: -200 }] }, "Its earnings come to −$200.00, so there's no pay to file."],
    [{ net: -100, items: [{ name: "Regular", kind: "earning", amount: 100 }, { name: "CPP", kind: "cpp", amount: 200 }] }, "Its net pay is −$100.00"],
    [{ employer: "Somebody Else" }, "No job or scheduled income matches “Somebody Else”. Say which one the pay is deposited by"], [{ document: "/tmp/pay.zip" }, "not .zip."]
  ])("PT-08: refuses %j", (more, says) => {
    expect(refused(home("AB"), "add_pay_statement", { ...usual, ...more })).toContain(says)
  })

  it("says which deposit it is, and takes its PDF along", () => {
    const h = home("AB"), sent = { ...usual, employer: "Numbered Company 12", deposit: "harbour design", document: "/tmp/Pay stub.pdf" }
    const called = callTool("add_pay_statement", sent, { household: h, today: d(today), dayOf: () => d(today), assistant: undefined, learnsRules: true, fresh: { now: 0 as Moment, id: () => crypto.randomUUID().toUpperCase() } })
    if (called.kind !== "answered") throw new Error(called.text)
    expect(called.answer.keeps).toEqual({ from: "/tmp/Pay stub.pdf", as: "pay-statements/2026-11-30.pdf" })
    expect(called.answer.text).toContain("deposited. Kept a copy of the document with it.")
    expect(jobsOf(Result.getOrThrow(change(h, called.answer.change!.command)))[0]).toMatchObject({ employer: "Numbered Company 12", ruleID: h.scheduling.items[0]!.id, statements: [{ document: "pay-statements/2026-11-30.pdf" }] })
  })
})

describe("what the year's tax rests on", () => {
  const filed = () => does(home("AB"), "add_pay_statement", usual).h

  it("is set, and the estimate is only told when it may read", () => {
    const { h, text, did } = does(filed(), "set_tax_details", { otherIncome: 500, extraRRSP: 1200.5, rrspRoom: 18_000, rrspRoomYear: 2026 })
    expect(jobsOf(h)[0]).toMatchObject({ otherIncome: $(500), extraRRSP: $(1200.5), rrspRoom: $(18_000), rrspRoomYear: 2026 })
    expect(text).toBe("Set other income $500.00, RRSP outside payroll $1,200.50 and RRSP limit $18,000 for 2026.")
    expect(did).toBe("updated your tax details: other income $500.00, RRSP outside payroll $1,200.50 and RRSP limit $18,000 for 2026.")
    // Only what's given changes.
    const more = does(allowing(h, { reading: true }), "set_tax_details", { otherIncome: 0, rrspRoom: 19_000 })
    expect(jobsOf(more.h)[0]).toMatchObject({ otherIncome: Money.zero, extraRRSP: $(1200.5), rrspRoom: $(19_000), rrspRoomYear: 2026 })
    expect(more.text).toMatch(/^Set other income \$0\.00 and RRSP limit \$19,000 for 2026\. 2026 estimate: tax \$[\d,.]+, withheld \$[\d,.]+, so (a refund of about \$[\d,]+|about \$[\d,]+ owing)\.$/)
  })

  it("is refused as a whole", () => {
    expect(refused(home("AB"), "set_tax_details", { otherIncome: 500 })).toBe("There are no pay statements yet; add one with add_pay_statement first. Nothing was changed.")
    expect(refused(filed(), "set_tax_details", {})).toContain("Nothing to set: give otherIncome, extraRRSP or rrspRoom.")
    expect(refused(filed(), "set_tax_details", { rrspRoomYear: 2026 })).toContain("give that too.")
    expect(refused(filed(), "set_tax_details", { otherIncome: 1e17, extraRRSP: 200 })).toContain("`otherIncome` should be in dollars")
    expect(refused(filed(), "set_tax_details", { otherIncome: -5 })).toContain("zero or more")
  })
})
