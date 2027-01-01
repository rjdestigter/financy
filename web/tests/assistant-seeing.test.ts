import { describe, expect, it } from "vitest"
import { billersHere, estimateOf } from "../src/application/bills/history.ts"
import { budgetFor } from "../src/application/budget/budget.ts"
import { investmentReport } from "../src/application/investments/report.ts"
import { checkTrade, setTradeLimits, tradeChoices } from "../src/application/investments/trade-check.ts"
import { owedToday, payoffOf } from "../src/application/mortgage/payoff.ts"
import { comingPays } from "../src/application/pay/coming.ts"
import { period } from "../src/application/period.ts"
import { allMoney, planView } from "../src/application/retirement/plan-view.ts"
import { outByPayee, whereItWent } from "../src/application/where-it-went.ts"
import { monthWith } from "../src/contexts/budgeting/index.ts"
import { change, type Household, jobsOf } from "../src/contexts/household/index.ts"
import { type Account, type Category, type Entry, type RecordedEntry, register } from "../src/contexts/ledger/index.ts"
import type { CategoryId, Cents, Moment, ScheduledItemId } from "../src/shared-kernel/index.ts"
import { allowing, call, shown } from "./support/assistant.ts"
import { d, row } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"
import { Result } from "effect"

/* What an assistant is shown is what the screens show, and its parts add up. */

const today = d("2026-12-07"), h = allowing(demo(), { reading: true })
const dollars = (c: Cents | undefined): number | undefined => (c === undefined ? undefined : c / 100)
const cents = (all: ReadonlyArray<number>): number => all.reduce((sum, x) => sum + Math.round(x * 100), 0)

describe("balances and the calendar", () => {
  it("are Overview's and the Calendar's", () => {
    const told = shown(h, "get_balances"), now = period(h, today, today, today)
    expect(told).toMatchObject({ today: "2026-12-07", cashOnHand: dollars(now.cash.closing), netWorth: dollars(now.netWorth.closing) })
    expect(cents(told.accounts.map((a: { readonly balance: number }) => a.balance))).toBe(now.netWorth.closing)
  })
  it("add up over a week, account by account and day by day", () => {
    const week = shown(h, "get_calendar", { from: "2026-12-07", through: "2026-12-13" }), p = period(h, today, d("2026-12-13"), today)
    expect(week).toMatchObject({ moneyIn: dollars(p.moneyIn), moneyOut: dollars(p.moneyOut), when: "includes today" })
    expect(week.days).toHaveLength(7)
    expect(cents(week.days.map((x: { readonly moneyOut: number }) => x.moneyOut))).toBe(p.moneyOut)
    expect(cents(week.spending.map((x: { readonly amount: number }) => x.amount))).toBeLessThanOrEqual(p.moneyOut)
    for (const b of week.balances) expect(cents([b.start, b.change, -b.end])).toBe(0)
  })
  it("take 93 days at most, the first before the last", () => {
    expect(call(h, "get_calendar", { from: "2026-12-07", through: "2027-03-10" }).text).toBe("That's 94 days. Ask for 93 or fewer at a time.")
    expect(call(h, "get_calendar", { from: "2026-12-07", through: "2026-12-06" }).ok).toBe(false)
  })
})

