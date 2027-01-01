import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { groupsToday, mainAccount } from "../src/application/account-view.ts"
import { markAllAsDone } from "../src/application/dealing.ts"
import { cashFlow, noFilter } from "../src/application/cash-flow.ts"
import { balanceLine, overview } from "../src/application/overview.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import type { Account } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { Days, type Moment } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, income, ledger, monthly, on, twiceMonthly } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

let made = 0
const fresh = { now: 900_000_000 as Moment, id: () => `EEEEEEEE-0000-4000-8000-${String(++made).padStart(12, "0")}` }
const today = "2026-12-07"
const home = (accounts: ReadonlyArray<Account>, items: ReadonlyArray<ScheduledItem>): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return { ...h, ledger: ledger(accounts), scheduling: { items }, payroll: { ...h.payroll, others: [] }, budget: { plans: [] } }
}
const see = (h: Household, day = today) => overview(h, d(day))!

describe("the headline", () => {
  const chequing = account("Chequing", 3000, "2026-12-06", { lowBalanceAlert: $(500) })
  it("says how the lowest compares with the alert, what brings it there, and what comes after", () => {
    const h = home([chequing], [
      bill("Rent", 1500, on("2026-12-18"), chequing), bill("Insurance", 210, on("2026-12-14"), chequing), bill("Hydro", 220, on("2026-12-22"), chequing),
      bill("Dentist", 260, on("2026-12-15"), chequing), bill("Loan", 230, on("2026-12-16"), chequing), bill("Loan", 230, on("2026-12-20"), chequing),
      bill("Gym", 45, on("2026-12-21"), chequing), income("Acme Payroll", 2000, on("2026-12-31"), chequing)
    ])
    const { low, why } = see(h).headline
    expect([low.day, low.balance]).toEqual([d("2026-12-22"), $(305)])
    // The insurance is more than a week before; only the three largest are named, in order.
    expect(why).toBe("That's $195 under your $500 alert. It reaches that after Dentist $260 on Tue Dec 15, two Loans totalling $460, and Rent $1,500 on Fri Dec 18, before Acme Payroll pays on Thu Dec 31.")
  })
  it("says nothing of why when it's lowest today, or without an alert and anything large", () => {
    const { lowBalanceAlert: _, ...plain } = chequing
    expect(see(home([plain], [bill("Gym", 45, on("2026-12-21"), plain)])).headline.why).toBe("")
    expect(see(home([chequing], [income("Pay", 45, on("2026-12-21"), chequing)])).headline).toMatchObject({ low: { day: d(today) }, why: "$2,500 above your $500 alert." })
  })
  it("answers for this month first, and then for the days after it", () => {
    const answers = (items: ReadonlyArray<ScheduledItem>, of = chequing) => { const { day, says } = see(home([of], items)).headline.answer; return [says, day] }
    const rent = (amount: number, day: string) => bill("Rent", amount, on(day), chequing), { lowBalanceAlert: _, ...plain } = chequing
    expect(answers([])).toEqual(["December stays above your $500 alert, and so do the days until Jan 21.", undefined])
    expect(answers([rent(2580, "2027-01-12")])).toEqual(["December stays above your $500 alert. Jan 12 dips to $420.", d("2027-01-12")])
    expect(answers([rent(2580, "2026-12-18")])).toEqual(["December dips under your $500 alert on Dec 18.", d("2026-12-18")])
    expect(answers([rent(2580, "2026-12-18"), rent(100, "2027-01-12")])).toEqual(["December dips under your $500 alert on Dec 18. Jan 12 is lower still.", d("2026-12-18")])
    expect(answers([rent(2580, "2026-12-07")])).toEqual(["It's under your $500 alert today already.", d("2026-12-07")])
    expect(answers([rent(2580, "2027-01-12")], plain)).toEqual(["December stays above $0, and so do the days until Jan 21.", undefined])
    expect(answers([rent(3100, "2027-01-12")], plain)).toEqual(["December stays above $0. Jan 12 dips to −$100.", d("2027-01-12")])
    // A few cents under it doesn't read as being at it.
    expect(answers([rent(2500.19, "2027-01-12")])[0]).toBe("December stays above your $500 alert. Jan 12 dips to $499.81.")
    expect(answers([rent(3000.19, "2027-01-12")], plain)[0]).toBe("December stays above $0. Jan 12 dips to −$0.19.")
  })
  it("warns of the first later day it ends below zero, past the days looked at", () => {
    const h = home([chequing], [bill("Rent", 700, monthly(1), chequing)])
    expect(see(h).headline).toMatchObject({ low: { balance: $(2300) }, belowZero: { day: d("2027-05-01"), withExtras: false } })
  })
})

