import * as fc from "fast-check"
import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { markAsDone } from "../src/application/dealing.ts"
import { outlook } from "../src/application/household-forecast.ts"
import { lastDayAhead } from "../src/application/looking-ahead.ts"
import { overview } from "../src/application/overview.ts"
import { canStepOn, type Period, period, spanAround, stepped, titleOf, whereItIs } from "../src/application/period.ts"
import { recordTransaction } from "../src/application/transactions.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type Account, balanceOn } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { type AccountId, type CategoryId, type Day, Days, type EntryId, type Moment, Money, type RowId } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, ledger, monthly, on, row, transfer } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

let made = 0
const fresh = { now: 900_000_000 as Moment, id: () => `ABABABAB-0000-4000-8000-${String(++made).padStart(12, "0")}` }
const today = d("2026-12-07"), sunday = 7
const home = (accounts: ReadonlyArray<Account>, items: ReadonlyArray<ScheduledItem> = [], entries: Parameters<typeof ledger>[1] = []): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return { ...h, ledger: { ...ledger(accounts, entries), categories: h.ledger.categories }, scheduling: { items }, payroll: { ...h.payroll, others: [] }, budget: { plans: [] } }
}
const of = (p: Period, id: AccountId) => p.accounts.find((a) => a.account.id === id)!
/** Accounts whose opening balance and movements don't come to their closing one. */
const astray = (h: Household, p: Period) =>
  p.accounts.filter((a) => a.account.id !== h.mortgage?.accountID && a.opening !== undefined && a.closing !== undefined).flatMap(({ account, closing, opening }) => {
    const moved = Money.sum(p.movements.flatMap((m) => m.changes.filter((c) => c.account === account.id).map((c) => c.amount)))
    return Money.add(opening!, moved) === closing ? [] : [[account.name, Days.toIso(p.start), Days.toIso(p.end), opening, moved, closing]]
  })

