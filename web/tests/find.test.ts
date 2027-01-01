import { describe, expect, it } from "vitest"
import { noFilter, type PastFilter, pastTotals } from "../src/application/cash-flow.ts"
import { find, foundWords, moneyWords } from "../src/application/find.ts"
import { litFirst, shortcuts } from "../src/application/shortcuts.ts"
import type { Household } from "../src/contexts/household/index.ts"
import { type Entry, postingFor, type RecordedEntry, type RowPart } from "../src/contexts/ledger/index.ts"
import type { CategoryId, EntryId, LineId, RowId } from "../src/shared-kernel/index.ts"
import { readSought } from "../src/ui/field-number.ts"
import { $, account, d, ledger, row } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

const visa = account("Rewards Visa", -100, "2026-12-01", { kind: "creditCard" }), chequing = account("Chequing", 100, "2026-12-01")
const food = demo().ledger.categories.find((c) => c.name === "Groceries")!.id as CategoryId
const gas = demo().ledger.categories.find((c) => c.name === "Gas & parking")!.id as CategoryId
const later = d("2026-12-31")
let n = 0
const paid = (day: string, dollars: number, payee: string, more: { readonly memo?: string; readonly parts?: ReadonlyArray<RowPart>; readonly bank?: string } = {}): Entry => {
  const amount = $(-dollars)
  return {
    kind: "recorded", id: `E${n += 1}` as EntryId, day: d(day), payee, memo: more.memo ?? "", isMove: false, postings: [
      { to: "account", account: visa.id, amount, row: `R${n}` as RowId, ...(more.bank ? { bank: { description: more.bank } } : {}) },
      ...(more.parts ?? [{ amount, category: food }]).map(postingFor)
    ]
  }
}
const home = (...entries: ReadonlyArray<Entry>): Household => {
  const h = demo()
  return { ...h, ledger: { ...ledger([visa, chequing], entries), categories: h.ledger.categories } }
}
const seek = (h: Household, typed: string) => find(h, readSought(typed), later).found
const names = (h: Household, typed: string) => seek(h, typed).map((f) => f.payee)

