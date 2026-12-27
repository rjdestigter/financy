import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { type Dealt, type Fresh, markAsDone, NotDealt, recordWhatsDue } from "../src/application/dealing.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { importFile } from "../src/application/import-file.ts"
import { setIn } from "../src/application/budget/set-elsewhere.ts"
import { fileStatement } from "../src/application/pay/file-statement.ts"
import { addJob, categoriesForPay } from "../src/application/pay/jobs.ts"
import { change, type Household, jobsOf, newHousehold } from "../src/contexts/household/index.ts"
import { type CategoryRole, register, unsound } from "../src/contexts/ledger/index.ts"
import type { PayStatement } from "../src/contexts/payroll/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { type CategoryId, Money, type Moment } from "../src/shared-kernel/index.ts"
import { $, account, d, income, ledger, monthly, row, settling, twiceMonthly } from "./support/build.ts"
import { type Said, statement } from "./support/pay.ts"

/* Pay statements and the deposits they're of. A made-up job: $3,000 twice a month since January 2026, $50 of premiums off each pay. */

let made = 0
const fresh: Fresh = { now: 900_000_000 as Moment, id: () => `ABCDEFAB-0000-4000-B000-${String(++made).padStart(12, "0")}` }
const today = d("2026-12-12"), chequing = account("Chequing", 5000, "2026-10-01")
const pay = income("Maple Widgets", 2000, { ...twiceMonthly(15, "last"), shift: "before", start: d("2026-01-01") }, chequing, { matchText: ["maple"] })
const home = (entries: Parameters<typeof ledger>[1] = [], items: ReadonlyArray<ScheduledItem> = [pay]): Household => {
  const h = newHousehold("AB", fresh.id)
  return {
    ...h, ledger: { ...ledger([chequing], entries), categories: h.ledger.categories }, scheduling: { items }, budget: { plans: [] },
    importing: { ...h.importing, links: [{ account: chequing.id, importKey: "cheq-0" }] }
  }
}
const does = (h: Household, dealt: Result.Result<Dealt, NotDealt>) => {
  const { command, says } = Result.getOrThrow(dealt), now = Result.getOrThrow(change(h, command))
  expect(unsound(now.ledger)).toBeUndefined()
  return { h: now, says }
}
const read = ({ id: _, ...s }: PayStatement, employer = "Maple Widgets Ltd.", deposit?: string) => ({ employer, statement: s, ...(deposit === undefined ? {} : { deposit }) })
const usual: ReadonlyArray<Said> = [["Regular", "earning", 3000], ["Income tax", "incomeTax", 600], ["Health & dental", "deduction", 50]]
const file = (h: Household, s: PayStatement, ...more: [employer?: string, deposit?: string]) => does(h, fileStatement(h, read(s, ...more), fresh))
const filed = (h: Household, ...statements: ReadonlyArray<PayStatement>): Household => statements.reduce((so, s) => file(so, s).h, h)
const inRole = (h: Household, role: CategoryRole): CategoryId => h.ledger.categories.find((c) => c.role === role)!.id
const partsOn = (h: Household, day: string) => register(h.ledger).filter((r) => r.day === d(day)).map((r) => r.parts.map((p) => [p.line?.name, p.amount / 100, h.ledger.categories.find((c) => c.id === p.category)?.role]))
const expected = (h: Household, from = today) => householdForecast(h, from).items.filter((i) => i.source.kind === "scheduled")
const download = (h: Household, ...rows: ReadonlyArray<readonly [day: string, words: string, dollars: number]>) => {
  const text = `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n${rows.map(([day, words, n]) => `"cheq-0",${day.slice(5, 7)}/${day.slice(8)}/${day.slice(0, 4)},"${words}",,,${n},`).join("\n")}\n`
  return does(h, Result.mapError(importFile(h, { name: "chq.csv", text }, today, fresh), ({ message }) => new NotDealt({ message }))).h
}
const split = [["Regular", 3000, "salary"], ["Income tax", -600, "incomeTax"], ["Health & dental", -50, "payrollBenefits"]]
const bonus = (day: string, gross = 10_000, tax = 4000) => statement(day, ["Bonus", "earning", gross], ["Income tax", "incomeTax", tax])