describe("balances", () => {
  it("UA-44, FC-79: opening balance and movements come to the closing one, in any stretch of days", () => {
    const h = demo()
    return fc.assert(fc.property(fc.integer({ min: 0, max: 40 }), fc.integer({ min: -150, max: 500 }), fc.integer({ min: 0, max: 40 }), (later, from, long) => {
      const now = Days.addDays(today, later), start = Days.addDays(now, from)
      expect(astray(h, period(h, start, Days.addDays(start, long), now))).toEqual([])
    }), { numRuns: 60 })
  })
  it("a card's payment that only the paying account's balance has is told on its day, and the card owes less from then", () => {
    const a = account("Chequing", 3000, "2026-12-04")
    const card = account("Visa", -400, "2026-12-03", { kind: "creditCard", paidFrom: a.id, cardHabit: { kind: "statementInFull", statementDay: 1, dueDay: 4 } })
    const h = home([a, card]), p = period(h, d("2026-12-01"), d("2026-12-12"), today)
    expect(p.movements).toMatchObject([{ kind: "arrived", day: d("2026-12-04"), name: "Visa payment", detail: "Chequing → Visa · In Chequing's balance already", counted: [] }])
    expect(astray(h, p)).toEqual([])
    for (const [day, owed] of [["2026-12-03", -400], ["2026-12-04", 0], ["2026-12-06", 0], ["2026-12-07", 0]] as const) {
      const one = period(h, d(day), d(day), today)
      expect([of(one, card.id).closing, astray(h, one)]).toEqual([$(owed), []])
    }
  })
  it("add up for any household with cards, bills and transfers, whatever was known when", () => {
    const day = fc.integer({ min: -9, max: 9 }).map((n) => Days.toIso(Days.addDays(today, n)))
    return fc.assert(fc.property(day, day, day, day, day, fc.integer({ min: 1, max: 28 }), fc.oneof(fc.integer({ min: 1, max: 7 }), fc.integer({ min: 1, max: 28 })), day, fc.nat({ max: 12 }), (k1, k2, k3, due, typed, closes, pays, from, long) => {
      const a = account("Chequing", 3000, k1 < "2026-12-07" ? k1 : "2026-12-07"), b = account("Savings", 90, k2 < "2026-12-07" ? k2 : "2026-12-07", { kind: "savings" })
      const card = account("Visa", -400, k3 < "2026-12-07" ? k3 : "2026-12-07", { kind: "creditCard", paidFrom: a.id, cardHabit: { kind: "statementInFull", statementDay: closes, dueDay: pays } })
      const h = home([a, b, card], [bill("Phone", 60, on(due), card), transfer("Save", 25, on(due), a, b)], typed <= "2026-12-07" ? [row(card, -33, typed)] : [])
      expect(astray(h, period(h, d(from), Days.addDays(d(from), long), today))).toEqual([])
    }), { numRuns: 150 })
  })
  it("a balance set by hand is told where it was set", () => {
    const h = demo(), a = h.ledger.accounts[0]!
    const set = Result.getOrThrow(change(h, {
      domain: "ledger",
      command: { kind: "setKnownBalance", account: a.id, known: { amount: $(1000), day: d("2026-12-05"), setAt: 5 as Moment }, adjustment: fresh.id() as EntryId, today }
    }))
    const p = period(set, d("2026-11-29"), d("2026-12-05"), today)
    expect(astray(set, p)).toEqual([])
    expect(of(p, a.id).closing).toBe($(1000))
    expect(p.movements.filter((m) => m.kind === "corrected")).toMatchObject([{ day: d("2026-12-05"), counted: [] }])
  })
  it("a day with only a corrected balance has no money in or out, and no transfers either", () => {
    const a = account("Chequing", 3000, "2026-12-01"), b = account("Savings", 100, "2026-12-01", { kind: "savings" })
    const correcting = (h: Household) => Result.getOrThrow(change(h, {
      domain: "ledger",
      command: { kind: "setKnownBalance", account: a.id, known: { amount: $(1000), day: d("2026-12-05"), setAt: 5 as Moment }, adjustment: fresh.id() as EntryId, today }
    }))
    const on5 = (h: Household) => period(h, d("2026-12-05"), d("2026-12-05"), today).days[0]
    expect(on5(correcting(home([a, b])))).toMatchObject({ count: 1, isAllTransfers: false, moneyIn: 0, moneyOut: 0 })
    expect(on5(home([a, b], [], [row(a, -40, "2026-12-05", undefined, b)]))).toMatchObject({ count: 1, isAllTransfers: true, moneyIn: 0, moneyOut: 0 })
  })
  it("UA-45: before an account's history it isn't known, and neither are the totals it's in", () => {
    const a = account("Chequing", 3000, "2026-12-06"), other = account("Savings", 100, "2026-12-06", { kind: "savings" }), fund = account("Fund", 900, "2026-12-01", { kind: "investment" })
    const base = home([a, other, fund])
    const h = { ...base, ledger: { ...base.ledger, entries: base.ledger.entries.map((e) => (e.kind === "opening" && e.account !== other.id ? { ...e, day: d("2026-12-01") } : e)) } }
    const p = period(h, d("2026-11-20"), d("2026-11-20"), today)
    expect([of(p, a.id).closing, of(p, other.id).closing, p.cash.closing, p.netWorth.closing, p.days[0]!.cash]).toEqual([undefined, $(100), undefined, undefined, undefined])
    // What an investment is worth was about its first value.
    expect(of(p, fund.id)).toMatchObject({ closing: $(900), isApproximate: true })
    expect(of(period(h, today, today, today), fund.id).isApproximate).toBe(false)
  })
  it("the mortgage follows its schedule, and is what it was known to be before that", () => {
    const h = demo(), m = h.mortgage!, told = m.balanceDate
    const on = (day: Day) => of(period(h, day, day, today), m.accountID)
    expect(on(told)).toMatchObject({ closing: Money.negate(m.balance), isApproximate: false })
    expect(on(Days.addDays(told, -9))).toMatchObject({ closing: Money.negate(m.balance), isApproximate: true })
  })
  it("today's are the forecast's; past its end there are none", () => {
    const h = demo(), f = outlook(h, today), p = period(h, today, today, today)
    for (const a of h.ledger.accounts) expect(of(p, a.id).closing).toBe(f.daily.get(a.id)![0])
    expect(p.when).toBe("now")
    const last = lastDayAhead(h, today)
    expect(Days.toIso(last)).toBe("2046-12-07")
    const far = period(h, last, Days.addDays(last, 1), today)
    expect([far.forecastEnds, far.cash.closing, far.cash.opening !== undefined]).toEqual([last, undefined, true])
  })
  it("FC-94: a day in the usual forecast ends with what Overview's chart says", () => {
    const h = demo(), main = overview(h, today)!.account, f = outlook(h, today)
    for (const n of [1, 30, 200, 365]) {
      const day = Days.addDays(today, n)
      expect(of(period(h, day, day, today), main.id).closing).toBe(f.daily.get(main.id)![n])
    }
  })
})

