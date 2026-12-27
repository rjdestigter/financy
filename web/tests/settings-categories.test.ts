import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { budgetFor } from "../src/application/budget/budget.ts"
import { potsOf } from "../src/application/budget/planning.ts"
import {
  archiveCategory, categoryRows, categoryView, colourChoices, colourOf, deleteCategory, giveColour, howManyArchived, mergeCategory, nudgeCategory, planMonthly, putInside, renameCategory, sayKindOfMoney,
  startCategory
} from "../src/application/categories.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { accountPostings, type Category, register, unsound } from "../src/contexts/ledger/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type CategoryId, type Day, Days, type Moment } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, monthly } from "./support/build.ts"
import { billedAt, homeWith, inside, paid, plan, top } from "./support/budget.ts"
import { demo } from "./support/fixtures.ts"

/* Settings › Categories, on made-up households. */

let made = 0
const fresh = () => ({ now: 900_000_000 as Moment, id: () => `FFFFFFFF-0000-4000-9000-${String(++made).padStart(12, "0")}` })
const today = d("2026-12-07"), december = d("2026-12-01"), november = d("2026-11-01")
type Dealt = ReturnType<typeof renameCategory>
const after = (h: Household, dealing: Dealt): Household => {
  const next = Result.getOrThrow(change(h, Result.getOrThrow(dealing).command))
  expect(unsound(next.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(next))).household).toEqual(next)
  return next
}
const says = (dealing: Dealt): string => Result.match(dealing, { onFailure: ({ message }) => `No: ${message}`, onSuccess: (x) => x.says })
const planned = (h: Household, id: CategoryId, month: Day) => budgetFor(h, today)(month).nodes.find((n) => n.category.id === id)?.planned
const called = (h: Household, name: string): Category => h.ledger.categories.find((c) => c.name === name)!

const chequing = account("Chequing", 5000, "2026-12-01")
const home = top("Home"), utilities = inside(home, "Utilities"), power = inside(utilities, "Power"), food = top("Food"), groceries = inside(food, "Groceries"), fun = top("Fun"), salary = top("Salary", { isIncome: true }),
  gifts = top("Gifts", { isIrregular: true }), old = top("Old hobby", { archived: true })
const hydro = bill("City Hydro", 120, monthly(9), chequing, { category: power.id })
const small = homeWith({
  accounts: [chequing], categories: [home, utilities, power, food, groceries, fun, salary, gifts, old], items: [hydro], billing: [billedAt(hydro, 120)], plans: [plan(groceries, 600), plan(food, 50), plan(gifts, 25)],
  entries: [paid(chequing, -80, "2026-11-04", groceries), paid(chequing, -90, "2026-12-04", groceries), paid(chequing, -30, "2026-11-20", fun)]
})

describe("the tree", () => {
  it("shows what's in use and what each comes to a month", () => {
    expect(categoryRows(small, false, today).map((r) => [`${"  ".repeat(r.level - 1)}${r.category.name}`, ...r.tags, r.transactions, r.monthly === undefined ? "" : r.monthly / 100])).toEqual([
      ["Home", 0, ""], ["  Utilities", 0, ""], ["    Power", 0, ""], ["Food", 0, 650], ["  Groceries", 2, 600], ["Fun", 1, ""], ["Salary", "Income", 0, ""], ["Gifts", "Irregular", 0, 25]
    ])
    expect([categoryRows(small, true, today).at(-1)!.tags, howManyArchived(small)]).toEqual([["Archived"], 1])
  })
  it("shows one whose parent is gone at the top, with what's in it", () => {
    const h = { ...small, ledger: { ...small.ledger, categories: small.ledger.categories.filter((c) => c.id !== food.id) } }
    expect(categoryRows(h, false, today).filter((r) => r.category.id === groceries.id).map((r) => [r.level, r.monthly])).toEqual([[1, $(600)]])
  })
  it("one says what it's for, what uses it, and where it can go", () => {
    const g = categoryView(small, groceries.id, today)!, f = categoryView(small, food.id, today)!
    expect([g.level, g.usedBy, g.stays, g.canHoldMore, g.canGoUp]).toEqual([2, "Used by 2 transactions.", "Something is filed under it: merge or archive it instead.", true, false])
    expect(g.plan).toEqual({ kind: "typed", label: "Monthly budget", amount: $(600), hint: "From December on; months before keep their plans." })
    expect(f.plan).toMatchObject({ label: "Monthly budget for Food itself", hint: "For spending filed under Food directly. The budgets of the categories inside it are added to this." })
    expect(categoryView(small, power.id, today)!.plan).toMatchObject({ kind: "planned", says: expect.stringContaining("follows your bills") })
    expect(categoryView(small, power.id, today)!.usedBy).toBe("Used by 1 scheduled item.")
    expect(categoryView(small, gifts.id, today)!.plan).toMatchObject({ hint: "$300 a year. From December on; months before keep their plans." })
    expect([categoryView(small, salary.id, today)!.plan, categoryView(small, fun.id, today)!.usedBy]).toEqual([undefined, "Used by 1 transaction."])
    // Power is as deep as it goes, so nothing goes in it; Food holds one, so it can't go two deep.
    expect(categoryView(small, power.id, today)!.canHoldMore).toBe(false)
    expect(f.canGoIn.map((c) => c.name)).toEqual(["Home", "Fun", "Salary", "Gifts"])
    expect(f.canMergeInto.map((c) => c.name)).not.toContain("Food › Groceries")
    expect(categoryView(small, "gone" as CategoryId, today)).toBeUndefined()
  })
})

