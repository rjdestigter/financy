import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { budgetGlance } from "../src/application/budget/glance.ts"
import { budgetFor } from "../src/application/budget/budget.ts"
import { closeWords, monthHeadline, unsortedIn } from "../src/application/budget/words.ts"
import { scheduleRegular } from "../src/application/regular-items.ts"
import { fileUnder } from "../src/application/review.ts"
import { likelyCategory } from "../src/application/setup/likely-category.ts"
import { filed, finish, type FoundItem, foundItems, lookedAt, turned } from "../src/application/setup/reviewing.ts"
import { itemsFiledWith } from "../src/application/what-follows.ts"
import { pace } from "../src/contexts/budgeting/index.ts"
import { change, type Household, type HouseholdCommand } from "../src/contexts/household/index.ts"
import { categoryPath, register } from "../src/contexts/ledger/index.ts"
import { type LineId, Money } from "../src/shared-kernel/index.ts"
import { draftWith, fresh, halfAYear, made, today } from "./support/setting-up.ts"

const home = () => made(draftWith(["chequing.qfx", halfAYear])).household
const pathsOf = (h: Household, found: ReadonlyArray<FoundItem>) => found.map((f) => f.item.category && categoryPath(h.ledger.categories)(f.item.category))
const called = (h: Household, name: string) => h.ledger.categories.find((c) => c.name === name)!.id
const itemsOf = (h: Household) => new Map(h.scheduling.items.map((i) => [i.name, i.category && h.ledger.categories.find((c) => c.id === i.category)?.name]))

/** As setup left it before it asked: every item scheduled, and none with a category. */
const withoutCategories = (): Household => {
  const h = home(), found = foundItems(h, []), none = found.reduce((so, f) => filed(h, so, so.find((x) => x.item.key === f.item.key)!, undefined), found)
  return finish(h, none, { fresh, today })
}

describe("what setup makes of what repeats", () => {
  it("pay, rent and power say what they're for, and the rest is asked", () => {
    const h = home()
    expect(pathsOf(h, foundItems(h, [])).toSorted()).toEqual(["Home › Rent", "Income › Salary", "Utilities", undefined])
  })
  it("only a name that tells gives a category", () => {
    const h = home(), { flow, schedule } = foundItems(h, []).find((f) => f.item.flow.kind === "income")!.item, out = foundItems(h, []).find((f) => f.item.flow.kind === "expense")!.item
    const monthly = out.schedule, guess = (name: string, its: Pick<FoundItem["item"], "flow" | "schedule">) => {
      const id = likelyCategory(h, { ...its, name, category: undefined })
      return h.ledger.categories.find((c) => c.id === id)?.name
    }
    expect(["Canada Post Payroll", "Acme Logistics", "E-Transfer Mom"].map((n) => guess(n, { flow, schedule }))).toEqual(["Salary", "Salary", "Other income"])
    expect(["Interest", "Acme Logistics", "Acme Salary"].map((n) => guess(n, { flow, schedule: monthly }))).toEqual(["Other income", "Other income", "Salary"])
    expect(["Powerhouse Gym", "Waterloo Brewing", "Enterprise Rent A Car", "Direct Energy", "Maple Rent"].map((n) => guess(n, out))).toEqual([undefined, undefined, undefined, "Utilities", "Rent"])
  })
  it("what's picked is kept when the household is worked out again, and turning one off leaves it", () => {
    const h = home(), found = foundItems(h, []), phone = found.find((f) => f.item.category === undefined)!
    const looked = lookedAt([], filed(h, found, phone, called(h, "Subscriptions"))), again = home(), then = foundItems(again, looked), its = then.find((f) => f.item.name === phone.item.name)!
    expect(its.item.category).toBe(called(again, "Subscriptions"))
    expect(foundItems(again, lookedAt(looked, turned(then, its, false))).find((f) => f.item.name === phone.item.name)).toMatchObject({ isOn: false, item: { category: called(again, "Subscriptions") } })
  })
  it("taking a guess away leaves it without one", () => {
    const h = home(), found = foundItems(h, []), rent = found.find((f) => f.item.category === called(h, "Rent"))!
    expect(foundItems(h, lookedAt([], filed(h, found, rent, undefined))).find((f) => f.item.key === rent.item.key)!.item.category).toBeUndefined()
  })
  it("the first budget has the pay that's expected, and isn't over", () => {
    const h = finish(home(), foundItems(home(), []), { fresh, today }), ready = finish(h, [], { fresh, today })
    expect(ready.scheduling.items.length).toBe(0)
    const one = home(), done = finish(one, foundItems(one, []), { fresh, today }), b = budgetFor(done, today)(today)
    expect([b.received, b.expected, b.unsortedExpected]).toEqual([248_012, 248_012, 0])
    expect(b.fixed).toBeGreaterThan(165_000)
    expect(monthHeadline(done, b, pace(b, today), today)).toMatchObject({ isOver: false, aside: "left" })
  })
})