describe("filing a pay statement", () => {
  it("makes the job on the first one, with the categories a pay needs, and splits its deposit (PT-09)", () => {
    const h = home([row(chequing, 2350, "2026-10-30", settling(pay, "2026-10-31")), row(chequing, 2350, "2026-10-15")])
    const { h: now, says } = file(h, statement("2026-10-30", ...usual))
    expect(jobsOf(now)).toMatchObject([{ employer: "Maple Widgets Ltd.", periodsPerYear: 24, ruleID: pay.id, salary: [{ from: d("2026-10-30"), gross: $(3000) }] }])
    expect([partsOn(now, "2026-10-30"), partsOn(now, "2026-10-15")]).toEqual([[split], [[[undefined, 2350, undefined]]]])
    expect(says).toMatch(/^Filed the pay statement for Oct 30, 2026: \$3,000\.00 gross, \$2,350\.00 deposited\. Its deposit is split into pay and deductions\. The pay calculator differs: Income tax \$600\.00 on the statement, /)
    // One that nothing was known of is known for its payday now.
    const both = file(now, statement("2026-10-15", ...usual)).h
    expect(partsOn(both, "2026-10-15")).toEqual([split])
    expect(register(both.ledger).find((r) => r.day === d("2026-10-15"))!.posting.settles).toEqual(settling(pay, "2026-10-15"))
    expect(file(both, statement("2026-10-15", ...usual)).says).toContain("replacing the copy with that date")
  })
  it("leaves a deposit of another amount, and lines that someone wrote", () => {
    const h = home([row(chequing, 2300, "2026-10-30", settling(pay, "2026-10-31"))])
    const { h: now, says } = file(h, statement("2026-10-30", ...usual))
    expect(says).toContain("The Oct 30, 2026 deposit was $2,300.00, not $2,350.00, so it's left as it is.")
    expect(now.ledger.entries).toEqual(h.ledger.entries)
    expect(file(home(), statement("2026-10-30", ...usual)).says).toContain("Its deposit isn't here yet (Maple Widgets, $2,350.00).")
  })
  it("doesn't take one that the bank calls something else", () => {
    const refund = download(home(), ["2026-10-30", "CORNER STORE REFUND", 2350]), its = download(home(), ["2026-10-30", "MAPLE WIDGETS", 2350])
    expect([refund, its].map((h) => partsOn(file(h, statement("2026-10-30", ...usual)).h, "2026-10-30"))).toEqual([[[[undefined, 2350, undefined]]], [split]])
  })
  it("puts right what the app recorded by itself (PT-05)", () => {
    const self = { ...pay, recordsItselfFrom: d("2026-12-01") }
    const h = filed(home([], [self]), statement("2026-11-13", ...usual), statement("2026-11-30", ...usual)), day = d("2026-12-15")
    const recorded = does(h, Result.succeed(recordWhatsDue(h, day, fresh)!)).h, own = (of: Household) => register(of.ledger).find((r) => r.day === day)!
    const due = householdForecast(h, day).items.find((i) => i.nominal === day)!
    expect(own(recorded).amount).toBe(due.amount)
    const { h: now } = file(recorded, statement("2026-12-15", ["Regular", "earning", 3100], ["Income tax", "incomeTax", 640]))
    expect([own(now).amount, own(now).posting.settles]).toEqual([$(2460), settling(pay, "2026-12-15")])
    // Also when a copy had it at nothing.
    const none = file(recorded, statement("2026-12-15", ["Regular", "earning", 3100], ["RRSP", "rrsp", 3100])).h
    expect([own(none).amount, own(file(none, statement("2026-12-15", ["Regular", "earning", 3100], ["Income tax", "incomeTax", 640])).h).amount]).toEqual([$(0), $(2460)])
  })
  it("goes to the job it's from, and a new employer's to a new job (PT-03)", () => {
    const bakery = income("Corner Bakery", 0, monthly("last"), chequing), tutoring = income("Lakeside Tutoring", 500, monthly(15), chequing)
    const one = filed(home([], [pay, bakery, tutoring]), statement("2026-10-30", ...usual))
    const two = does(one, addJob(one, { deposit: bakery.id, employer: "Corner Bakery", gross: $(1500), periodsPerYear: 12 }, today, fresh)).h
    const three = file(file(two, statement("2026-11-30", ["Hours", "earning", 1500]), "Corner Bakery Ltd.").h, statement("2026-11-13", ["Hours", "earning", 520]), "Lakeside Tutoring").h
    expect(jobsOf(three).map((j) => [j.employer, j.statements.length, j.periodsPerYear])).toEqual([["Maple Widgets Ltd.", 1, 24], ["Corner Bakery", 1, 12], ["Lakeside Tutoring", 1, 12]])
    const unknown = fileStatement(two, read(statement("2026-11-13", ["Hours", "earning", 520]), "Hilltop"), fresh)
    expect(Result.isFailure(unknown) && unknown.failure.message).toBe("No job or scheduled income matches “Hilltop”. Say which one the pay is deposited by: Lakeside Tutoring.")
    expect(jobsOf(file(two, statement("2026-11-13", ["Hours", "earning", 520]), "Hilltop", "lakeside tutoring").h)).toHaveLength(3)
    const nobody = fileStatement(one, read(statement("2026-11-13", ...usual), " "), fresh)
    expect(Result.isFailure(nobody) && nobody.failure.message).toBe("The statement doesn't say who the employer is.")
    // With one job there's no doubt.
    expect(jobsOf(file(one, statement("2026-11-13", ...usual), "MW Payroll").h)[0]!.statements).toHaveLength(2)
  })
  it("says how the calculator compares, by what came before in the year (PT-11)", () => {
    const high: ReadonlyArray<Said> = [["Regular", "earning", 8000], ["CPP", "cpp", 0], ["CPP2", "cpp2", 0], ["EI", "ei", 0]]
    const { says } = file(home(), statement("2026-10-30", ...high))
    expect(says).not.toMatch(/CPP|EI \$/)
    const toDate = file(home(), statement("2026-10-30", ["Regular", "earning", 8000, 160_000], ["CPP", "cpp", 0, 4230.45], ["CPP2", "cpp2", 0, 416], ["EI", "ei", 0, 1123.07])).says
    expect(toDate).not.toMatch(/CPP|EI \$/)
  })
  it("in Quebec compares QPP and EI, and says what it can't (PT-32)", () => {
    const { says } = file(home(), statement("2026-01-15", ["Salaire", "earning", 3000], ["RRQ", "cpp", 179.81], ["AE", "ei", 39], ["RQAP", "qpip", 14.82]))
    expect(says).toContain("The pay calculator agrees with its QPP and EI to the cent. Income tax wasn't compared: the calculator doesn't have the rates and credits in Quebec yet. QPIP wasn't compared: it isn't worked out yet.")
  })
})