describe("changing it", () => {
  it("adds one to be named, inside another or on its own, each with a name of its own", () => {
    const one = Result.getOrThrow(startCategory(small, undefined, fresh())), h = after(small, Result.succeed(one)), two = Result.getOrThrow(startCategory(h, undefined, fresh())), more = after(h, Result.succeed(two))
    expect([one.category, two.category].map((id) => more.ledger.categories.find((c) => c.id === id)!.name)).toEqual(["New category", "New category 2"])
    const within = Result.getOrThrow(startCategory(small, food.id, fresh()))
    expect([within.says, categoryView(after(small, Result.succeed(within)), within.category, today)!.level]).toEqual(["Added New category inside Food.", 2])
    expect(says(renameCategory(small, groceries.id, " Groceries and more "))).toBe("Renamed Groceries to Groceries and more.")
  })
  it("moves, changes a group's kind and colour, and trades places", () => {
    expect(categoryView(after(small, putInside(small, fun.id, food.id)), fun.id, today)!.level).toBe(2)
    expect(says(putInside(small, groceries.id, undefined))).toBe("Groceries is a group of its own now.")
    expect(categoryRows(after(small, sayKindOfMoney(small, food.id, "irregular")), false, today).find((r) => r.category.id === food.id)!.tags).toEqual(["Irregular"])
    expect(categoryView(after(small, giveColour(small, food.id, "Food")), food.id, today)!.category).toMatchObject({ colorKey: "Food" })
    expect([colourOf("food"), colourOf("something"), colourChoices.length]).toEqual(["Food", "Fees", 11])
    expect(categoryRows(after(small, nudgeCategory(small, fun.id, -1)), false, today).filter((r) => r.level === 1).map((r) => r.category.name)).toEqual(["Home", "Fun", "Food", "Salary", "Gifts"])
  })
  it("UB-48: a plan changes from this month on", () => {
    expect([planned(small, groceries.id, november), planned(small, groceries.id, december)]).toEqual([$(600), $(600)])
    const h = after(small, planMonthly(small, groceries.id, $(700), today, fresh()))
    expect([november, december, Days.addMonths(december, 1)].map((m) => planned(h, groceries.id, m))).toEqual([$(600), $(700), $(700)])
    expect(categoryView(h, groceries.id, today)!.plan).toMatchObject({ amount: $(700) })
    // One that starts later isn't this month's.
    const later = after(small, planMonthly(small, groceries.id, $(700), Days.addMonths(today, 1), fresh())), inRow = categoryRows(later, false, today).find((r) => r.category.id === groceries.id)!
    expect([categoryView(later, groceries.id, today)!.plan, inRow.monthly]).toEqual([expect.objectContaining({ amount: $(600) }), $(600)])
    // Coffee in the sample household, as the Mac's own check has it.
    const sample = demo(), coffee = called(sample, "Coffee").id, less = after(sample, planMonthly(sample, coffee, $(40), today, fresh()))
    expect([november, december].map((m) => planned(less, coffee, m))).toEqual([$(70), $(40)])
  })
  it("archives one and brings it back; its history stays", () => {
    const h = after(small, archiveCategory(small, fun.id, true))
    expect([categoryRows(h, false, today).some((r) => r.category.id === fun.id), register(h.ledger).filter((r) => r.category === fun.id).length]).toEqual([false, 1])
    expect(after(h, archiveCategory(h, fun.id, false)).ledger.categories).toEqual(small.ledger.categories)
    expect(says(archiveCategory(small, fun.id, true))).toBe("Archived Fun. It's hidden from menus and the budget; past transactions keep it.")
  })
  it("merges one: what's filed under it, its plans and what's scheduled go along", () => {
    const spent = (h: Household, id: CategoryId) => budgetFor(h, today)(november).nodes.find((n) => n.category.id === id)!.spent
    const h = after(small, mergeCategory(small, groceries.id, fun.id))
    expect(says(mergeCategory(small, groceries.id, fun.id))).toBe("Merged Groceries into Fun: 2 items moved.")
    expect([spent(h, fun.id), planned(h, fun.id, november), called(h, "Groceries")]).toEqual([$(110), $(600), undefined])
    expect(after(small, mergeCategory(small, power.id, gifts.id)).scheduling.items[0]!.category).toBe(gifts.id)
    expect(says(mergeCategory(small, food.id, groceries.id))).toMatch(/^No: /)
  })
  it("says so when a plan that was typed goes under what bills plan", () => {
    const lost = "is planned from its bills, so the plan you typed ($600 a month) doesn't count any more, in past months either."
    expect(says(mergeCategory(small, groceries.id, power.id))).toBe(`Merged Groceries into Home › Utilities › Power: 2 items moved. Power ${lost}`)
    expect(says(mergeCategory(small, power.id, groceries.id))).toBe(`Merged Power into Food › Groceries: 1 item moved. Groceries ${lost}`)
    expect(says(mergeCategory(small, power.id, fun.id))).toBe("Merged Power into Fun: 1 item moved.")
  })
  it("keeps apart two that the app files something of its own under", () => {
    const [interest, tax] = [top("Interest", { role: "mortgageInterest" }), top("Property tax", { role: "propertyTax" })], h = homeWith({ accounts: [chequing], categories: [interest, tax, fun], items: [], entries: [] })
    expect(says(mergeCategory(h, interest.id, tax.id))).toBe("No: The app files something of its own under Interest and under Property tax, so they stay two.")
    expect(categoryView(h, interest.id, today)!.canMergeInto.map((c) => c.id)).toEqual([fun.id])
    expect(after(h, mergeCategory(h, interest.id, fun.id)).ledger.categories.find((c) => c.id === fun.id)?.role).toBe("mortgageInterest")
  })
  it("UB-49: one that's only on lines goes along with its spending, and can't be deleted", () => {
    const split = homeWith({
      accounts: [chequing], categories: [home, food, groceries, fun],
      entries: [paid(chequing, -100, "2026-12-04", groceries)].map((e) => (e.kind !== "recorded" ? e : { ...e, postings: [
        ...accountPostings(e), { to: "category", category: groceries.id, amount: $(60) }, { to: "category", category: home.id, amount: $(40) }
      ] }))
    })
    expect(says(deleteCategory(split, home.id))).toBe("No: Something is filed under it: merge or archive it instead.")
    const h = after(split, mergeCategory(split, home.id, fun.id)), spent = (id: CategoryId) => budgetFor(h, today)(december).nodes.find((n) => n.category.id === id)!.spent
    expect([spent(fun.id), spent(groceries.id)]).toEqual([$(40), $(60)])
  })
  it("what was put aside for one goes along, and one that money moved from stays", () => {
    const from = top("Car insurance", { isIrregular: true }), to = top("Home insurance", { isIrregular: true })
    const made = homeWith({ accounts: [chequing], categories: [from, to, fun], plans: [plan(from, 100, { since: "2026-10" }), plan(fun, 50)] })
    const h: Household = { ...made, budget: { ...made.budget, book: { closed: [], adjustments: [{ id: fresh().id() as never, action: fresh().id() as never, month: december, amount: $(-20), target: { kind: "plan", category: fun.id } }] } } }
    const before = potsOf(h, december, today).find((p) => p.category.id === from.id)!.balance
    expect(before).toBeGreaterThan(0)
    expect(potsOf(after(h, mergeCategory(h, from.id, to.id)), december, today).find((p) => p.category.id === to.id)!.balance).toBe(before)
    expect(says(deleteCategory(h, fun.id))).toBe("No: Money was moved to or from it on the Budget: merge or archive it instead.")
  })
  it("deletes only what nothing uses", () => {
    expect([food, gifts].map((c) => says(deleteCategory(small, c.id)))).toEqual(["No: Move or merge the categories inside it first.", "Deleted Gifts."])
    expect(after(small, deleteCategory(small, gifts.id)).budget.plans.some((p) => p.category === gifts.id)).toBe(false)
  })
})