describe("a month with money in that has no category", () => {
  it("doesn't call itself over when that money could be enough", () => {
    const h = withoutCategories(), b = budgetFor(h, today)(today), head = monthHeadline(h, b, pace(b, today), today)
    expect([...itemsOf(h).values()].every((c) => c === undefined)).toBe(true)
    expect(b.left).toBeLessThan(0)
    expect(head).toMatchObject({ amount: undefined, isOver: false, line: { isWarning: false } })
    expect(unsortedIn(h, b)).toMatchObject({ at: "import", text: "$2,480 that came in and $2,480 scheduled to come in have no category, so they aren't counted." })
    expect(budgetGlance(h, today)).toMatchObject({ isUnclear: true, line: { isWarning: false } })
    expect(closeWords(b).text).toBe("December is done, but $2,480 that came in and $2,480 scheduled to come in have no category, so they aren't counted. That could be enough, so how it went can't be told yet.")
  })
  it("is over when that money wouldn't cover it", () => {
    const h = withoutCategories(), b = { ...budgetFor(h, today)(today), unsortedReceived: Money.cents(100), unsortedExpected: Money.zero }
    expect(monthHeadline(h, b, pace(b, today), today)).toMatchObject({ isOver: true, aside: "over" })
    expect(unsortedIn(h, b)).toMatchObject({ at: "import", text: "$1 that came in has no category, so it isn't counted." })
    expect(unsortedIn(h, { ...b, unsortedReceived: Money.zero, unsortedExpected: Money.cents(100) })).toMatchObject({ at: "scheduled" })
  })
})

describe("filing what an item was paid with", () => {
  const filing = (h: Household, payee: RegExp, category: string) => {
    const row = register(h.ledger).findLast((r) => payee.test(r.payee) && r.posting.settles)!
    return Result.getOrThrow(change(h, Result.getOrThrow(fileUnder(h, row.row, called(h, category), fresh(), { learns: false })).command))
  }
  it("says what the item is for too", () => {
    const h = withoutCategories(), after = filing(h, /payroll/i, "Salary"), follows = itemsFiledWith(h, after, today)!
    expect(follows.says).toMatch(/^.+ on Scheduled is under Income › Salary now too\.$/)
    const then = Result.getOrThrow(change(after, follows.command)), b = budgetFor(then, today)(today)
    expect(b.expected).toBe(248_012)
    expect(itemsFiledWith(after, then, today)).toBeUndefined()
  })
  it("leaves one that has a category, or whose category was just taken away", () => {
    const h = withoutCategories(), after = filing(h, /payroll/i, "Salary"), had = Result.getOrThrow(change(after, itemsFiledWith(h, after, today)!.command))
    expect(itemsFiledWith(had, filing(had, /payroll/i, "Other income"), today)).toBeUndefined()
    expect(itemsFiledWith(had, after, today)).toBeUndefined()
  })
  it("isn't done by a category that's merged, or by a payment that's new", () => {
    const h = withoutCategories(), category = called(h, "Salary"), row = register(h.ledger).findLast((r) => /payroll/i.test(r.payee) && r.posting.settles)!
    const rest: Household = { ...h, ledger: { ...h.ledger, entries: h.ledger.entries.filter((e) => e.id !== row.entry) } }, after = filing(h, /payroll/i, "Salary")
    expect(itemsFiledWith(rest, after, today)).toBeUndefined()
    const merged = Result.getOrThrow(change(after, { domain: "ledger", command: { kind: "mergeCategory", category, into: called(h, "Other income") } }))
    expect(register(merged.ledger).find((r) => r.row === row.row)!.category).toBe(called(h, "Other income"))
    expect(itemsFiledWith(after, merged, today)).toBeUndefined()
  })
  it("is done by agreeing with where a rule put it, and not by merging what its lines are under", () => {
    const h = withoutCategories(), filedOnce = filing(h, /payroll/i, "Salary"), row = register(h.ledger).findLast((r) => /payroll/i.test(r.payee) && r.posting.settles)!, category = called(h, "Salary"), other = called(h, "Other income")
    const withPosting = (on: Household, of: (p: Extract<(typeof row)["posting"], object>) => object): Household => ({ ...on, ledger: { ...on.ledger, entries: on.ledger.entries.map((e) => (
      e.id === row.entry && e.kind === "recorded" ? { ...e, postings: e.postings.map((p) => (p.to === "account" && p.row === row.row ? { ...p, ...of(p) } as typeof p : p)) } : e)) } })
    const waiting = withPosting(filedOnce, () => ({ needsReview: true }))
    expect(itemsFiledWith(waiting, filedOnce, today)?.says).toMatch(/Income › Salary/)
    const split = Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "splitRow", row: row.row, lines: [category, other].map((c, i) => ({ amount: Money.cents(i === 0 ? 200_000 : 48_012), category: c, line: { id: fresh().id() as LineId, name: `Line ${i}` } })), category: undefined, note: undefined, isLookedAt: true } } as unknown as HouseholdCommand))
    expect(new Set(register(split.ledger).find((r) => r.row === row.row)!.parts.map((p) => p.category))).toEqual(new Set([category, other]))
    const merged = Result.getOrThrow(change(split, { domain: "ledger", command: { kind: "mergeCategory", category, into: other } }))
    expect(itemsFiledWith(split, merged, today)).toBeUndefined()
  })
  it("a payment onto a card isn't income that could be enough", () => {
    const h = withoutCategories(), card = { ...h.ledger.accounts[0]!, kind: "creditCard" as const }, on: Household = { ...h, ledger: { ...h.ledger, accounts: [card] } }, b = budgetFor(on, today)(today)
    expect([b.unsortedReceived, b.unsortedExpected]).toEqual([0, 0])
  })
  it("scheduling what was found with a category files what it was found in", () => {
    const h = home(), rent = foundItems(h, []).find((f) => f.item.category === called(h, "Rent"))!, done = Result.getOrThrow(change(h, scheduleRegular(h, rent.item, fresh()).command))
    expect(register(done.ledger).filter((r) => r.category === called(done, "Rent"))).toHaveLength(7)
  })
})
