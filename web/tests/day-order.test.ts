import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { type CashFlow, cashFlow, noFilter } from "../src/application/cash-flow.ts"
import { moveWithinDay } from "../src/application/day-order.ts"
import { importFile } from "../src/application/import-file.ts"
import { changeTransaction, openTransaction } from "../src/application/transactions.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type Account, type AccountPosting, balanceOn, type Entry, handle, Ledger, statement } from "../src/contexts/ledger/index.ts"
import { Schema } from "effect"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { Days, type Moment, type RowId } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, income, ledger, on, row } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

const today = d("2026-12-10"), day = "2026-12-10"
const home = (accounts: ReadonlyArray<Account>, entries: ReadonlyArray<Entry>, items: ReadonlyArray<ScheduledItem> = []): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return { ...h, ledger: ledger(accounts, entries), scheduling: { items }, payroll: { ...h.payroll, others: [] }, budget: { plans: [] } }
}
const chequing = () => account("Chequing", 1000, "2026-11-01"), savings = () => account("Savings", 100, "2026-11-01", { kind: "savings" })
let n = 0
const called = (e: Entry, payee: string): Entry => (e.kind === "recorded" ? { ...e, payee } : e)
const banked = (a: Account, dollars: number, name: string, when = day, to?: Account) => called(row(a, dollars, when, undefined, to, { bank: { fingerprint: `f${n += 1}` } }), name)
const typed = (a: Account, dollars: number, name: string, when = day, more: Partial<AccountPosting> = {}) => called(row(a, dollars, when, undefined, undefined, more), name)

const lines = (h: Household, a: Account) => statement(h.ledger, a.id).flatMap((l) => (l.kind === "row" ? [[l.row.payee, l.balance / 100] as const] : []))
const names = (h: Household, a: Account) => lines(h, a).map(([name]) => name)
const rowOf = (h: Household, a: Account, name: string): RowId => statement(h.ledger, a.id).flatMap((l) => (l.kind === "row" && l.row.payee === name ? [l.row.row] : []))[0]!
const move = (h: Household, a: Account, name: string, to: string | -1 | 1) => {
  const dealt = Result.getOrThrow(moveWithinDay(h, rowOf(h, a, name), typeof to === "string" ? rowOf(h, a, to) : to)!)
  return { says: dealt.says, h: Result.getOrThrow(change(h, dealt.command)) }
}

