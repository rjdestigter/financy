import { Result } from "effect"
import { describe, expect, it } from "vitest"
import type { Dealt, NotDealt } from "../src/application/dealing.ts"
import {
  addItem, countItemIn, deleteItem, dontWriteItemAs, fileItem, type ItemChoices, type ItemRow, itemsHere, mergeItems, periodOf, renameItem, writeItemAs
} from "../src/application/items.ts"
import { receiptsAfter } from "../src/application/receipts.ts"
import { change, type Household, type HouseholdCommand } from "../src/contexts/household/index.ts"
import { register, unsound } from "../src/contexts/ledger/index.ts"
import { type CatalogueItem, itemSpending, unknownLines } from "../src/contexts/purchases/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type CatalogueItemId, type CategoryId, type EntryId, type LineId, type Moment, Money, type PartId, type RowId } from "../src/shared-kernel/index.ts"
import { $, account, d, ledger } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* The catalogue of what's bought: what things cost, and what isn't in it. */

let made = 0
const id = () => `ABCDEFAB-0000-4000-C000-${String(++made).padStart(12, "0")}`
const fresh = { now: 900_000_000 as Moment, id }, today = d("2026-12-07")
const visa = account("Visa", 0, "2026-01-01", { kind: "creditCard" })
const [food, groceries, takeout, house, supplies, fees, interest] = Array.from({ length: 7 }, () => id() as CategoryId) as [CategoryId, CategoryId, CategoryId, CategoryId, CategoryId, CategoryId, CategoryId]
const top = { isIncome: false, isIrregular: false, colorKey: "food" } as const

interface Line { readonly name?: string; readonly item?: CatalogueItemId; readonly category?: CategoryId; readonly bill?: boolean; readonly quantity?: number; readonly unit?: string }
type Paid = readonly [day: string, dollars: number, line?: Line]
const thing = (name: string, categoryID?: CategoryId, more: Partial<CatalogueItem> = {}): CatalogueItem =>
  ({ id: id() as CatalogueItemId, name, aliases: [], note: "", ...(categoryID && { categoryID }), ...more })

const home = (catalogue: ReadonlyArray<CatalogueItem> = []): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return {
    ...h, scheduling: { items: [] }, payroll: {}, billing: [], purchases: { catalogue }, importing: { links: [], payeeRules: [], history: [] },
    ledger: { ...ledger([visa]), categories: [
      { kind: "top", id: food, name: "Food", ...top }, { kind: "inside", id: groceries, name: "Groceries", parent: food }, { kind: "inside", id: takeout, name: "Takeout", parent: food },
      { kind: "top", id: house, name: "Home", ...top }, { kind: "inside", id: supplies, name: "Supplies", parent: house }, { kind: "top", id: fees, name: "Fees", ...top },
      { kind: "top", id: interest, name: "Interest", ...top, role: "interest" }
    ] }
  }
}
const sound = (h: Household): Household => {
  expect(unsound(h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(h))).household).toEqual(h)
  return h
}
/** With what follows from it, as in the app. */
const done = (h: Household, command: HouseholdCommand): Household => {
  const now = Result.getOrThrow(change(h, command)), after = receiptsAfter(now, fresh)
  return sound(after ? Result.getOrThrow(change(now, after.command)) : now)
}
const does = (h: Household, doing: Result.Result<Dealt, NotDealt>) => done(h, Result.getOrThrow(doing).command)
const whyNot = (doing: Result.Result<Dealt, NotDealt>) => (Result.isFailure(doing) ? doing.failure.message : undefined)

