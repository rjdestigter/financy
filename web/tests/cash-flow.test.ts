import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { type CashFlow, type CashFlowChoices, cashFlow, noFilter, type PastFilter } from "../src/application/cash-flow.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type Account, balanceOn, type Entry } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { type CategoryId, Days, type RowId, type EntryId } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, ledger, monthly, row, transfer } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

const today = d("2026-12-10")
const [groceries, takeout] = ["Groceries", "Takeout"].map((name) => demo().ledger.categories.find((c) => c.name.startsWith(name))?.id) as [CategoryId, CategoryId | undefined]
const food = demo().ledger.categories.find((c) => c.name === "Food")!.id
const home = (accounts: ReadonlyArray<Account>, entries: ReadonlyArray<Entry> = [], items: ReadonlyArray<ScheduledItem> = []): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return { ...h, ledger: { ...ledger(accounts, entries), categories: h.ledger.categories }, scheduling: { items }, payroll: { ...h.payroll, others: [] }, budget: { plans: [] } }
}
const flow = (h: Household, account: Account | undefined, more: Partial<CashFlowChoices> = {}): CashFlow => cashFlow(h, {
  account: account?.id, filter: noFilter, showsTransfers: true, from: d("2026-11-10"), through: Days.addDays(today, 60), ...more
}, today)
const month = (f: CashFlow, name = "Dec 2026") => f.months.find((m) => m.name === name)!
const past = (f: CashFlow) => f.months.flatMap((m) => m.past).filter((r) => r.row !== undefined)
const filter = (more: Partial<PastFilter>): PastFilter => ({ ...noFilter, ...more })

const chequing = () => account("Chequing", 5000, "2026-11-01"), savings = () => account("Savings", 100, "2026-11-01", { kind: "savings" })
let n = 0
/** A receipt with parts under categories. */
const receipt = (a: Account, day: string, parts: ReadonlyArray<readonly [number, CategoryId | undefined]>, payee = "Superstore"): Entry => ({
  kind: "recorded", id: `R${n += 1}` as EntryId, day: d(day), payee, memo: "", isMove: false,
  postings: [
    { to: "account", account: a.id, amount: $(-parts.reduce((s, [x]) => s + x, 0)), row: `W${n}` as RowId, bank: { fingerprint: String(n) } },
    ...parts.map(([x, category]) => category ? { to: "category" as const, category, amount: $(x) } : { to: "unfiled" as const, amount: $(x) })
  ]
})

describe("one account", () => {
  it("a month at a time, past and future, with the balance after each", () => {
    const a = chequing(), h = home([a], [receipt(a, "2026-11-20", [[50, groceries]]), receipt(a, "2026-12-05", [[84.12, groceries]])], [bill("Rent", 1500, monthly(15), a)])
    const f = flow(h, a)
    expect(f.months.map((m) => [m.name, m.past.length, m.ahead.length])).toEqual([["Nov 2026", 1, 0], ["Dec 2026", 1, 1], ["Jan 2027", 0, 1]])
    expect([month(f).past[0]!.balance, f.balance, month(f).ahead[0]!.balance]).toEqual([$(4865.88), $(4865.88), $(3365.88)])
    expect([month(f, "Nov 2026").closing, month(f).closing, month(f, "Jan 2027").closing]).toEqual([$(4950), $(3365.88), $(1865.88)])
    expect(month(f).past[0]).toMatchObject({ detail: "Food › Groceries", isImported: true })
    expect(month(f).totals).toEqual({ moneyIn: 0, moneyOut: $(1584.12), net: $(-1584.12), count: 2 })
    expect(f.stats.map((s) => [s.label, s.value])).toEqual([
      ["Today", $(4865.88)], ["Coming in", 0], ["Going out", $(3000)], ["Lowest", $(1865.88)], ["In 60 days", $(1865.88)]
    ])
  })
  it("UA-38: a skipped payment stays in the list, out of its month's totals and what's going out", () => {
    const a = chequing(), hydro = bill("Hydro", 243.5, monthly(20), a), h = home([a], [], [bill("Rent", 3932.5, monthly(15), a), hydro])
    const skipped = Result.getOrThrow(change(h, { domain: "scheduling", command: { kind: "skipPayment", item: hydro.id, nominal: d("2026-12-20") } }))
    const before = flow(h, a), after = flow(skipped, a)
    expect([month(before).totals.moneyOut, month(after).totals.moneyOut]).toEqual([$(4176), $(3932.5)])
    const out = (f: CashFlow) => f.stats.find((s) => s.label === "Going out")!.value
    expect(out(before) - out(after)).toBe($(243.5))
    expect(month(after).ahead.find((r) => r.isSkipped)).toMatchObject({ name: "Hydro", detail: expect.stringMatching(/^Skipped/) as string, balance: undefined })
  })
  it("one split where a part has no category still needs one", () => {
    const a = chequing(), h = home([a], [receipt(a, "2026-12-04", [[5, groceries], [3, undefined]]), receipt(a, "2026-12-05", [[5, groceries], [3, food]])])
    expect(past(flow(h, a)).map((r) => [r.needsCategory, r.isWarning])).toEqual([[true, true], [false, false]])
  })
  it("says how much more there is further back", () => {
    const a = chequing(), h = home([a], ["2026-11-03", "2026-11-09", "2026-11-10"].map((day) => receipt(a, day, [[5, groceries]])))
    // What was there first isn't a transaction.
    expect(flow(h, a).older).toEqual({ count: 2, since: d("2026-11-03") })
    expect(flow(h, a, { from: d("2026-01-01") }).older).toBeUndefined()
  })
  it("a month closes with the account's balance, also with transfers or a filter leaving rows out", () => {
    const a = chequing(), b = savings(), h = home([a, b], [receipt(a, "2026-11-20", [[50, groceries]]), row(a, -500, "2026-11-28", undefined, b)])
    for (const more of [{}, { showsTransfers: false }]) expect(month(flow(h, a, more), "Nov 2026").closing).toBe($(4450))
    // A category picked for another account can still be seen, and cleared.
    expect(flow(h, b, { filter: filter({ category: groceries }) }).categories.map((c) => c.id)).toContain(groceries)
  })
  it("the balances past the sample household's look ahead still follow on", () => {
    const h = demo(), a = h.ledger.accounts[0]!
    const far = cashFlow(h, { account: a.id, filter: noFilter, showsTransfers: true, from: today, through: Days.addMonths(today, 60) }, today)
    expect(far.months.length).toBe(61)
    expect(far.stats.at(-1)).toMatchObject({ label: "In 5 years", note: "Dec 10, 2031", value: far.months.at(-1)!.closing })
  })
  it("UA-42: one that isn't from a statement says so; one that's low is marked, for cash only", () => {
    const a = account("Chequing", 5000, "2026-11-01", { lowBalanceAlert: $(4990) }), card = account("Visa", 0, "2026-11-01", { kind: "creditCard" })
    const h = home([a, card], [row(a, -20, "2026-12-01"), row(card, -20, "2026-12-01")])
    expect(past(flow(h, a))[0]).toMatchObject({ detail: "Needs a category · Added in Financy", isWarning: true, needsCategory: true, isLow: true })
    expect(past(flow(h, card))[0]!.isLow).toBe(false)
  })
})

