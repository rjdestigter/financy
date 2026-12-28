import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { budgetFor } from "../src/application/budget/budget.ts"
import { behindIn, budgetItems, notInWords } from "../src/application/budget/not-in-yet.ts"
import { untilPayday } from "../src/application/budget/payday.ts"
import { entriesIn } from "../src/application/budget/rows.ts"
import { closeMonth, monthToClose } from "../src/application/budget/planning.ts"
import { monthHeadline, sumOf } from "../src/application/budget/words.ts"
import { type AccountFreshness, freshness } from "../src/application/freshness.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { pace } from "../src/contexts/budgeting/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import type { Account, Category } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { type AccountId, type Day, Days } from "../src/shared-kernel/index.ts"
import { homeWith, paid, plan, top } from "./support/budget.ts"
import { $, account, bill, d, income, monthly, transfer } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* A budget whose statements are some days or weeks behind. Every name and amount is made up. */

const december = d("2026-12-01"), from = { start: d("2026-09-01") }
const imported = (e: ReturnType<typeof paid>) => ({ ...e, postings: (e as { postings: ReadonlyArray<object> }).postings.map((p) => ("account" in p ? { ...p, bank: { fingerprint: "made-up" } } : p)) }) as typeof e

/** Pay on the 15th and the 30th, rent on the 20th, and savings on the 16th, with statements up to December 7 unless told otherwise. */
const home = (through = "2026-12-07", more: { readonly isTyped?: boolean; readonly entries?: (of: { readonly chequing: Account; readonly salary: Category; readonly pay: ScheduledItem }) => ReadonlyArray<ReturnType<typeof paid>> } = {}) => {
  const chequing = account("Chequing", 2000, through), savings = account("Savings", 5000, through, { kind: "savings" }), food = top("Food"), rent = top("Rent"), salary = top("Salary", { isIncome: true })
  const pay = income("Pay", 3000, { ...monthly(15), ...from }, chequing, { category: salary.id }), second = income("Second pay", 1000, { ...monthly(30), ...from }, chequing, { category: salary.id })
  const rented = bill("Rent", 1500, { ...monthly(20), ...from }, chequing, { category: rent.id }), saving = transfer("To savings", 200, { ...monthly(16), ...from }, chequing, savings)
  const bought = paid(chequing, -300, "2026-12-07", food)
  const h = homeWith({
    accounts: [chequing, savings], categories: [food, rent, salary], items: [pay, second, rented, saving], plans: [plan(food, 800)],
    entries: [more.isTyped ? bought : imported(bought), ...(more.entries?.({ chequing, pay, salary }) ?? [])]
  })
  return { h: { ...h, retirement: undefined } as unknown as Household, chequing, savings, food, pay, salary }
}
const month = (h: Household, today: string, of = december) => budgetFor(h, d(today))(of)

describe("what the statements don't reach", () => {
  it("counts pay, bills and savings that were due since as expected, in their own month", () => {
    const { h } = home(), then = month(h, "2026-12-08")
    for (const today of ["2026-12-14", "2026-12-22", "2026-12-28", "2027-01-02", "2027-01-20"]) {
      const b = month(h, today)
      expect([b.expected, b.fixed, b.savings, b.left], today).toEqual([$(4000), $(1500), $(200), then.left])
    }
    expect(then.left).toBe($(4000 - 1500 - 200 - 300))
  })

  it("leaves the next month without what was due in the one before", () => {
    const { h } = home(), january = d("2027-01-01")
    // The pay of Dec 30 is late, and the forecast has it go through today.
    expect(householdForecast(h, d("2027-01-02")).items.some((i) => i.name === "Second pay" && i.day === d("2027-01-02"))).toBe(true)
    expect([month(h, "2027-01-02", january).expected, month(h, "2026-12-08", january).expected]).toEqual([$(4000), $(4000)])
  })

  it("no longer expects one once the statements are past it", () => {
    const { h } = home("2026-12-18"), b = month(h, "2027-01-10")
    expect([b.expected, b.savings]).toEqual([$(1000), 0])
  })

  it("doesn't count one twice that's recorded, nor one that was skipped", () => {
    const { h, pay } = home(), skipped = { ...h, scheduling: { items: h.scheduling.items.map((i) => (i.id === pay.id ? { ...i, skipped: [d("2026-12-15")] } : i)) } } as Household
    expect(month(skipped, "2026-12-28").expected).toBe($(1000))
    const { h: recorded } = home("2026-12-07", { entries: ({ chequing, pay, salary }) => [paid(chequing, 3100, "2026-12-15", salary, { item: pay.id, nominal: d("2026-12-15") })] }), b = month(recorded, "2026-12-28")
    expect([b.received, b.expected]).toEqual([$(3100), $(1000)])
  })

  it("says nothing of an account whose rows are typed in: there, what isn't here wasn't made", () => {
    const { h } = home("2026-12-07", { isTyped: true })
    expect(month(h, "2026-12-28").expected).toBe($(1000))
    expect(budgetItems(h, d("2026-12-28")).filter((i) => i.day < d("2026-12-22"))).toEqual([])
  })

  it("a row lists it on its own day, and one that's gone by isn't said to go out before payday", () => {
    const { h } = home(), today = d("2026-12-28"), b = month(h, "2026-12-28"), rent = h.ledger.categories.find((c) => c.name === "Rent")!
    expect(entriesIn(h, today, december, new Set([rent.id])).map((e) => [e.name, Days.toIso(e.day), e.out])).toEqual([["Rent", "2026-12-20", $(1500)]])
    expect(b.left).toBeGreaterThan(0)
    expect(untilPayday(h, today)).toMatchObject({ goingOut: [], toSavings: 0 })
  })

  it("the sample household's month isn't over for being behind, whenever it's looked at", () => {
    const h = demo(), left = (today: Day) => budgetFor(h, today)(december).left
    for (let day = d("2026-12-08"); day <= d("2027-01-20"); day = Days.addDays(day, 4)) expect(left(day), Days.toIso(day)).toBeGreaterThan(0)
  })

  it("a month closed while it's behind passes nothing on until more is in", () => {
    const { h } = home(), today = d("2027-01-02"), b = budgetFor(h, today)(december), id = { now: 0 as never, id: () => crypto.randomUUID() }
    const { command } = Result.getOrThrow(closeMonth(h, b, { name: "January's day to day", to: { kind: "room" } }, id)), closed = Result.getOrThrow(change(h, command))
    for (const day of ["2027-01-02", "2027-01-09", "2027-02-15"]) expect(budgetFor(closed, d(day))(december).sinceClosing, day).toBe(0)
  })
})