describe("what to do today, and what's coming", () => {
  it("UA-35: of two payments of one item on one day, marking one leaves the other", () => {
    const a = account("Chequing", 3000, "2027-04-01"), h = home([a], [bill("Sitter", 160, twiceMonthly(30, "last"), a)]), day = "2027-04-30"
    const { due } = see(h, day)
    expect(due).toHaveLength(2)
    const one = Result.getOrThrow(change(h, Result.getOrThrow(markAllAsDone(h, [due[0]!.item], d(day), fresh)).command))
    expect(see(one, day).due).toHaveLength(1)
    const both = Result.getOrThrow(change(h, Result.getOrThrow(markAllAsDone(h, due.map((x) => x.item), d(day), fresh)).command))
    expect([see(both, day).due, see(both, day).balance]).toEqual([[], see(h, day).balance])
  })
  it("estimates and interest aren't to be confirmed; a card's charges aren't listed, but their estimates are", () => {
    const a = account("Chequing", 3000, "2026-12-06"), card = account("Visa", 0, "2026-12-06", { kind: "creditCard", paidFrom: a.id })
    const v = see(home([a, card], [
      bill("Fun", 50, on(today), a, { isEstimate: true }), bill("Netflix", 20, on("2026-12-09"), card),
      bill("Groceries", 90, on("2026-12-09"), card, { isEstimate: true }), bill("Rent", 900, on("2026-12-30"), a), bill("Hydro", 90, on("2026-12-21"), a)
    ]))
    expect(v.due).toEqual([])
    expect(v.comingUp.flatMap((x) => x.items.map((i) => [Days.toIso(x.day), i.item.name, i.accountName]))).toEqual([
      ["2026-12-07", "Fun", undefined], ["2026-12-09", "Groceries", "Visa"], ["2026-12-21", "Hydro", undefined]
    ])
  })
})

describe("the figures", () => {
  it("agree with the sidebar's, on every day", () => {
    const h = demo()
    for (let day = d(today); day < d(today) + 30; day++) {
      const on = Days.addDays(day, 0), v = overview(h, on)!
      const side = new Map(groupsToday(h, on).flatMap((g) => g.accounts.map((a) => [a.account.id, a.balance])))
      expect(v.balance).toBe(side.get(v.account.id))
      expect(balanceLine(h, v.account, on, 90).ahead[0]).toEqual({ day: on, balance: v.balance })
    }
  })
  it("are the same on a day however far ahead Cash flow looks", () => {
    const h = demo(), v = overview(h, d(today))!
    for (const m of [2, 60, 240]) {
      const f = cashFlow(h, { account: v.account.id, through: Days.addMonths(d(today), m), from: d(today), showsTransfers: true, filter: noFilter }, d(today))
      expect(f.months.find((x) => x.name === "Jan 2027")!.closing).toBe(balanceLine(h, v.account, d(today), 90).ahead.find((p) => p.day === d("2027-01-31"))!.balance)
    }
  })
  it("the chart's past is what the bank printed, joined to today", () => {
    const a = account("Chequing", 100, "2026-12-06"), h = home([a], [])
    expect(balanceLine(h, a, d(today), 90).past).toEqual([])
    expect(balanceLine(h, a, d(today), 90).ahead).toHaveLength(91)
  })
  it("follows the first chequing account, and there's nothing without one", () => {
    const savings = account("Savings", 100, "2026-12-06", { kind: "savings" })
    expect([mainAccount(home([savings], [])), overview(home([savings], []), d(today))]).toEqual([undefined, undefined])
  })
})