/** A payment in lines, a price below zero on a refund. */
const pay = (h: Household, day: string, lines: ReadonlyArray<readonly [dollars: number, line: Line]>, payee = "Corner store"): Household => {
  const amounts = lines.map(([dollars]) => $(-dollars))
  return done(h, { domain: "ledger", command: { kind: "recordEntry", adjustments: [id() as EntryId], entry: {
    kind: "recorded", id: id() as EntryId, day: d(day), payee, memo: "", isMove: false, postings: [
      { to: "account", account: visa.id, amount: Money.sum(amounts), row: id() as RowId, bank: { fingerprint: id() } },
      ...lines.map(([, { bill, category, item, name = "Thing", quantity, unit }], i) => ({
        ...(category ? { to: "category" as const, category } : { to: "unfiled" as const }), amount: Money.negate(amounts[i]!),
        line: { id: id() as LineId, name, ...(item && { item }), ...(bill && { billLine: id() as PartId }), ...(quantity && { quantity }), ...(unit && { unit }) }
      }))
    ]
  } } })
}
const household = (...all: ReadonlyArray<readonly [CatalogueItem, ReadonlyArray<Paid>]>): Household =>
  all.reduce((h, [item, paid]) => paid.reduce((so, [day, dollars, line]) => pay(so, day, [[dollars, { name: item.name, item: item.id, ...line }]]), h), home(all.map(([item]) => item)))

const everything: ItemChoices = { search: "", category: "all", order: "recent", period: { kind: "month", back: 0 } }
const here = (h: Household, some: Partial<ItemChoices> = {}) => itemsHere(h, { ...everything, ...some }, today)
const names = (h: Household, some: Partial<ItemChoices> = {}) => here(h, some).rows.map((r) => r.item.name)
const find = (h: Household, name: string, some: Partial<ItemChoices> = {}): ItemRow => here(h, some).rows.find((r) => r.item.name === name)!
const lines = (h: Household) => register(h.ledger).flatMap((r) => r.parts.map((p) => p.line))

/** Bread up 20%, milk down 30%, soap up 20% and bought later than bread, eggs the same price, a lamp bought once, a rug never. */
const sample = () => household(
  [thing("Bread", groceries), [["2026-10-03", 5], ["2026-12-02", 6]]],
  [thing("Milk", groceries, { aliases: ["KS MLK 2%"] }), [["2026-10-03", 10], ["2026-11-20", 7]]],
  [thing("Soap", supplies), [["2026-09-01", 10], ["2026-12-05", 12]]],
  [thing("Eggs", food), [["2026-12-01", 4.5], ["2026-12-04", 4.5]]],
  [thing("Lamp"), [["2026-12-06", 40]]],
  [thing("Rug", id() as CategoryId), []]
)