describe("whether a month is all in", () => {
  const of = (more: Partial<AccountFreshness> = {}): AccountFreshness => ({
    kind: "statements", through: d("2026-12-07"), cycle: 31, isLate: false, isQuiet: false, account: "a" as AccountId, name: "Chequing", kindOfAccount: "chequing", importedOn: d("2026-12-08"), isUnused: false,
    page: undefined as never, says: "", explains: "", ...more
  })
  const january2 = d("2027-01-02"), names = (all: ReadonlyArray<AccountFreshness>, today = january2) => behindIn(december, all, today).map((f) => f.name)

  it("waits for chequing and cards, and for nothing that isn't used or isn't downloaded", () => {
    expect(names([of(), of({ name: "Visa", kindOfAccount: "creditCard" }), of({ name: "Old card", kindOfAccount: "creditCard", isUnused: true }), of({ name: "Savings", kindOfAccount: "savings" }), of({ name: "Typed", kind: "none", through: undefined }), of({ name: "Synced", kind: "synced" })])).toEqual(["Chequing", "Visa"])
  })

  it("a file from after the month has all of it when it goes nearly to its end", () => {
    const at = (through: string, importedOn: string) => names([of({ through: d(through), importedOn: d(importedOn) })]).length === 0
    expect([at("2026-12-31", "2026-12-31"), at("2026-12-28", "2027-01-02"), at("2026-12-28", "2026-12-29"), at("2026-12-20", "2027-01-02")]).toEqual([true, true, false, false])
  })

  it("in the month at hand, only more than a week behind is worth a word, and a later month has nothing to wait for", () => {
    expect([names([of()], d("2026-12-14")), names([of()], d("2026-12-15"))]).toEqual([[], ["Chequing"]])
    expect(behindIn(d("2027-01-01"), [of()], d("2026-12-28"))).toEqual([])
  })

  it("says where they stop", () => {
    const visa = of({ name: "Visa", through: d("2026-12-05") }), mc = of({ name: "Mastercard" })
    expect(notInWords(december, [of()], january2)?.text).toBe("December isn't all in yet: Chequing's statements stop at Dec 7, 2026. Import the rest before you close it.")
    expect(notInWords(december, [of(), visa], d("2026-12-28"))?.text).toBe("Chequing's statements stop at Dec 7 and Visa's at Dec 5, so what you spent since isn't counted.")
    expect(notInWords(december, [of(), mc], d("2026-12-28"))?.text).toBe("Chequing's and Mastercard's statements stop at Dec 7, so what you spent since isn't counted.")
    expect(notInWords(december, [], january2)).toBeUndefined()
  })

  it("a finished month says so instead of how it went, until it's closed", () => {
    const { h } = home(), b = budgetFor(h, january2)(december), behind = behindIn(december, freshness(h, january2, () => january2), january2)
    const head = monthHeadline(h, b, pace(b, january2), january2, notInWords(december, behind, january2))
    expect(head.line.text).toMatch(/^December isn't all in yet: Chequing's/)
    expect([head.aside, head.toDecide]).toEqual(["left so far", "Or close it with what's here."])
    expect(sumOf(b, january2)[0]!.note).toBe("$0 in · $4,000 not in yet")
    expect(monthToClose(h, january2)?.month).toBe(december)
  })
})