describe("a deposit that comes in", () => {
  const known = () => filed(home(), statement("2026-10-15", ...usual), statement("2026-10-30", ...usual), statement("2026-11-13", ...usual), statement("2026-11-30", ...usual))
  it("is split by the statement that's here already", () => {
    const h = download(known(), ["2026-11-30", "MAPLE WIDGETS PAYROLL", 2350])
    expect(partsOn(h, "2026-11-30")).toEqual([split])
    expect(register(h.ledger).at(-1)!.posting.settles).toEqual(settling(pay, "2026-11-30"))
  })
  it.each([[6000, 10_000, 4000], [2350, 3000, 650]])("of a bonus alone leaves the payday beside it open, at $%d (PT-15)", (net, gross, tax) => {
    const h = filed(known(), bonus("2026-12-11", gross, tax)), dec15 = expected(h).find((i) => i.nominal === d("2026-12-15"))!
    const now = download(h, ["2026-12-11", "MAPLE WIDGETS PAYROLL", net])
    const deposit = register(now.ledger).find((r) => r.day === d("2026-12-11"))!
    expect([deposit.posting.settles, deposit.parts.map((p) => p.amount)]).toEqual([{ item: pay.id }, [$(gross), $(-tax)]])
    expect(expected(now).find((i) => i.nominal === d("2026-12-15"))?.amount).toBe(dec15.amount)
    // The statement can come after the deposit was taken for the payday's.
    const taken = home([row(chequing, net, "2026-12-11", settling(pay, "2026-12-15"), undefined, { bank: { fingerprint: "x" } })])
    const freed = filed(taken, statement("2026-11-30", ...usual), bonus("2026-12-11", gross, tax))
    expect(register(freed.ledger).find((r) => r.day === d("2026-12-11"))!.posting.settles).toEqual({ item: pay.id })
  })
  describe("beside a bonus of as much", () => {
    const due = expected(known()).find((i) => i.nominal === d("2026-12-15"))!.amount / 100, itsBonus = () => bonus("2026-12-11", due, 0), regular = () => statement("2026-12-15", ["Regular", "earning", due])
    const both = () => filed(known(), itsBonus()), dec = (h: Household, day: string) => register(h.ledger).find((r) => r.day === d(day))!.posting.settles
    it("is the payday's when the bonus has its own, or the pay's statement is nearer", () => {
      const now = download(both(), ["2026-12-11", "MAPLE WIDGETS PAYROLL", due], ["2026-12-15", "MAPLE WIDGETS PAYROLL", due])
      expect([dec(now, "2026-12-11"), dec(now, "2026-12-15")]).toEqual([{ item: pay.id }, settling(pay, "2026-12-15")])
      const later = download(download(both(), ["2026-12-11", "MAPLE WIDGETS PAYROLL", due]), ["2026-12-15", "MAPLE WIDGETS PAYROLL", due])
      expect(dec(later, "2026-12-15")).toEqual(settling(pay, "2026-12-15"))
      const stated = download(filed(both(), regular()), ["2026-12-15", "MAPLE WIDGETS PAYROLL", due])
      expect(dec(stated, "2026-12-15")).toEqual(settling(pay, "2026-12-15"))
    })
    it("stays the payday's when the bonus is filed after it", () => {
      const paid = download(known(), ["2026-12-15", "MAPLE WIDGETS PAYROLL", due]), stated = filed(paid, regular())
      for (const h of [paid, stated]) expect(dec(filed(h, itsBonus()), "2026-12-15")).toEqual(settling(pay, "2026-12-15"))
      expect(partsOn(filed(stated, itsBonus()), "2026-12-15")).toEqual([[["Regular", due, "salary"]]])
    })
    it("is the payday's when it comes first and its statement isn't here", () => {
      const now = download(both(), ["2026-12-15", "MAPLE WIDGETS PAYROLL", due])
      expect(dec(now, "2026-12-15")).toEqual(settling(pay, "2026-12-15"))
      expect(dec(download(now, ["2026-12-11", "MAPLE WIDGETS PAYROLL", due]), "2026-12-11")).toEqual({ item: pay.id })
    })
    it("from another employer is that one's", () => {
      const other = income("Lakeside Tutoring", 500, monthly(28), chequing), h = filed(home([], [pay, other]), statement("2026-11-30", ...usual), bonus("2026-12-10"))
      const two = file(h, bonus("2026-12-11"), "Lakeside Tutoring").h
      const now = download(two, ["2026-12-10", "MAPLE WIDGETS PAYROLL", 6000], ["2026-12-11", "TRANSFER IN", 6000])
      expect([dec(now, "2026-12-10"), dec(now, "2026-12-11")]).toEqual([{ item: pay.id }, { item: other.id }])
      expect(partsOn(now, "2026-12-11")).toEqual([[["Bonus", 10_000, "salary"], ["Income tax", -4000, "incomeTax"]]])
    })
    it("isn't the job's when the bank's words say otherwise", () => {
      const now = download(both(), ["2026-12-11", "CORNER STORE REFUND", due])
      expect([dec(now, "2026-12-11"), partsOn(now, "2026-12-11")]).toEqual([undefined, [[[undefined, due, undefined]]]])
    })
  })
  it("of one bonus stays that one's when another of as much is filed", () => {
    const h = download(filed(known(), bonus("2026-12-08", 3000, 650)), ["2026-12-08", "MAPLE WIDGETS PAYROLL", 2350])
    const both = filed(h, statement("2026-12-10", ["Back pay", "earning", 2500], ["Income tax", "incomeTax", 150]))
    expect(partsOn(both, "2026-12-08")).toEqual([[["Bonus", 3000, "salary"], ["Income tax", -650, "incomeTax"]]])
    expect(partsOn(download(both, ["2026-12-10", "MAPLE WIDGETS PAYROLL", 2350]), "2026-12-10")).toEqual([[["Back pay", 2500, "salary"], ["Income tax", -150, "incomeTax"]]])
  })
  it("goes back to its payday when its statement was a bonus's by mistake", () => {
    const wrong = download(filed(known(), bonus("2026-12-15", 3000, 650)), ["2026-12-15", "MAPLE WIDGETS PAYROLL", 2350]), of = (h: Household) => register(h.ledger).at(-1)!.posting.settles
    const right = filed(wrong, statement("2026-12-15", ...usual))
    expect([of(wrong), of(right), partsOn(right, "2026-12-15")]).toEqual([{ item: pay.id }, settling(pay, "2026-12-15"), [split]])
    expect(expected(right).some((i) => i.nominal === d("2026-12-15"))).toBe(false)
  })
  it("is what the forecast had when it's marked as received, in the pay's own lines", () => {
    const h = known(), next = expected(h)[0]!, now = does(h, markAsDone(h, next, d("2026-12-15"), fresh)).h
    const r = register(now.ledger).find((x) => x.posting.settles?.nominal === next.nominal)!
    expect(r.parts.map((p) => p.line?.name)).toEqual(["Regular", "Income tax", "CPP", "EI", "Health & dental"].filter((n) => next.charges!.some((c) => c.name === n)))
    expect(Money.sum(r.parts.map((p) => p.amount))).toBe(next.amount)
  })
})