describe("what it cost", () => {
  it("IM-81, UB-31: what came back is taken off, and isn't a purchase", () => {
    const h = household([thing("Ceramic heater"), [["2026-12-01", 31.99], ["2026-12-03", -31.99]]])
    const { detail, spent } = find(h, "Ceramic heater", { order: "mostSpent" })
    expect([detail, spent]).toEqual(["No category · Bought 1× · Returned 1×", 0])
    expect(find(h, "Ceramic heater")).toMatchObject({ spent: 0, change: undefined, price: "$31.99", detail: "No category · Bought 1×, last Dec 1, 2026 at Corner store · Returned 1×" })
  })
  it("it counts in the period it came back in", () => {
    const h = household([thing("Heater"), [["2026-11-28", 80], ["2026-12-03", -80]]]), order = "mostSpent"
    expect(find(h, "Heater", { order }).spent).toBe($(-80))
    expect(find(h, "Heater", { order, period: { kind: "month", back: 1 } }).spent).toBe($(80))
    expect(find(h, "Heater", { order, period: { kind: "year", back: 0 } }).spent).toBe(0)
  })
  it("IM-82: written two ways, it's one thing, and its price moves", () => {
    const milk = thing("Milk 2% 4L", groceries, { aliases: ["KS MLK 2% 4L"], unit: "jug" })
    const h = pay(pay(home([milk]), "2026-11-20", [[12.98, { name: "MILK 2% 4L", quantity: 2, unit: "jug" }]]), "2026-12-05", [[6.79, { name: "ks mlk 2% 4l", quantity: 1 }]])
    const row = find(h, milk.name)
    expect([row.history.bought.length, row.price, row.change, row.spent]).toEqual([2, "$6.79/jug", { text: "+5%", isUp: true }, $(19.77)])
    expect(row.history.change).toBeCloseTo(0.0462, 4)
    // They had no category of their own: they get the item's.
    expect(register(h.ledger).flatMap((r) => r.parts.map((p) => p.category))).toEqual([groceries, groceries])
  })
  it("IM-83, UB-32: the items and what isn't in the catalogue come to the lines, without taxes, bills or parts of a payment", () => {
    const milk = thing("Milk"), bread = thing("Bread")
    let h = home([milk, bread])
    h = pay(h, "2026-12-02", [[6.99, { name: "Milk" }], [3.49, { name: "Bread" }], [30, { name: "Desk fan" }], [-1.5, { name: "SAVINGS" }], [2, { name: " " }], [1.5, { name: "GST" }], [0.5, { name: "Sales Tax" }]])
    h = pay(h, "2026-12-09", [[50, { name: "Usage", bill: true }], [100, { name: "Interest", category: interest }], [8, { name: "Bread", item: id() as CatalogueItemId }]])
    h = pay(h, "2026-11-02", [[6.99, { name: "Milk" }]])
    const s = itemSpending(h.ledger, h.purchases.catalogue!, d("2026-12-01"), d("2026-12-31"))
    expect([s.items.map((i) => [i.item.name, i.spent]), s.notInCatalogue, s.total]).toEqual([[["Milk", $(6.99)], ["Bread", $(3.49)]], $(38.5), $(48.98)])
    const months = Array.from({ length: 12 }, (_, back) => periodOf({ kind: "month", back }, d("2026-12-31"))).map((p) => itemSpending(h.ledger, h.purchases.catalogue!, p.from, p.through).total)
    expect(Money.sum(months)).toBe(itemSpending(h.ledger, h.purchases.catalogue!, d("2026-01-01"), d("2026-12-31")).total)
    const list = here(h, { order: "mostSpent" })
    expect(Money.sum([...list.rows.map((r) => r.spent!), list.notInCatalogue!])).toBe($(48.98))
    expect([list.says, here(h, { order: "mostSpent", search: "milk" }).notInCatalogue]).toEqual(["Most spent in December 2026 so far first · $48.98 in all", undefined])
  })
  it("a tax isn't bought, also when something in the catalogue is called that", () => {
    const gst = thing("GST"), h = pay(home([gst, thing("Milk")]), "2026-12-02", [[6.99, { name: "Milk" }], [0.35, { name: "GST", item: gst.id }]])
    expect(find(h, "GST").history).toMatchObject({ all: [], spent: 0 })
    expect(itemSpending(h.ledger, h.purchases.catalogue!, d("2026-12-01"), d("2026-12-31")).total).toBe($(6.99))
    expect(unknownLines(h.ledger)).toEqual([])
  })
  it("prices are compared for the same amount, and not at all between units that don't go together", () => {
    const flour = (...paid: ReadonlyArray<readonly [dollars: number, quantity: number | undefined, unit?: string]>) =>
      find(household([thing("Flour", undefined, { unit: "kg" }), paid.map(([dollars, quantity, unit], i) => [`2026-12-0${i + 1}`, dollars, { ...(quantity && { quantity }), ...(unit && { unit }) }] as const)]), "Flour").history
    expect(flour([5, 1], [5, 1000, "g"]).change).toBeCloseTo(0, 9)
    expect(flour([5, 1, "KG"], [3, 500, "g"]).change).toBeCloseTo(0.2, 9)
    expect(flour([5, 1], [6, 1, "bag"])).toMatchObject({ change: undefined, prices: { length: 1 }, bought: { length: 2 } })
    // How much of it there was isn't known.
    expect(flour([5, undefined], [6, 2])).toMatchObject({ change: undefined, prices: { length: 1 } })
    expect(flour([5, 1], [6, 1], [7, undefined])).toMatchObject({ change: undefined, prices: [], bought: { length: 3 } })
    expect(flour([2, 1, "bag"], [6, 1], [3, 1, "Bags"]).change).toBeCloseTo(0.5, 9)
  })
  it("lists only lines with a name that cost money to add, the latest first", () => {
    const h = pay(pay(home(), "2026-11-02", [[5, { name: "DESK FAN" }], [3, { name: "Apples", category: groceries }]]), "2026-12-02", [[6, { name: "Desk fan" }], [-1, { name: "Coupon" }], [2, { name: "--" }], [1, { name: "GST" }]])
    expect(unknownLines(h.ledger).map((u) => [u.name, u.count, u.total, u.category])).toEqual([["Desk fan", 2, $(11), undefined], ["Apples", 1, $(3), groceries]])
  })
})