describe("what moved", () => {
  it("UA-46: a transfer typed in is one row, and neither money in nor out", () => {
    const h = demo(), [a, b] = h.ledger.accounts.filter((x) => x.kind === "chequing" || x.kind === "savings") as [Account, Account]
    const before = period(h, today, today, today)
    const { command } = Result.getOrThrow(recordTransaction(h, { kind: "transfer", account: a.id, to: b.id, amount: $(500), day: today, payee: "To savings", memo: "" }, today, fresh))
    const p = period(Result.getOrThrow(change(h, command)), today, today, today)
    expect(p.movements.filter((m) => m.name === "To savings")).toMatchObject([{ account: a.id, amount: $(-500), isTransfer: true, detail: `${a.name} → ${b.name}` }])
    expect([p.moneyIn, p.moneyOut]).toEqual([before.moneyIn, before.moneyOut])
  })
  it("a transfer whose sides are on two days is told on each when only one is shown", () => {
    const a = account("Chequing", 3000, "2026-12-06"), b = account("Savings", 100, "2026-12-06", { kind: "savings" })
    const e = row(a, -200, "2026-12-01", undefined, b)
    const two = e.kind === "recorded" ? { ...e, postings: e.postings.map((p) => (p.to === "account" && p.account === b.id ? { ...p, day: d("2026-12-03") } : p)) } : e
    const h = home([a, b], [], [two]), at = (from: string, to: string) => period(h, d(from), d(to), today)
    expect(at("2026-12-01", "2026-12-04").movements).toHaveLength(1)
    expect(at("2026-12-01", "2026-12-04").days.map((x) => x.count)).toEqual([1, 0, 1, 0])
    expect(at("2026-12-03", "2026-12-03").movements).toMatchObject([{ account: b.id, amount: $(200), counted: [], detail: "Savings · Transfer" }])
    for (const p of [at("2026-12-01", "2026-12-02"), at("2026-12-03", "2026-12-04"), at("2026-11-30", "2026-12-05")]) expect(astray(h, p)).toEqual([])
  })
  it("one filed on both sides counts once, where it left", () => {
    const a = account("Chequing", 3000, "2026-12-06"), car = account("Car loan", -900, "2026-12-06", { kind: "loan" }), filedUnder = demo().ledger.categories[0]!.id
    const e = row(a, -300, "2026-12-01", undefined, car, { filedUnder })
    const two = e.kind === "recorded" ? { ...e, postings: e.postings.map((p) => (p.to === "account" && p.account === car.id ? { ...p, day: d("2026-12-03"), filedUnder } : p)) } : e
    const h = home([a, car], [], [two]), p = period(h, d("2026-12-01"), d("2026-12-03"), today), last = period(h, d("2026-12-03"), d("2026-12-03"), today)
    expect([p.moneyIn, p.moneyOut, last.moneyIn, last.moneyOut]).toEqual([0, $(300), 0, 0])
  })
  it("a card with money to spare doesn't lower what the others owe", () => {
    const cards = [account("Visa", -400, "2026-12-06", { kind: "creditCard" }), account("Amex", 50, "2026-12-06", { kind: "creditCard" })]
    expect(period(home(cards), today, today, today).groups).toMatchObject([{ name: "Credit cards owed", total: $(400) }])
  })
  it.each([["with", true], ["without", false]])("a mortgage's payment is money out, the same whether it's expected or went through, %s categories for its parts", (_, hasParts) => {
    const all = demo(), isPart = (role?: string) => role === "mortgageInterest" || role === "mortgagePrincipal" || role === "propertyTax"
    const h = hasParts ? all : { ...all, ledger: { ...all.ledger, categories: all.ledger.categories.map(({ role, ...c }) => (isPart(role) || role === undefined ? c : { ...c, role })) } }
    const due = outlook(h, today).items.find((i) => i.source.kind === "mortgagePayment")!, day = due.day
    const ahead = period(h, day, day, day), paid = Result.getOrThrow(change(h, Result.getOrThrow(markAsDone(h, due, day, fresh)).command))
    const after = period(paid, day, day, day)
    expect(after.movements.find((m) => m.name === due.name)).toMatchObject({ kind: "recorded", isTransfer: false })
    expect([after.moneyOut, after.spending]).toEqual([ahead.moneyOut, ahead.spending])
    expect(ahead.spending.find((s) => s.name === "Mortgage")!.amount).toBe(Money.negate(due.amount))
  })
  it("the filed parts of a mortgage's payment count without a category for all of it", () => {
    const all = demo(), h = { ...all, ledger: { ...all.ledger, categories: all.ledger.categories.map(({ role, ...c }) => (role === undefined || role === "mortgage" ? c : { ...c, role })) } }
    const due = outlook(h, today).items.find((i) => i.source.kind === "mortgagePayment")!, day = due.day
    const ahead = period(h, day, day, day), paid = Result.getOrThrow(change(h, Result.getOrThrow(markAsDone(h, due, day, fresh)).command))
    const after = period(paid, day, day, day)
    expect(ahead.movements.find((m) => m.name === due.name)).toMatchObject({ isTransfer: false })
    expect(ahead.moneyOut).toBeGreaterThan(0)
    expect([after.moneyOut, after.spending]).toEqual([ahead.moneyOut, ahead.spending])
  })
  it("the days add up to the whole, in a month past, now and ahead", () => {
    const h = demo()
    for (const day of ["2026-11-09", "2026-12-07", "2027-02-01"]) {
      const { end, start } = spanAround("month", d(day), sunday), p = period(h, start, end, today)
      expect(p.days.map((x) => x.day)).toEqual(Array.from({ length: Days.civil(end).day }, (_, i) => Days.addDays(start, i)))
      expect(Money.sum(p.days.map((x) => x.moneyIn))).toBe(p.moneyIn)
      expect(Money.sum(p.days.map((x) => x.moneyOut))).toBe(p.moneyOut)
      expect(p.days.at(-1)!.cash).toBe(p.cash.closing)
      const spent = Money.sum(p.spending.map((s) => s.amount))
      expect(spent).toBeGreaterThan(0)
      expect(spent).toBeLessThanOrEqual(p.moneyOut)
    }
  })
  it("a skipped one is listed and counts for nothing", () => {
    const a = account("Chequing", 3000, "2026-12-06"), h = home([a], [{ ...bill("Rent", 900, monthly(10), a), skipped: [d("2026-12-10")] }])
    const p = period(h, d("2026-12-10"), d("2026-12-10"), today)
    expect(p.movements).toMatchObject([{ kind: "skipped", name: "Rent" }])
    expect([p.moneyOut, p.days[0]!.count, p.spending]).toEqual([0, 0, []])
  })
  it("spending is by top category: refunds come off, and what's kept from a pay isn't spent", () => {
    const a = account("Chequing", 3000, "2026-12-06"), { categories } = demo().ledger
    const named = (n: string) => categories.find((c) => c.name === n)!.id as CategoryId
    const filed = (dollars: number, ...parts: ReadonlyArray<readonly [number, string]>) => ({
      kind: "recorded" as const, id: fresh.id() as EntryId, day: d("2026-12-02"), payee: "It", memo: "", isMove: false,
      postings: [{ to: "account" as const, account: a.id, amount: $(dollars), row: fresh.id() as RowId }, ...parts.map(([n, c]) => ({ to: "category" as const, category: named(c), amount: $(-n) }))]
    })
    const h = home([a], [], [filed(-80, [-80, "Groceries"]), filed(30, [30, "Groceries"]), filed(1500, [2000, "Salary"], [-500, "Income tax"]), row(a, -20, "2026-12-02")])
    const p = period(h, d("2026-12-02"), d("2026-12-02"), today)
    expect(p.spending.map((s) => [s.name, s.amount])).toEqual([["Food", $(50)], ["No category", $(20)]])
    expect([p.moneyIn, p.moneyOut]).toEqual([$(1530), $(100)])
  })
  it("a low account is told once, with its lowest day", () => {
    const a = account("Chequing", 700, "2026-12-06", { lowBalanceAlert: $(500) }), b = account("Savings", 5, "2026-12-06", { kind: "savings" })
    const p = period(home([a, b], [bill("Hydro", 300, on("2026-12-08"), a), bill("Gym", 50, on("2026-12-10"), a)]), d("2026-12-06"), d("2026-12-12"), today)
    expect(p.lows).toMatchObject([{ account: { name: "Chequing" }, day: d("2026-12-10"), balance: $(350) }])
    expect(p.days.map((x) => x.isLow)).toEqual([false, false, true, true, true, true, true])
  })
  it("one left out of the cash total is still said to run low", () => {
    const a = account("Chequing", 700, "2026-12-06"), b = account("Side", 40, "2026-12-06", { includeInCash: false, lowBalanceAlert: $(100) })
    const p = period(home([a, b]), today, today, today)
    expect([p.lows.map((l) => l.account.name), of(p, b.id).isLow, p.days[0]!.isLow, p.cash.closing]).toEqual([["Side"], true, true, $(700)])
  })
  it("a day something is due that nobody can pay is told, and what the forecast leaves out where there is one", () => {
    const fund = account("Fund", 200, "2026-12-06", { kind: "investment" }), h = home([fund], [bill("Roof", 900, on("2026-12-20"), fund)])
    const [due, week] = [period(h, d("2026-12-20"), d("2026-12-20"), today), period(h, d("2026-12-06"), d("2026-12-12"), today)]
    expect([due.movements, due.shortDays, week.shortDays]).toEqual([[], [d("2026-12-20")], []])
    const { payroll: { main, ...others }, ...h2 } = demo(), { rrspAccountID: _, ...loose } = main!, untold = { ...h2, payroll: { ...others, main: loose } }
    expect([period(untold, d("2026-12-07"), d("2026-12-09"), today).notCounted, period(untold, d("2026-12-01"), d("2026-12-02"), today).notCounted]).toEqual([["RRSP contributions taken from your pay"], []])
  })
  it("what was in an account that's gone counts nowhere", () => {
    const a = account("Chequing", 700, "2026-12-01"), gone = account("Gone", 40, "2026-12-01"), spent = row(gone, -20, "2026-12-05")
    const h = home([a], [], [spent])
    expect(h.ledger.accounts).toHaveLength(1)
    const p = period(h, d("2026-12-05"), d("2026-12-05"), today)
    expect([p.movements, p.moneyOut, p.spending]).toEqual([[], 0, []])
  })
  it("a late one says so, and sits on today", () => {
    const a = account("Chequing", 700, "2026-12-01"), b = account("Savings", 5, "2026-12-01", { kind: "savings" })
    const p = period(home([a, b], [bill("Hydro", 30, on("2026-12-03"), a), transfer("Save", 10, on("2026-12-07"), a, b)]), today, today, today)
    expect(p.movements.map((m) => m.detail)).toEqual(["Chequing · Expected Thu Dec 3, not in your statements yet", "Chequing → Savings"])
    expect(of(p, b.id).closing).toBe(balanceOn(home([a, b]).ledger, b.id, today) + $(10))
  })
})