describe("finding a transaction", () => {
  const line = (name: string, dollars: number): RowPart => ({ amount: $(-dollars), category: food, line: { id: name as LineId, name } })
  it("UA-24: an amount finds a receipt by its line, and any payment of it", () => {
    const h = home(paid("2026-12-01", 60, "Superstore", { parts: [line("Olive oil", 42.17), line("Bread", 17.83)] }), paid("2026-12-02", 42.17, "Hardware"), paid("2026-12-03", 42.9, "Gas"))
    expect(seek(h, "42.17").map((f) => [f.payee, f.line?.name])).toEqual([["Hardware", undefined], ["Superstore", "Olive oil"]])
    expect(names(h, "42")).toEqual(["Gas", "Hardware", "Superstore"])
    expect(names(h, "$60 olive")).toEqual(["Superstore"])
    expect(names(h, "60.01")).toEqual([])
  })
  it("an accent or a sign by itself isn't in everything", () => {
    const h = home(paid("2026-12-01", 5, "Café"))
    for (const typed of ["^", "`", "\u0301"]) expect(names(h, typed)).toEqual([])
    const shops = home(paid("2026-12-01", 5, "がま"), paid("2026-12-02", 5, "Ǘber"), paid("2026-12-03", 5, "Καφές"), paid("2026-12-04", 5, "ΟΣΤΡΑΚΟ"))
    expect(["か", "が", "uber", "καφες", "ΟΣ", "ος"].map((typed) => names(shops, typed))).toEqual([[], ["がま"], ["Ǘber"], ["Καφές"], ["ΟΣΤΡΑΚΟ"], ["ΟΣΤΡΑΚΟ"]])
  })
  it("UA-25: capitals and accents don't matter, and every word has to be somewhere", () => {
    const h = home(paid("2026-12-01", 5, "Café Aurora", { memo: "with Sam", bank: "SQ *AURORA 0142" }))
    for (const typed of ["cafe", "CAFÉ sam", "sq *aurora", "aur 5.00", "$ cafe"]) expect(names(h, typed)).toEqual(["Café Aurora"])
    expect(names(h, "cafe zebra")).toEqual([])
    expect(names(h, "   ")).toEqual([])
  })
  it("UA-26: in every account, newest first, the one recorded last first within a day", () => {
    const h = home(paid("2026-12-01", 1, "A shop"), row(chequing, -1, "2026-12-03", undefined, visa), paid("2026-12-01", 1, "B shop"))
    expect(seek(h, "1").map((f) => [f.day, f.payee === "A shop" || f.payee === "B shop" ? f.payee : f.detail])).toEqual([
      [d("2026-12-03"), expect.stringContaining("Transfer")], [d("2026-12-03"), expect.stringContaining("Transfer")], [d("2026-12-01"), "B shop"], [d("2026-12-01"), "A shop"]
    ])
    expect(seek(h, "a shop")[0]!.detail).toBe("Rewards Visa · Food › Groceries")
  })
  it("lists 200 at most, and says so", () => {
    const h = home(...Array.from({ length: 230 }, () => paid("2026-12-01", 1, "Coffee")))
    const { found, tally } = find(h, readSought("coffee"), later)
    expect([tally.count, found.length, foundWords(tally), foundWords({ ...tally, count: 1, moneyOut: $(4) })]).toEqual([230, 200, "The newest 200 of 230 transactions. All of them: $230.00 out. Type more to narrow it down.", "1 transaction, $4.00 out, newest first"])
  })
  it("reads a number the way this computer writes it", () => {
    expect(readSought("2 100,50 loyer", "fr-CA")).toEqual([{ text: "2 100,50", amount: { exact: $(2100.5) } }, { text: "loyer" }])
    expect(readSought("1,250 $", "en-CA")).toEqual([{ text: "1,250", amount: { dollars: 1250 } }])
    expect(readSought("42,17 42.17 -$1,250.00 1.250", "de-DE").map((w) => w.amount)).toEqual([{ exact: $(42.17) }, { exact: $(42.17) }, { exact: $(1250) }, { dollars: 1250 }])
    expect(readSought("2 100", "en-CA").map((w) => w.text)).toEqual(["2", "100"])
  })

  const groceries = [
    paid("2026-11-03", 60, "Superstore", { parts: [line("Olive oil", 40), { amount: $(-20), category: gas }] }), paid("2026-11-20", 30, "Corner shop"),
    paid("2026-12-01", 10, "Corner shop"), paid("2025-11-09", 5, "Corner shop"), paid("2026-11-21", 42, "Pump", { parts: [{ amount: $(-42), category: gas }] })
  ]
  it("what something was for finds it, with only that part of a payment counted, as Cash flow's filter does", () => {
    const h = home(...groceries), { found, tally } = find(h, readSought("groceries"), later)
    expect(found.map((f) => [f.payee, f.amount, f.line?.amount])).toEqual([["Corner shop", $(-10), undefined], ["Corner shop", $(-30), undefined], ["Superstore", $(-60), $(-40)], ["Corner shop", $(-5), undefined]])
    expect(foundWords(tally)).toBe("4 transactions, $85.00 out, newest first")
    const { moneyOut } = pastTotals(h, { ...noFilter, category: food }, undefined, d("2026-12-31"))
    expect(moneyOut).toBe(tally.moneyOut)
    // A word of a category counts from its start: "ing" isn't "parking", and "roceries" is nothing.
    expect(names(h, "roceries")).toEqual([])
    // Its name in the note doesn't make it all of the payment.
    const noted = home(paid("2026-11-03", 60, "Superstore", { memo: "weekly groceries", parts: [line("Olive oil", 40), { amount: $(-20), category: gas }] }))
    expect(find(noted, readSought("groceries"), later)).toMatchObject({ tally: { moneyOut: $(40) }, found: [{ line: { amount: $(-40) } }] })
  })
  it("a category's whole name finds it, with the signs in it", () => {
    const h = home(...groceries)
    for (const typed of ["gas & parking", "Gas/parking", "gas parking"]) expect(names(h, typed)).toEqual(["Pump", "Superstore"])
    // Letters with a sign between them are a name of their own, such as a shop's, and not the start of two words.
    for (const typed of ["&", "gas & zebra", "'", "g&p", "f-g"]) expect(names(h, typed)).toEqual([])
  })
  it("a month is found however it's written, and alone or with other words", () => {
    const h = home(...groceries)
    for (const typed of ["nov 2026", "2026 November", "Nov. 2026", "2026-11"]) expect(names(h, typed)).toEqual(["Pump", "Corner shop", "Superstore"])
    expect(names(h, "groceries nov 2026")).toEqual(["Corner shop", "Superstore"])
    expect(names(h, "corner november")).toEqual(["Corner shop", "Corner shop"])
    expect(names(h, "corner 2025")).toEqual(["Corner shop"])
    // On the way to a name, or a name.
    expect(names(h, "nov")).toEqual([])
    expect(names(home(paid("2026-12-01", 5, "May Garden"), paid("2026-05-01", 5, "Corner shop")), "may")).toEqual(["May Garden"])
  })
  it("an account's name finds what's on it", () => {
    expect(names(home(...groceries), "rewards corner")).toEqual(["Corner shop", "Corner shop", "Corner shop"])
  })
  it("adds up as Cash flow does: what has happened, and a move as nothing", () => {
    const move = row(chequing, -50, "2026-11-10", undefined, visa) as RecordedEntry
    // The side it left says what it was for, as a loan's payment does.
    const loan: Entry = { ...move, payee: "Loan payment", postings: move.postings.map((p) => (p.to === "account" && p.amount < 0 ? { ...p, filedUnder: food } : p)) }, h = home(...groceries, loan, row(chequing, -900, "2026-11-12", undefined, visa), paid("2027-02-01", 99, "Corner shop"))
    const sums = (typed: string) => { const { moneyIn, moneyOut } = find(h, readSought(typed), later).tally; return [moneyIn, moneyOut] }
    const shown = (filter: PastFilter, during?: Parameters<typeof pastTotals>[2]) => { const { moneyIn, moneyOut } = pastTotals(h, filter, during, later); return [moneyIn, moneyOut] }
    expect(sums("groceries")).toEqual(shown({ ...noFilter, category: food }))
    expect(sums("nov 2026")).toEqual(shown(noFilter, { first: d("2026-11-01"), last: d("2026-11-30") }))
    expect(sums("corner")).toEqual(shown({ ...noFilter, payee: "corner" }))
    // So is one that's filed on both sides.
    const both: Entry = { ...row(chequing, -70, "2026-10-31", undefined, visa) as RecordedEntry, postings: (row(chequing, -70, "2026-10-31", undefined, visa) as RecordedEntry).postings.map((p) => (p.to === "account" ? { ...p, filedUnder: food, ...(p.amount > 0 ? { day: d("2026-11-01") } : {}) } : p)) }
    expect(find(home(both), readSought("groceries nov 2026"), later).tally).toMatchObject({ moneyIn: 0, moneyOut: 0 })
    // An account is where to look: nothing is filtered there.
    expect([sums("chequing nov 2026"), sums("chequing")]).toEqual([[0, 0], [0, 0]])
    expect(sums("loan")).toEqual(shown({ ...noFilter, payee: "loan" }))
    // A move that leaves in one month and arrives in the next is in the one it left.
    const across = { ...row(chequing, -900, "2026-10-31", undefined, visa) }
    expect(pastTotals(home(across), noFilter, { first: d("2026-11-01"), last: d("2026-11-30") }, later).count).toBe(0)
  })
  it("a year by itself is an amount, and a month nobody has may be a name", () => {
    const h = home(...groceries, paid("2026-10-01", 2026.5, "Roofer"), paid("2026-10-02", 2026, "May Flowers"))
    expect(names(h, "2026")).toEqual(["May Flowers", "Roofer"])
    expect(names(h, "may 2026")).toEqual(["May Flowers"])
  })
  it("an amount needs to be the amount, also beside a month", () => {
    expect(names(home(...groceries), "42 nov 2026")).toEqual(["Pump"])
  })
})