describe("the order within a day", () => {
  it("what no statement has shown comes after what one has, so the balances up to there are the bank's", () => {
    const a = chequing(), h = home([a], [typed(a, -500, "Rent"), banked(a, -20, "Grocer"), banked(a, -30, "Gas")])
    expect(lines(h, a)).toEqual([["Grocer", 980], ["Gas", 950], ["Rent", 450]])
  })
  it("one takes another's place, or trades it with its neighbour, and only that day's balances follow", () => {
    const a = chequing(), h = home([a], [banked(a, -1, "Before", "2026-12-09"), banked(a, -20, "Grocer"), banked(a, -30, "Gas"), banked(a, 100, "Pay")])
    const up = move(h, a, "Pay", "Grocer")
    expect(lines(up.h, a)).toEqual([["Before", 999], ["Pay", 1099], ["Grocer", 1079], ["Gas", 1049]])
    expect(up.says).toBe("Moved Pay before Grocer on Thu Dec 10.")
    const down = move(up.h, a, "Pay", 1)
    expect([names(down.h, a), down.says]).toEqual([["Before", "Grocer", "Pay", "Gas"], "Moved Pay after Grocer on Thu Dec 10."])
    expect(balanceOn(down.h.ledger, a.id, today)).toBe(balanceOn(h.ledger, a.id, today))
    // Not past the day's end, nor to another day.
    expect([moveWithinDay(h, rowOf(h, a, "Pay"), 1), moveWithinDay(h, rowOf(h, a, "Grocer"), -1), moveWithinDay(h, rowOf(h, a, "Grocer"), rowOf(h, a, "Before"))]).toEqual([undefined, undefined, undefined])
  })
  it("a move between accounts has its own place in each", () => {
    const a = chequing(), b = savings(), h = home([a, b], [banked(a, -50, "Save", day, b), banked(a, -20, "Grocer"), banked(b, 1, "Interest")])
    const after = move(h, a, "Save", 1).h
    expect(names(after, a)).toEqual(["Grocer", "Save"])
    expect(names(after, b)).toEqual(names(h, b))
  })
  it("what a statement brings in later goes before what's still not in one, and after what was put in order", () => {
    const a = chequing(), h = move(home([a], [banked(a, -20, "Grocer"), banked(a, -30, "Gas"), typed(a, -500, "Rent")]), a, "Gas", -1).h
    const later = { ...h, ledger: { ...h.ledger, entries: [...h.ledger.entries, banked(a, -7, "Coffee"), typed(a, -8, "Lunch")] } }
    expect(names(later, a)).toEqual(["Gas", "Grocer", "Coffee", "Rent", "Lunch"])
  })
  it("one keeps its place when it's edited, and not when its day changes", () => {
    const a = chequing(), h = move(home([a], [typed(a, -1, "Early", "2026-12-08"), typed(a, -20, "Grocer"), typed(a, -30, "Gas")]), a, "Gas", -1).h
    const edit = (more: object) => {
      const was = openTransaction(h, rowOf(h, a, "Gas"))!, fresh = { now: 1 as Moment, id: () => `00000000-0000-4000-9100-${String(n += 1).padStart(12, "0")}` }
      return Result.getOrThrow(change(h, Result.getOrThrow(changeTransaction(h, was, { ...was.typed, ...more }, today, fresh)).command))
    }
    expect(names(edit({ amount: $(31) }), a)).toEqual(["Early", "Gas", "Grocer"])
    expect(names(edit({ day: d("2026-12-08") }), a)).toEqual(["Early", "Gas", "Grocer"])
  })
  it("is kept in the file, and refused when the day has other rows by then", () => {
    const a = chequing(), h = move(home([a], [banked(a, -20, "Grocer"), banked(a, -30, "Gas")]), a, "Gas", -1).h
    expect(Schema.decodeUnknownSync(Ledger)(JSON.parse(JSON.stringify(Schema.encodeSync(Ledger)(h.ledger))))).toEqual(h.ledger)
    const gas = rowOf(h, a, "Gas"), order = (rows: ReadonlyArray<RowId>) => Result.isFailure(handle(h.ledger, { kind: "orderDay", account: a.id, day: today, rows }))
    expect([order([gas]), order([gas, gas]), order([rowOf(h, a, "Grocer"), gas])]).toEqual([true, true, false])
  })
})