describe("weekly pays whose statements come days after", () => {
  const weekly = income("Maple Widgets", 1000, { ...monthly(1), recurrence: { kind: "weekly", weeks: 1, anchor: d("2026-10-02") }, start: d("2026-10-02") }, chequing, { matchText: ["maple"] })
  const first = statement("2026-10-06", ["Hours", "earning", 1200], ["Union dues", "deduction", 200]), second = statement("2026-10-13", ["Hours", "earning", 1100], ["Union dues", "deduction", 100])
  const hours = (h: Household, day: string) => (partsOn(h, day)[0] as ReadonlyArray<ReadonlyArray<unknown>>).map((p) => p[1])
  it("each have the lines of their own week's", () => {
    const h = filed(home([], [weekly]), first, second), now = download(h, ["2026-10-02", "MAPLE WIDGETS", 1000], ["2026-10-09", "MAPLE WIDGETS", 1000])
    expect([hours(now, "2026-10-02"), hours(now, "2026-10-09")]).toEqual([[1200, -200], [1100, -100]])
  })
  it("also when the deposits were here first", () => {
    const h = filed(home([row(chequing, 1000, "2026-10-02", settling(weekly, "2026-10-02")), row(chequing, 1000, "2026-10-09", settling(weekly, "2026-10-09"))], [weekly]), first, second)
    expect([hours(h, "2026-10-02"), hours(h, "2026-10-09")]).toEqual([[1200, -200], [1100, -100]])
  })
  it("move a deposit that was taken for the week after, and leave one that's that week's", () => {
    const settled = (day: string) => {
      const h = filed(home([row(chequing, 1000, day, settling(weekly, "2026-10-09"))], [weekly]), first)
      return [register(h.ledger)[0]!.posting.settles?.nominal, hours(h, day).length]
    }
    expect([settled("2026-10-05"), settled("2026-10-09")]).toEqual([[d("2026-10-02"), 2], [d("2026-10-09"), 1]])
  })
})