describe("somewhere to go, from what's typed", () => {
  const today = d("2026-12-07"), h = demo(), ways = (typed: string) => shortcuts(h, readSought(typed), today), ids = (typed: string) => ways(typed).map((w) => w.key.split(" ")[0])
  it("a category opens in Cash flow, with the same totals as its filter there", () => {
    const [first] = ways("groceries"), { moneyIn, moneyOut } = pastTotals(h, { ...noFilter, category: food }, undefined, today)
    expect(first).toMatchObject({ name: "Food › Groceries", to: { page: "cashFlow", account: "all", category: food } })
    expect(first!.detail).toBe(`Category · ${moneyWords({ moneyIn, moneyOut })}`)
    expect(ways("food").filter((w) => w.key.startsWith("category")).map((w) => w.name)).toEqual(["Food"])
  })
  it("a month opens in Cash flow and on the calendar, and one to come only there", () => {
    expect(ways("nov 2026").map((w) => w.to)).toEqual([
      { page: "cashFlow", account: "all", looking: { day: d("2026-11-01"), span: "month" } }, { page: "calendar", looking: { day: d("2026-11-01"), span: "month" } }
    ])
    expect(ids("mar 2027")).toEqual(["calendar"])
    expect(ways("groceries nov 2026")[0]).toMatchObject({ name: "Food › Groceries in Nov 2026", to: { category: food, looking: { day: d("2026-11-01") } } })
  })
  it("screens, settings, accounts and scheduled items, by the start of a word", () => {
    expect(ways("budg")[0]).toMatchObject({ name: "Budget", to: { page: "budget" } })
    expect(ways("low bal")[0]).toMatchObject({ to: { setting: "lowBalances" } })
    expect(ways("low-bal")[0]).toMatchObject({ to: { setting: "lowBalances" } })
    expect(ids("rewards")).toContain("account")
    expect([ways("where it's kept")[0]?.name, ways("where it’s kept")[0]?.name, ways("gas & parking")[0]?.name]).toEqual(["Where it's kept", "Where it's kept", expect.stringContaining("Gas & parking")])
    expect([ids("g&p"), ids("f-g"), ids("where-s"), ways("gas/park")[0]?.name]).toEqual([[], [], [], expect.stringContaining("Gas & parking")])
    expect([ids(""), ids("zebra"), ids("b")]).toEqual([[], [], []])
  })
  it("a transaction is lit before a scheduled item of its name", () => {
    const some = ways("netflix")
    expect(some.map((w) => w.isSecond)).toEqual(some.map(() => true))
    expect([litFirst(some, 3), litFirst(some, 0), litFirst(ways("groceries"), 3)]).toEqual([some.length, 0, 0])
  })
})