describe("the budget and where it went", () => {
  it("has the month's figures, by category", () => {
    const told = shown(h, "get_budget", { month: "2026-12" }), b = budgetFor(h, today)(d("2026-12-01")), groceries = b.nodes.find((n) => n.category.name === "Groceries")!
    const food = told.categories.find((c: { readonly category: string }) => c.category === "Food"), its = food.inside.find((c: { readonly category: string }) => c.category === "Groceries")
    expect(its).toMatchObject({ budgeted: dollars(groceries.planned), spent: dollars(groceries.spent) })
  })
  it("shows what's under a category that comes to nothing", () => {
    const { accounts, categories, entries } = h.ledger, group = categories.find((c) => c.name === "Food")!, top = "gifts" as CategoryId
    const under = (dollars: number, id: string): { readonly category: Category; readonly entry: Entry } => {
      const category = id as CategoryId, { postings, ...e } = row(accounts[0]!, dollars, "2026-11-03") as RecordedEntry
      return { category: { id: category, name: id, kind: "inside", parent: top }, entry: { ...e, postings: postings.map((p) => (p.to === "unfiled" ? { to: "category", category, amount: p.amount } : p)) } }
    }
    const both = [under(-100, "Bought"), under(100, "Returned")], more = [{ ...group, id: top, name: "Gifts" }, ...both.map((b) => b.category)]
    const told = shown({ ...h, ledger: { ...h.ledger, categories: [...categories, ...more], entries: [...entries, ...both.map((b) => b.entry)] } }, "get_budget", { month: "2026-11" })
    expect(told.categories.find((c: { readonly category: string }) => c.category === "Gifts")).toMatchObject({ spent: 0, inside: [{ category: "Bought", spent: 100 }, { category: "Returned", spent: -100 }] })
  })
  it("tells where it went as the screen does, with the parts adding up to the whole", () => {
    const told = shown(h, "get_spending", { month: "2026-11", compareWith: "nothing" }), w = whereItWent(h, monthWith(d("2026-11-15")), undefined)
    expect(told).toMatchObject({ moneyIn: { amount: dollars(w.cameIn.now) }, moneyOut: { amount: dollars(w.wentOut.now) } })
    for (const by of [told.spendingByCategory, told.spendingByPayee]) expect(cents(by.map((r: { readonly amount: number }) => r.amount))).toBe(w.wentOut.now)
    expect(told.comparedWith).toBeUndefined()
  })
  it("lists the 50 largest payees and adds up the rest", () => {
    const told = shown(h, "get_spending", { from: "2025-01-01", through: "2026-12-07" }), all = outByPayee(h, whereItWent(h, { kind: "days", first: d("2025-01-01"), last: today }, undefined))
    expect(told.spendingByPayee).toHaveLength(Math.min(50, all.length))
    if (all.length > 50) expect(told.leftOut.payees).toMatchObject({ count: all.length - 50 })
    expect(cents([...told.spendingByPayee.map((r: { readonly amount: number }) => r.amount), told.leftOut?.payees?.amount ?? 0])).toBe(Math.round(told.moneyOut.amount * 100))
  })
  it("doesn't guess which of two accounts with one name is meant", () => {
    const [one, two] = h.ledger.accounts, alike: Household = { ...h, ledger: { ...h.ledger, accounts: h.ledger.accounts.map((a) => (a === two ? { ...a, name: one!.name } : a)) } }
    expect(call(alike, "get_spending", { account: one!.name }).text).toMatch(/^More than one account is called/)
  })
  it("shows one category's months, and refuses what makes no sense", () => {
    expect(shown(h, "get_spending", { category: "food > groceries" }).categoryByMonth).toMatchObject({ category: "Food › Groceries" })
    expect(shown(h, "get_spending", { category: "Food › Groceries" }).categoryByMonth.months).toHaveLength(12)
    expect(call(h, "get_spending", { month: "2026-11", year: 2026 }).text).toMatch(/only one of them/)
    expect(call(h, "get_spending", { year: 2026, compareWith: "yearEarlier" }).ok).toBe(false)
    expect(call(h, "get_spending", { month: "2027-01" }).text).toMatch(/^January 2027 hasn't come yet \(today is Dec 7, 2026\)/)
    expect(call(h, "get_spending", { category: "Salary" }).text).toMatch(/income category/)
    expect(call(h, "get_spending", { account: "Mattress" }).text).toMatch(/^No account is called “Mattress”\. The accounts: Everyday Chequing/)
  })
})

describe("the other screens", () => {
  it("shows the mortgage's own payoff and payments", () => {
    const told = shown(h, "get_mortgage"), payoff = payoffOf(h)!
    expect(told).toMatchObject({ owedToday: dollars(owedToday(h, payoff.mortgage, today)), payoff: { monthsEarly: 44, beforeRenewal: false } })
    expect(told.nextPayments).toHaveLength(12)
    for (const p of told.nextPayments) expect(cents([p.interest, p.principal, p.propertyTax ?? 0])).toBe(Math.round(p.payment * 100))
    expect(shown({ ...h, mortgage: undefined } as unknown as Household, "get_mortgage").mortgage).toBeNull()
  })
  it("shows the pays to come, each adding up", () => {
    const [job] = shown(h, "get_pay").jobs, coming = comingPays(h, jobsOf(h)[0]!, today)
    expect(job.nextPays.map((p: { readonly net: number }) => p.net)).toEqual(coming.slice(0, 10).map((c) => dollars(c.pay.net)))
    for (const p of job.nextPays) expect(cents([p.gross, -p.incomeTax, -p.pension, -p.ei, -p.other, -p.net])).toBe(0)
    expect(job.raises.nextInForecast.date).toBe("2027-01-15")
  })
  it("shows the plan with every set of returns", () => {
    const told = shown(h, "get_retirement"), view = planView(h, today, "expected")!
    expect(told.onTrack).toMatchObject({ lasts: view.runsOut === undefined, leftAtEnd: dollars(view.leftAtEnd) })
    expect(told.onTrack.otherRates.map((o: { readonly rates: string }) => o.rates)).toEqual(["conservative", "optimistic"])
    expect(told.years.map((y: { readonly allMoney: number }) => y.allMoney)).toEqual(view.years.map((y) => dollars(allMoney(y))))
  })
  it("shows the investments, and what they're made of", () => {
    const told = shown(h, "get_investments"), report = investmentReport(h, today, () => today)!
    expect(told.total.worth).toBe(dollars(report.whole!.value))
    expect(cents(told.holdings.mix.map((m: { readonly worth: number }) => m.worth))).toBe(report.holdings.total)
    expect(told.accounts[0].name).toBe("All accounts")
    expect(told.accounts.map((a: { readonly managementFeesAYearPercent?: number | null }) => a.managementFeesAYearPercent)).toEqual([undefined, 0, 0.48, null, 0])
    expect(told.yearlyCosts).toMatchObject({ atLeast: true, accounts: [{ in: "RRSP", percentAYear: null, insideFundsPercent: null, atLeast: true }, { in: "TFSA", managementFeesPercent: 0.48 }, { in: "Group RRSP" }], typed: [] })
    expect(told.stocksAndBonds).toMatchObject({ atLeast: true, bondsPercent: 0, accounts: [{ in: "RRSP", stocksPercent: 58, notTyped: ["VFV", "ZAG", "CASH"], guidelineGrowthPercent: null }, { in: "TFSA", stocksPercent: null }, { in: "Group RRSP" }] })
    expect(told.holdings.groupPlans).toMatchObject([{ in: "Group RRSP", worth: 27_056.79 }])
  })
  it("checks a trade as the Investments screen does, and changes nothing", () => {
    const home = Result.getOrThrow(change(h, Result.getOrThrow(setTradeLimits(h, { mostInOne: 0.05 })).command)), ask = { action: "buy", symbol: "shop", kind: "company", currency: "CAD", amount: 8000, paid_from: "everyday chequing" }
    const told = shown(home, "check_trade", ask), { account } = tradeChoices(home)!.accounts[0]!, from = home.ledger.accounts.find((a) => a.name === "Everyday Chequing")!
    const same = checkTrade(home, { way: "buy", thing: { symbol: "SHOP", kind: "company", currency: "CAD" }, amount: 800_000 as Cents, account, paidFrom: from.id }, today, () => today)!
    expect(told).toMatchObject({ answer: same.answer, idea: { symbol: "SHOP", account: "RRSP", paidFrom: "Everyday Chequing" }, limits: "At most 5% in one company" })
    expect(told.checks).toEqual(same.checks.map(({ says, stands, title }) => ({ stands, about: title, says })))
    expect(told.checks[0].stands).toBe("against")
    expect(call(home, "check_trade", ask).did).toBeUndefined()
    // What's held needs neither its kind nor its currency, and money is in the account unless it's said.
    expect(shown(home, "check_trade", { action: "sell", symbol: "VFV.TO", currency: "USD", amount: 400 }).idea).toMatchObject({ symbol: "VFV", kind: "fund", currency: "CAD" })
    expect(shown(home, "check_trade", { ...ask, paid_from: undefined }).idea.paidFrom).toBe("what's in RRSP already")
  })
  it("asks for what a trade can't be checked without, rather than guess", () => {
    const ask = { action: "buy", symbol: "SHOP", kind: "company", currency: "CAD", amount: 100 }, said = (more: object) => call(h, "check_trade", { ...ask, ...more })
    expect(said({ kind: undefined }).text).toContain("`kind`")
    expect(said({ currency: undefined }).text).toContain("`currency`")
    expect(said({ amount: 0 }).text).toContain("more than zero")
    expect(said({ account: "TFSA" }).text).toBe("They don't trade in an account called TFSA themselves. It can be RRSP.")
    expect(said({ paid_from: "Nowhere" }).text).toContain("Everyday Chequing")
    expect(said({ action: "sell" }).text).toBe("They don't hold SHOP in RRSP.")
    for (const more of [{ kind: undefined }, { amount: 0 }, { account: "TFSA" }]) expect(said(more).ok).toBe(false)
    const link = h.investments.wealthsimple!, t = { ...link.holdings![0]!, symbol: "T" }
    const two = { ...h, investments: { ...h.investments, wealthsimple: { ...link, holdings: [{ ...t, securityID: "a", name: "TELUS Corp" }, { ...t, securityID: "b", name: "AT&T Inc", currency: "USD" }] } } }
    expect(call(two, "check_trade", { action: "sell", symbol: "T", amount: 100 }).text).toContain("TELUS Corp (CAD) or AT&T Inc (USD)")
    const alike = { ...two, investments: { ...two.investments, wealthsimple: { ...link, holdings: two.investments.wealthsimple.holdings.map((x) => ({ ...x, currency: "CAD" })) } } }
    expect(call(alike, "check_trade", { action: "sell", symbol: "T", amount: 100 }).text).toContain("Say which by its `name`.")
    expect(call(alike, "check_trade", { ...ask, symbol: "T", currency: "USD" }).ok).toBe(false)
    expect(shown(alike, "check_trade", { action: "sell", symbol: "T", name: "AT&T", amount: 100 }).idea.name).toBe("AT&T Inc")
    // Only one of them is held, and the other is bought.
    const one = { ...two, investments: { ...two.investments, wealthsimple: { ...link, holdings: [{ ...t, securityType: "EQUITY", name: "AT&T Inc", currency: "USD" }] } } }, telus = { action: "buy", symbol: "T", kind: "company", currency: "CAD", amount: 100 }
    expect(call(one, "check_trade", telus).text).toContain("say which is meant by its `name`")
    expect(shown(one, "check_trade", { ...telus, name: "Telus" }).checks.map((c: { readonly says: string }) => c.says).join()).toContain("from 0.0%")
    expect(shown(one, "check_trade", { ...telus, name: "AT&T" }).checks.map((c: { readonly says: string }) => c.says).join()).not.toContain("from 0.0%")
    const unread = { ...h, investments: { ...h.investments, wealthsimple: { ...link, lastSync: 5 as Moment, holdingsAsOf: 1 as Moment } } }
    expect(call(unread, "check_trade", { action: "sell", symbol: "SHOP", amount: 100 }).text).toContain("sync Wealthsimple first")
    expect(shown(two, "check_trade", { action: "sell", symbol: "T", currency: "USD", amount: 100 }).idea.name).toBe("AT&T Inc")
  })
  it("sells what's held in that account, in the currency it's held in there", () => {
    const link = h.investments.wealthsimple!, rrsp = link.accounts.find((a) => a.name === "RRSP")!, open = { ...rrsp, id: "open", name: "Open", type: "SELF_DIRECTED_NON_REGISTERED" }, shop = { ...link.holdings![0]!, symbol: "SHOP", name: "Shopify Inc", securityType: "EQUITY" }
    const both = { ...h, investments: { ...h.investments, wealthsimple: { ...link, accounts: [rrsp, open], holdings: [{ ...shop, securityID: "cad" }, { ...shop, securityID: "usd", accountID: "open", currency: "USD" }] } } }
    const sold = (account: string) => shown(both, "check_trade", { action: "sell", symbol: "SHOP", amount: 100, account })
    expect([sold("RRSP").idea.currency, sold("Open").idea.currency]).toEqual(["CAD", "USD"])
    expect(sold("Open").checks.map((c: { readonly about: string }) => c.about)).toContain("Changing dollars")
    expect(call(both, "check_trade", { action: "buy", symbol: "SHOP", amount: 100, account: "RRSP" }).text).toContain("Say which by its `currency`.")
  })
  it("shows a biller's 13 newest bills and adds up the rest", () => {
    const told = shown(h, "get_bills", { biller: "enmax" }).billers[0], here = billersHere(h).find((b) => b.item.name === "Enmax")!
    expect(told.billsNewestFirst).toHaveLength(13)
    expect(told.leftOut.olderBills.count).toBe(told.bills - 13)
    expect(told.nextBillEstimate.total).toBe(dollars(estimateOf(h, here, today).total))
    for (const b of told.billsNewestFirst) expect(cents(b.lines.map((l: { readonly amount: number }) => l.amount))).toBe(Math.round(b.total * 100))
    expect(shown(h, "get_bills", { biller: "Enmax", through: "2025-06-30" }).billers[0].leftOut.newerBills.count).toBeGreaterThan(0)
    expect(call(h, "get_bills", { biller: "Netflix" }).text).toMatch(/^Netflix is scheduled but has no bill breakdown/)
    expect(call(h, "get_bills", { through: "2025-06-30" }).ok).toBe(false)
  })
  it("doesn't pass on an account number typed into a name", () => {
    const { item } = billersHere(h)[0]!, named = Result.getOrThrow(change(h, { domain: "scheduling", command: { kind: "editItem", item: item.id, today, edit: { name: "Enmax 4021-7788 90" } } }))
    for (const tool of ["get_bills", "get_finance_context"] as const) {
      const { text } = call(named, tool)
      expect(text).toContain("Enmax …")
      expect(text).not.toContain("7788")
    }
  })
  it("shows one transaction in full", () => {
    const row = register(h.ledger).findLast((r) => r.parts.filter((p) => p.line).length > 2)!, told = shown(h, "get_transaction", { id: row.row.toLowerCase() })
    expect(told).toMatchObject({ id: row.row, amount: dollars(row.amount), from: "statement", isTransfer: false })
    expect(cents([...told.lines.map((l: { readonly amount: number }) => l.amount), told.notCoveredByLines])).toBe(Math.abs(row.amount))
  })
})

describe("scheduling what repeats", () => {
  const paid = (payee: string, dollars: number, day: number): ReadonlyArray<Entry> => ["2026-08", "2026-09", "2026-10", "2026-11"].map((m) => ({ ...row(h.ledger.accounts[0]!, dollars, `${m}-${day}`) as RecordedEntry, payee }))
  const nothingYet: Household = { ...h, scheduling: { ...h.scheduling, items: [] }, ledger: { ...h.ledger, entries: [...h.ledger.entries, ...paid("Gym", -45, 11), ...paid("Magazine", -12, 17), ...paid("Storage", -80, 23)] } }
  it("schedules every one that was picked, and finds none of those again", () => {
    const { did, h: after, ok } = call(nothingYet, "schedule_regular_items", { everySureOne: true }), names = after.scheduling.items.map((i) => i.name)
    expect([ok, names.length > 1, did?.startsWith(`scheduled ${names.length} regular items`)]).toEqual([true, true, true])
    expect(call(after, "schedule_regular_items", { everySureOne: true }).ok).toBe(false)
  })
  it("doesn't schedule the same money twice, as income and as a transfer", () => {
    // Deposits from somewhere else first, and later moved from an account here.
    const from = h.ledger.accounts.find((a) => a.kind === "chequing")!, to = h.ledger.accounts.find((a) => a.kind === "savings")!, months = ["04", "05", "06", "07", "08", "09", "10", "11"]
    const on = (a: Account, dollars: number, payee: string) => (m: string): Entry => ({ ...row(a, dollars, `2026-${m}-11`) as RecordedEntry, payee })
    const entries = [...h.ledger.entries, ...months.map(on(to, 511, "Allowance")), ...months.slice(4).map(on(from, -511, "To savings"))]
    const { h: after, text } = call({ ...h, scheduling: { ...h.scheduling, items: [] }, ledger: { ...h.ledger, entries } }, "schedule_regular_items", { items: ["Allowance", "To savings"] })
    expect(after.scheduling.items.map((i) => i.name)).toEqual(["Allowance"])
    expect(text).toContain("Not scheduled, because one of those has its transactions already: To savings.")
  })
  it("schedules none when one of them is refused, and says which", () => {
    // Every other id that's handed out is taken already.
    const taken = { ...h.scheduling.items[0]!, name: "Something else", isActive: false }, items = Array.from({ length: 500 }, (_, n) => ({ ...taken, id: `00000000-0000-4000-8000-${String(2 * n + 2).padStart(12, "0")}` as ScheduledItemId }))
    const { h: after, ok, text } = call({ ...nothingYet, scheduling: { ...h.scheduling, items } }, "schedule_regular_items", { everySureOne: true })
    expect([ok, after.scheduling.items]).toEqual([false, items])
    expect(text).toMatch(/can't be scheduled, so nothing was: /)
  })
})