describe("days, weeks and months", () => {
  it("weeks start on the day they do where you are", () => {
    expect(spanAround("week", d("2026-12-05"), 7)).toEqual({ start: d("2026-11-29"), end: d("2026-12-05") })
    expect(spanAround("week", d("2026-12-05"), 1).start).toBe(d("2026-11-30"))
    expect(spanAround("week", d("2026-11-29"), 7).start).toBe(d("2026-11-29"))
  })
  it("UA-47: forward stops at the last day, and back from past it is still one step", () => {
    const last = d("2046-12-07")
    expect(canStepOn("month", d("2046-12-01"), last, sunday)).toBe(false)
    expect(canStepOn("month", d("2046-11-30"), last, sunday)).toBe(true)
    expect(canStepOn("day", last, last, sunday)).toBe(false)
    expect(stepped("month", d("2046-11-30"), 1, last)).toBe(last)
    expect(stepped("day", d("2046-12-20"), -1, last)).toBe(d("2046-12-19"))
    expect(stepped("month", d("2026-12-31"), 1, last)).toBe(d("2027-01-31"))
  })
  it("says how far away it is, and what it rests on", () => {
    const say = (span: "day" | "week" | "month", day: string) => whereItIs(span, d(day), today, sunday, d("2046-12-07"))
    expect([
      say("day", "2026-12-07"), say("day", "2026-12-08"), say("day", "2026-12-06"), say("day", "2026-11-25"), say("day", "2026-12-28"),
      say("day", "2028-12-06"), say("day", "2036-12-07"), say("week", "2026-12-12"), say("week", "2026-12-13"), say("week", "2026-12-28"),
      say("month", "2027-01-31"), say("month", "2026-11-01"), say("month", "2027-04-01"), say("month", "2030-01-01"), say("day", "2046-12-08")
    ]).toEqual([
      "Today · what's happened so far, then what's still expected", "Tomorrow · forecast", "Yesterday · from your statements", "12 days ago · from your statements",
      "In 3 weeks · forecast", "In 2 years · forecast", "In 10 years · forecast", "This week · what's happened so far, then what's expected", "Next week · forecast",
      "In 3 weeks · forecast", "Next month · forecast", "Last month · from your statements", "In 4 months · forecast", "In 3 years · forecast", "In 20 years · past the forecast"
    ])
  })
  it("names it, with the year when it isn't this one", () => {
    const say = (span: "day" | "week" | "month", day: string) => titleOf(span, d(day), today, sunday)
    expect([say("day", "2026-12-07"), say("day", "2027-01-04"), say("week", "2026-12-07"), say("week", "2026-12-28"), say("week", "2026-11-30"), say("month", "2026-12-07")])
      .toEqual(["Monday, December 7", "Monday, January 4, 2027", "Dec 6 – 12", "Dec 27 – Jan 2, 2027", "Nov 29 – Dec 5", "December 2026"])
  })
})
