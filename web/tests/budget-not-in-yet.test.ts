import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { budgetFor } from "../src/application/budget/budget.ts"
import { behindIn, budgetItems } from "../src/application/budget/not-in-yet.ts"
import { untilPayday } from "../src/application/budget/payday.ts"
import { entriesIn } from "../src/application/budget/rows.ts"
import { closeMonth, monthToClose, potsOf } from "../src/application/budget/planning.ts"
import { monthHeadline, notInWords, sumOf } from "../src/application/budget/words.ts"
import { statementsThrough } from "../src/application/freshness.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { pace } from "../src/contexts/budgeting/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import type { Account, Category } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { type Day, Days, type Moment } from "../src/shared-kernel/index.ts"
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
  const bought = paid(chequing, -300, through, food)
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

  it("a balance that's typed in later says nothing of what was due before it, and one that a file brought does", () => {
    const { chequing, h } = home(), at = 5 as Moment, known = (day: string) => ({ ...h, ledger: { ...h.ledger, accounts: h.ledger.accounts.map((a) => (a.id === chequing.id ? { ...a, known: { amount: a.known.amount, day: d(day), setAt: at } } : a)) } }) as Household
    const typed = known("2026-12-20"), b = month(typed, "2026-12-28")
    expect([b.expected, b.fixed, b.savings, b.left]).toEqual([$(4000), $(1500), $(200), $(2000)])
    const file = { id: "f" as never, date: at, fileName: "made-up.ofx", accountNames: ["Chequing"], added: 0, duplicates: 0, matched: 0, needsReview: 0 }
    expect(month({ ...typed, importing: { ...typed.importing, history: [file] } }, "2026-12-28").expected).toBe($(1000))
  })

  it("a row that doesn't say which payment it is stands for the one it could be", () => {
    const { h } = home("2026-12-07", { entries: ({ chequing, salary }) => [paid(chequing, 3100, "2026-12-14", salary), paid(chequing, -1500, "2026-12-21")] }), b = month(h, "2026-12-28")
    expect([b.received, b.expected, b.unfiledSpent, b.fixed, b.scheduled]).toEqual([$(3100), $(1000), $(1500), $(0), $(0)])
  })

  it("a small deposit under the pay's category doesn't stand for the pay", () => {
    const { h } = home("2026-12-12", { entries: ({ chequing, salary }) => [imported(paid(chequing, 200, "2026-12-11", salary)), paid(chequing, 50, "2026-12-14", salary)] })
    for (const today of ["2026-12-14", "2026-12-22", "2026-12-28"]) expect(month(h, today).expected, today).toBe($(4000))
  })

  it("an account that's kept by hand since one import years ago has nothing to wait for, and its closed months don't move", () => {
    const { h } = home("2026-09-10", { entries: ({ chequing, salary }) => ["2026-10-15", "2026-11-15", "2026-12-15"].map((day) => paid(chequing, 3200, day, salary)) })
    expect(statementsThrough(h, d("2026-12-28")).size).toBe(0)
    expect(["2026-10-01", "2026-11-01"].map((m) => month(h, "2026-12-28", d(m)).expected)).toEqual([0, 0])
  })

  it("isn't waited for more than two months after the statements stop", () => {
    const { h } = home(), months = ["2026-12-01", "2027-01-01", "2027-02-01", "2027-03-01"]
    expect(months.map((m) => month(h, "2027-05-20", d(m)).expected)).toEqual([$(4000), $(4000), 0, 0])
  })

  it("a pot still has the payment that's due out of it", () => {
    const { chequing, h } = home(), car = top("Car insurance", { isIrregular: true }), insured = bill("Insurance", 1200, { recurrence: { kind: "yearly", month: 12, on: { kind: "day", day: 10 } }, shift: "keep", calendar: "bank", ...from, end: { kind: "never" } }, chequing, { category: car.id })
    const withPot = { ...h, ledger: { ...h.ledger, categories: [...h.ledger.categories, car] }, scheduling: { items: [...h.scheduling.items, insured] }, budget: { plans: [...h.budget.plans, plan(car, 100)] } } as Household
    for (const today of ["2026-12-08", "2026-12-28"]) expect(potsOf(withPot, december, d(today))[0]?.due, today).toMatchObject({ day: d("2026-12-10"), short: $(1100) })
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
  const january2 = d("2027-01-02"), at = (day: string) => account("Chequing", 2000, day)
  const withCards = (): Household => {
    const { h } = home(), visa = account("Visa", -90, "2026-12-05", { kind: "creditCard" }), old = account("Old card", 0, "2026-10-08", { kind: "creditCard" })
    const rows = [imported(paid(visa, -90, "2026-12-05")), imported(paid(old, -25, "2026-10-07")), imported(paid(old, 25, "2026-10-08")), imported(paid(h.ledger.accounts[1]!, 1, "2026-11-30"))]
    return { ...h, ledger: { ...h.ledger, accounts: [...h.ledger.accounts, visa, old], entries: [...h.ledger.entries, ...rows] } }
  }
  const names = (h: Household, today = january2) => behindIn(h, december, today).map((b) => b.account.name)

  it("waits for chequing and cards, and for nothing that isn't used or that's typed in", () => {
    expect(names(withCards())).toEqual(["Chequing", "Visa"])
    expect(names(home("2026-12-07", { isTyped: true }).h)).toEqual([])
  })

  it("a card's payment that came with the chequing account's file doesn't make the card kept by hand", () => {
    const h = withCards(), [chequing] = h.ledger.accounts, visa = h.ledger.accounts.find((a) => a.name === "Visa")!, payment = paid(chequing!, -90, "2027-01-20")
    const [out] = (payment as unknown as { postings: ReadonlyArray<object> }).postings
    const move = { ...payment, postings: [{ ...out, bank: { fingerprint: "made-up" } }, { ...out, id: crypto.randomUUID(), account: visa.id, amount: $(90) }] } as unknown as typeof payment
    expect(statementsThrough({ ...h, ledger: { ...h.ledger, entries: [...h.ledger.entries, move] } }, d("2027-01-25")).get(visa.id)).toBe(d("2026-12-05"))
  })

  it("in the month at hand, only more than a week behind is worth a word, and a later month has nothing to wait for", () => {
    expect([names(home().h, d("2026-12-14")), names(home().h, d("2026-12-15"))]).toEqual([[], ["Chequing"]])
    expect(behindIn(home().h, d("2027-01-01"), d("2026-12-28"))).toEqual([])
  })

  it("says where they stop", () => {
    const says = (today: string, ...on: ReadonlyArray<string>) => notInWords(december, on.map((day, i) => ({ account: { ...at(day), name: ["Chequing", "Visa"][i]! }, through: d(day) })), d(today))?.text
    expect(says("2027-01-02", "2026-12-07")).toBe("December isn't all in yet: Chequing only has statements up to Dec 7, 2026. Import the rest before you close it.")
    expect(says("2026-12-28", "2026-12-07", "2026-12-05")).toBe("Chequing only has statements up to Dec 7 and Visa up to Dec 5, so what you spent since isn't counted.")
    expect(says("2026-12-28", "2026-12-07", "2026-12-07")).toBe("Chequing and Visa only have statements up to Dec 7, so what you spent since isn't counted.")
    expect(says("2027-01-02")).toBeUndefined()
  })

  it("a finished month says so instead of how it went, until it's closed", () => {
    const { h } = home(), b = budgetFor(h, january2)(december), head = monthHeadline(h, b, pace(b, january2), january2, notInWords(december, behindIn(h, december, january2), january2))
    expect(head.line.text).toMatch(/^December isn't all in yet: Chequing only/)
    expect([head.aside, head.toDecide]).toEqual(["left so far", "Or close it with what's here."])
    expect(sumOf(b, january2).slice(0, 2).map((p) => p.note)).toEqual(["$0 in · $4,000 not in yet", "$0 paid · $1,500 not in yet"])
    expect(monthToClose(h, january2)?.month).toBe(december)
  })
})