describe("a statement that comes in", () => {
  const csv = (...rows: ReadonlyArray<string>) => ["Account,Date,Description,Amount", ...rows.map((r) => `Chequing 1234,${r}`)].join("\n")
  const bring = (h: Household, a: Account, text: string): Household => {
    const fresh = { now: 9 as Moment, id: () => `00000000-0000-4000-9200-${String(n += 1).padStart(12, "0")}` }
    const file = { name: "bank.csv", text }, read = importFile(h, { ...file, whose: new Map([["Chequing 1234", a.id]]) }, today, fresh)
    return Result.getOrThrow(change(h, Result.getOrThrow(read).command))
  }
  it("puts what was recorded already where the bank has it, and leaves what it hasn't shown last", () => {
    const a = chequing(), h = home([a], [typed(a, -500, "Rent"), banked(a, -5, "Coffee"), typed(a, -8, "Lunch")])
    const after = bring(h, a, csv("2026-12-09,MILK,-3.00", "2026-12-10,GROCER,-20.00", "2026-12-10,GAS,-30.00", "2026-12-10,RENT,-500.00"))
    expect(names(after, a)).toEqual(["MILK", "Coffee", "GROCER", "GAS", "RENT", "Lunch"])
  })
  it("keeps what someone put first, or last, where it is when the bank hasn't shown it", () => {
    const a = chequing(), start = home([a], [banked(a, -20, "Grocer"), typed(a, -30, "Gas"), typed(a, -500, "Rent")]), file = csv("2026-12-10,BAKER,-7.00", "2026-12-10,GAS,-30.00", "2026-12-11,MILK,-3.00")
    expect(names(bring(move(start, a, "Rent", "Grocer").h, a, file), a)).toEqual(["Rent", "Grocer", "BAKER", "GAS", "MILK"])
    expect(names(bring(move(start, a, "Gas", "Grocer").h, a, file), a)).toEqual(["Grocer", "BAKER", "GAS", "Rent", "MILK"])
  })
  it("leaves a day alone where nothing it brings was here", () => {
    const a = chequing(), h = move(home([a], [banked(a, -5, "Coffee"), typed(a, -8, "Lunch"), banked(a, -6, "Tea")]), a, "Lunch", -1).h
    expect(names(h, a)).toEqual(["Coffee", "Lunch", "Tea"])
    expect(names(bring(h, a, csv("2026-12-09,MILK,-3.00", "2026-12-10,GROCER,-20.00")), a)).toEqual(["MILK", "Coffee", "Lunch", "Tea", "GROCER"])
  })
})

describe("on the account's page", () => {
  const flow = (h: Household, a: Account, more: object = {}): CashFlow =>
    cashFlow(h, { account: a.id, filter: noFilter, showsTransfers: true, from: d("2026-11-10"), through: Days.addDays(today, 60), ...more }, today)
  const past = (f: CashFlow) => f.months.flatMap((m) => m.past).filter((r) => r.row !== undefined)

  it("rows say where they can go, for a day with more than one and nothing left out", () => {
    const a = chequing(), h = home([a], [banked(a, -1, "Alone", "2026-12-09"), banked(a, -20, "Grocer"), banked(a, -30, "Gas")])
    expect(past(flow(h, a)).map((r) => r.canMove)).toEqual([undefined, { up: false, down: true }, { up: true, down: false }])
    for (const more of [{ showsTransfers: false }, { filter: { ...noFilter, payee: "g" } }, { account: undefined }]) expect(past(flow(h, a, more)).every((r) => r.canMove === undefined)).toBe(true)
  })
  it("says the balance before what's due and not recorded, and goes on from there one by one", () => {
    const a = chequing(), h = home([a], [banked(a, -20, "Grocer")], [bill("Rent", 500, on(day), a), income("Pay", 200, on(day), a)]), f = flow(h, a)
    expect([f.beforeDue, f.balance]).toEqual([$(980), $(680)])
    const due = f.months.flatMap((m) => m.ahead).filter((r) => r.day === today), by = new Map(due.map((r) => [r.name, r.amount]))
    expect(due.map((r) => r.balance)).toEqual([$(980) + by.get(due[0]!.name)!, $(680)])
    expect(flow(home([a], [banked(a, -20, "Grocer")], [bill("Rent", 500, on("2026-12-11"), a)]), a).beforeDue).toBeUndefined()
  })
  it("adds up in the sample household, whatever is due", () => {
    const h = demo()
    for (const a of h.ledger.accounts) for (const t of [d("2026-12-07"), d("2026-12-15"), d("2027-01-01"), d("2027-01-02")]) {
      const f = cashFlow(h, { account: a.id, filter: noFilter, showsTransfers: true, from: t, through: Days.addDays(t, 60) }, t)
      const due = f.months.flatMap((m) => m.ahead).filter((r) => r.day <= t && !r.isSkipped)
      if (f.beforeDue === undefined) expect(due.every((r) => r.balance === f.balance)).toBe(true)
      else expect([due[0]!.balance, due.at(-1)!.balance]).toEqual([f.beforeDue + due[0]!.amount, f.balance])
    }
  })
})