describe("the budget", () => {
  it("has what comes off the month's pays, a bonus between them too (PT-16)", () => {
    const h = filed(home(), statement("2026-10-15", ...usual), statement("2026-10-30", ...usual)), of = (x: Household) => setIn(x, today)("pay", d("2026-10-01"))
    expect([of(h).get(inRole(h, "incomeTax")), of(h).get(inRole(h, "payrollBenefits")), of(h).get(inRole(h, "salary"))]).toEqual([$(1200), $(100), undefined])
    const more = filed(h, bonus("2026-10-22"))
    expect(of(more).get(inRole(more, "incomeTax"))).toBe($(5200))
  })
})

describe("adding a job", () => {
  it("works out its pays from the gross, with raises that keep up with prices", () => {
    const h = home(), { h: now, says } = does(h, addJob(h, { deposit: pay.id, employer: " Maple Widgets ", gross: $(3000), periodsPerYear: 24 }, today, fresh))
    expect(says).toBe("Added Maple Widgets: its pays are worked out from now on.")
    expect(jobsOf(now)[0]).toMatchObject({ employer: "Maple Widgets", yearlyRaise: 0.021 })
    expect(expected(now)[0]!.charges!.map((c) => c.name)).toEqual(["Regular", "Income tax", "CPP", "EI"])
    expect(categoriesForPay(now, fresh)).toEqual([])
    const group = now.ledger.categories.find((c) => c.name === "Payroll deductions")!
    expect(now.ledger.categories.filter((c) => c.kind === "inside" && c.parent === group.id).map((c) => c.name)).toEqual(["Income tax", "CPP", "EI", "RRSP", "Benefit premiums"])
  })
  it("gives a category that's there by that name the job", () => {
    const h = home(), withRole = h.ledger.categories.map((c) => { const { role: _, ...rest } = c; return c.name === "Salary" ? rest : c })
    const bare: Household = { ...h, ledger: { ...h.ledger, categories: withRole } }, now = categoriesForPay(bare, fresh).reduce<Household>((so, c) => Result.getOrThrow(change(so, c)), bare)
    expect(now.ledger.categories.filter((c) => c.name === "Salary")).toMatchObject([{ role: "salary" }])
  })
})