describe("every account", () => {
  it("UA-39: a transfer is one row, and changes nothing", () => {
    const a = chequing(), b = savings(), h = home([a, b], [row(a, -300, "2026-12-03", undefined, b)], [transfer("Save", 50, monthly(20), a, b)])
    const f = flow(h, undefined)
    expect(past(f)).toMatchObject([{ amount: $(-300), accountName: "Chequing", detail: "Transfer to Savings · Added in Financy" }])
    expect(month(f).totals).toMatchObject({ net: 0, moneyOut: 0, count: 1 })
    expect([f.stats, month(f).ahead]).toEqual([[], []])
    expect(past(flow(h, undefined, { showsTransfers: false }))).toEqual([])
    expect(past(flow(h, b))).toMatchObject([{ amount: $(300), detail: "Transfer from Chequing · Added in Financy" }])
  })
})

describe("a filter", () => {
  it("UA-40: shows the part that fits, and says what of", () => {
    const a = chequing(), h = home([a], [receipt(a, "2026-12-05", [[150, groceries], [50, undefined]]), receipt(a, "2026-12-06", [[9, undefined]], "Café Noir")])
    const only = flow(h, a, { filter: filter({ category: groceries }) })
    expect(past(only)).toMatchObject([{ amount: $(-150), detail: expect.stringMatching(/^Part of \$200\.00/) as string }])
    expect(month(only)).toMatchObject({ isFiltered: true, totals: { moneyOut: $(150), count: 1 } })
    // Those inside a category are in it; what isn't filed is its own choice.
    expect(past(flow(h, a, { filter: filter({ category: food }) }))[0]!.amount).toBe($(-150))
    expect(past(flow(h, a, { filter: filter({ category: "none" }) })).map((r) => r.amount)).toEqual([$(-50), $(-9)])
    expect(past(flow(h, a, { filter: filter({ payee: " cafe NOIR" }) })).map((r) => r.name)).toEqual(["Café Noir"])
    expect(past(flow(h, a, { filter: filter({ direction: "in" }) }))).toEqual([])
    expect(only.categories.map((c) => c.name)).toEqual(["Food", "Food › Groceries"])
    expect(takeout).not.toBe(groceries)
  })
  it("UA-41: leaves what's coming whole, and says what's still to come", () => {
    const a = chequing(), h = home([a], [receipt(a, "2026-12-05", [[150, groceries]])], [bill("Rent", 1500, monthly(15), a)])
    const all = flow(h, a), narrowed = flow(h, a, { filter: filter({ payee: "nobody" }) })
    expect(narrowed.months.map((m) => m.ahead)).toEqual(all.months.filter((m) => m.ahead.length > 0).map((m) => m.ahead))
    expect(month(narrowed).toCome).toMatchObject({ moneyOut: $(1500) })
    expect([month(all).toCome, narrowed.balance]).toEqual([undefined, all.balance])
  })
  it("a loan's payment that's filed counts as money out once a filter is on, as in a budget", () => {
    const a = chequing(), car = account("Car", -900, "2026-11-01", { kind: "loan" })
    const h = home([a, car], [row(a, -150, "2026-12-03", undefined, car, { filedUnder: groceries })])
    expect(month(flow(h, a)).totals.moneyOut).toBe(0)
    expect(month(flow(h, a, { filter: filter({ direction: "out" }) })).totals.moneyOut).toBe($(150))
  })
})

it("FC-79: in every account of the sample household, what's listed adds up to its balances", () => {
  const h = demo()
  for (const a of h.ledger.accounts.filter((x) => x.kind !== "mortgage")) {
    const f = flow(h, a, { from: d("1900-01-01") }), rows = f.months.flatMap((m) => m.past)
    expect(rows.reduce((s, r) => s + r.amount, 0)).toBe(balanceOn(h.ledger, a.id, today))
    const coming = f.months.flatMap((m) => m.ahead).filter((r) => !r.isSkipped).reduce((s, r) => s + r.amount, 0)
    expect(balanceOn(h.ledger, a.id, today) + coming).toBe(f.stats.at(-1)!.value)
  }
})