describe("the list", () => {
  it("the last bought first, and never bought last", () => expect(names(sample())).toEqual(["Lamp", "Soap", "Eggs", "Bread", "Milk", "Rug"]))
  it("the most spent in the period first, and only what was bought in it", () => {
    expect(names(sample(), { order: "mostSpent" })).toEqual(["Lamp", "Soap", "Eggs", "Bread"])
    expect(names(household([thing("Cheese"), [["2026-12-02", 3]]], [thing("Apples"), [["2026-12-02", 3]]], [thing("Butter"), [["2026-12-02", 9]]]), { order: "mostSpent" })).toEqual(["Butter", "Apples", "Cheese"])
  })
  it("IM-84, UB-33: the biggest price change first, up or down, and bought once last", () => {
    expect(names(sample(), { order: "priceChange" })).toEqual(["Milk", "Soap", "Bread", "Eggs", "Lamp", "Rug"])
    const even = household([thing("Up"), [["2026-11-01", 10], ["2026-12-01", 11]]], [thing("Down"), [["2026-11-01", 10], ["2026-12-02", 9]]], [thing("Up cheap"), [["2026-11-01", 5], ["2026-12-03", 5.5]]])
    expect(names(even, { order: "priceChange" })).toEqual(["Up cheap", "Down", "Up"])
    const returned = household([thing("Heater"), [["2026-12-01", 80], ["2026-12-03", -40]]], [thing("Free sample"), [["2026-11-01", 0], ["2026-12-06", 5]]], [thing("Fan"), [["2026-11-01", 10], ["2026-11-02", 10.1]]])
    expect(names(returned, { order: "priceChange" })).toEqual(["Fan", "Free sample", "Heater"])
  })
  it("a category with those inside it, none, and one that's gone", () => {
    const h = sample()
    expect(names(h, { category: groceries })).toEqual(["Bread", "Milk"])
    expect(names(h, { category: food })).toEqual(["Eggs", "Bread", "Milk"])
    expect(names(h, { category: "none" })).toEqual(["Lamp", "Rug"])
    expect(here(h, { category: id() as CategoryId })).toMatchObject({ category: "all", clears: undefined, rows: { length: 6 } })
    expect(here(h).categories.map((c) => c.name)).toEqual(["All categories", "Food", "Food › Groceries", "Home › Supplies", "No category"])
    expect(here(h, { category: fees }).categories.map((c) => c.name)).toContain("Fees")
  })
  it("IM-85, UB-34: what's searched for and the category both have to fit", () => {
    const h = sample()
    expect(names(h, { search: "mlk", category: groceries })).toEqual(["Milk"])
    expect(names(h, { search: "MLK", category: house })).toEqual([])
    expect(names(h, { search: "a", order: "priceChange" })).toEqual(["Soap", "Bread", "Lamp"])
    expect(here(h, { search: " - " })).toMatchObject({ clears: undefined, rows: { length: 6 } })
    expect(here(h, { search: "bread", order: "mostSpent" }).says).toBe("Most spent in December 2026 so far first · $6.00 on these")
  })
  it("says why there's nothing, and what brings it back", () => {
    const h = sample(), why = (some: Partial<ItemChoices>) => {
      const { clears, says } = here(h, some)
      return [says, clears]
    }
    expect(why({ search: "pizza " })).toEqual(["Nothing matches “pizza”", "Clear the search"])
    expect(why({ search: "pizza", category: groceries })).toEqual(["Nothing under Food › Groceries matches “pizza”", "Clear the search and category"])
    expect(why({ category: takeout })).toEqual(["Nothing is under Food › Takeout", "Show all categories"])
    expect(why({ category: takeout, order: "mostSpent" })).toEqual(["Nothing you bought in December 2026 so far is under Food › Takeout", "Show all categories"])
    expect(why({ category: groceries, order: "mostSpent", period: { kind: "year", back: 3 } })).toEqual(["None of your items were bought in 2023", undefined])
    expect(here(home())).toMatchObject({ isEmpty: true, says: "Items are added from receipts, or by you", clears: undefined })
  })
})

describe("changing the catalogue", () => {
  it("adding one links the lines called that, and what's there already isn't added twice", () => {
    const h = pay(home(), "2026-12-02", [[4, { name: "RYE LOAF" }], [2, { name: "Usage", bill: true }]]), { doing, item } = addItem(h, " Rye loaf ", groceries, fresh)
    const now = does(h, doing!)
    expect(lines(now).map((l) => l?.item)).toEqual([item, undefined])
    expect(find(now, "Rye loaf").detail).toBe("Food › Groceries · Bought 1×, last Dec 2, 2026 at Corner store")
    expect(addItem(now, "rye-loaf", undefined, fresh)).toEqual({ item, doing: undefined })
    expect(Result.getOrThrow(addItem(now, " ", undefined, fresh).doing!).says).toBe("Added New item to the catalogue.")
  })
  it("what's on a move between accounts buys nothing", () => {
    const h = home(), now = done(h, { domain: "ledger", command: { kind: "recordEntry", adjustments: [id() as EntryId], entry: {
      kind: "recorded", id: id() as EntryId, day: d("2026-12-02"), payee: "To savings", memo: "", isMove: true, postings: [
        { to: "account", account: visa.id, amount: $(-5), row: id() as RowId }, { to: "transit", amount: $(5), line: { id: id() as LineId, name: "Gift card" } }
      ]
    } } })
    expect([unknownLines(now.ledger), here(now, { order: "mostSpent" }).notInCatalogue]).toEqual([[], undefined])
  })
  it("another way it's written links the lines that say so, and keeps them when it's taken away", () => {
    const bread = thing("Rye bread"), h = pay(home([bread]), "2026-12-02", [[4, { name: "RYE LOAF" }]]), now = does(h, writeItemAs(h, bread.id, "rye loaf"))
    expect(lines(now)[0]?.item).toBe(bread.id)
    const off = does(now, dontWriteItemAs(now, bread.id, "rye loaf"))
    expect([off.purchases.catalogue![0]!.aliases, lines(off)[0]?.item]).toEqual([[], bread.id])
  })
  it("a category given to one fills its lines that have none, and leaves the others", () => {
    const soap = thing("Dish soap"), h = pay(home([soap]), "2026-12-02", [[4, { name: "Dish soap", item: soap.id }], [5, { name: "Dish soap", item: soap.id, category: takeout }], [2, { name: "Card" }]])
    const now = does(h, fileItem(h, soap.id, supplies)), categories = (x: Household) => register(x.ledger)[0]!.parts.map((p) => p.category)
    expect(categories(now)).toEqual([supplies, takeout, undefined])
    expect(categories(does(now, fileItem(now, soap.id, groceries)))).toEqual([supplies, takeout, undefined])
  })
  it("a name another has is taken, also when it's one of the ways this one is written", () => {
    const almond = thing("Oat Hill Almond", undefined, { aliases: ["So Nice"] }), h = home([almond, thing("So Nice")])
    expect(whyNot(renameItem(h, almond.id, "So Nice"))).toBe("So Nice is already called that. Merge them if they're the same thing.")
  })
  it("a part of a pay or mortgage payment that says so on the payment isn't a thing to buy", () => {
    const h = done(home(), { domain: "ledger", command: { kind: "recordEntry", adjustments: [id() as EntryId], entry: {
      kind: "recorded", id: id() as EntryId, day: d("2026-12-02"), payee: "Lender", memo: "", isMove: false, postings: [
        { to: "account", account: visa.id, amount: $(-90), row: id() as RowId }, { to: "category", category: interest, amount: $(90), line: { id: id() as LineId, name: "December", followsPayment: true } }
      ]
    } } })
    expect([register(h.ledger)[0]!.parts[0]!.category, unknownLines(h.ledger), itemSpending(h.ledger, [], d("2026-12-01"), d("2026-12-31")).total]).toEqual([interest, [], 0])
  })
  it("a name or a spelling is one thing's only", () => {
    const h = sample(), [bread, milk] = h.purchases.catalogue!
    expect(whyNot(renameItem(h, bread!.id, "ks mlk 2%"))).toBe("Milk is already called that. Merge them if they're the same thing.")
    expect(whyNot(renameItem(h, bread!.id, " "))).toBe("Give it a name.")
    expect(whyNot(writeItemAs(h, bread!.id, "milk"))).toBe("That's Milk already. Merge them if they're the same thing.")
    expect(whyNot(writeItemAs(h, milk!.id, "MILK"))).toBe("It's already written that way.")
    const renamed = does(h, renameItem(h, milk!.id, "KS Mlk 2%"))
    expect(renamed.purchases.catalogue![1]).toMatchObject({ name: "KS Mlk 2%", aliases: [] })
  })
  it("its category and unit are given and taken away", () => {
    const bread = thing("Bread"), h = home([bread])
    const now = does(does(h, fileItem(h, bread.id, food)), countItemIn(does(h, fileItem(h, bread.id, food)), bread.id, " loaf "))
    expect(now.purchases.catalogue).toEqual([{ ...bread, categoryID: food, unit: "loaf" }])
    const bare = does(now, countItemIn(now, bread.id, ""))
    expect(does(bare, fileItem(bare, bread.id, undefined)).purchases.catalogue).toEqual([bread])
  })
  it("merging moves the lines, the name and the spellings, and deleting leaves the lines", () => {
    const h = sample(), [bread, milk] = h.purchases.catalogue!, merged = does(h, mergeItems(h, milk!.id, bread!.id))
    expect(merged.purchases.catalogue!.map((i) => [i.name, ...i.aliases])).toEqual([["Bread", "Milk", "KS MLK 2%"], ["Soap"], ["Eggs"], ["Lamp"], ["Rug"]])
    expect(find(merged, "Bread")).toMatchObject({ spent: $(28), history: { bought: { length: 4 } } })
    // What something else is called stays with that, so nothing's name means two things.
    const shared = home([thing("Almond", undefined, { aliases: ["So Nice", "Almnd"] }), thing("So Nice"), thing("Milk")]), [almond, soNice, dairy] = shared.purchases.catalogue!
    expect(does(shared, mergeItems(shared, almond!.id, dairy!.id)).purchases.catalogue!.map((i) => [i.name, ...i.aliases])).toEqual([[soNice!.name], ["Milk", "Almond", "Almnd"]])
    const less = does(merged, deleteItem(merged, bread!.id))
    expect([lines(less).filter((l) => l?.item === undefined).length, lines(less).length]).toEqual([4, lines(h).length])
    expect(unknownLines(less.ledger).map((u) => u.name)).toEqual(["Bread", "Milk"])
    expect(whyNot(mergeItems(less, bread!.id, milk!.id))).toBe("That item isn't in the catalogue any more.")
  })
  it("every one of the sample household's items adds up", () => {
    const h = demo(), all = here(h, { period: { kind: "year", back: 0 }, order: "mostSpent" })
    expect(all.rows.length).toBeGreaterThan(20)
    expect(all.says).toContain(Money.formatMoney(Money.sum([...all.rows.map((r) => r.spent!), all.notInCatalogue ?? Money.zero])))
  })
})
