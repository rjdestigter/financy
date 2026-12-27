import { describe, expect, it } from "vitest"
import { groupsToday } from "../src/application/account-view.ts"
import { type AheadRow, cashFlow, noFilter, type PastRow } from "../src/application/cash-flow.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { balanceAt } from "../src/contexts/forecast/index.ts"
import { paysThrough } from "../src/application/pay/job-pays.ts"
import type { Household } from "../src/contexts/household/index.ts"
import { balancesOn } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { type AccountId, type Day, Days, Money } from "../src/shared-kernel/index.ts"
import { demo } from "./support/fixtures.ts"

const today = Days.fromIso("2026-12-07")!
const iso = Days.toIso
const household = demo()
const chequing = household.ledger.accounts[0]!
const daysAhead = 60
/** One account's list, with everything that happened. */
const accountView = (h: Household, account: AccountId, on: Day) => {
  const flow = cashFlow(h, { account, filter: noFilter, showsTransfers: true, from: Days.day(1900, 1, 1), through: Days.addDays(on, daysAhead) }, on)
  const past: ReadonlyArray<PastRow> = flow.months.flatMap((m) => m.past).toReversed(), comingUp: ReadonlyArray<AheadRow> = flow.months.flatMap((m) => m.ahead)
  return { flow, balance: flow.balance!, past, comingUp, end: flow.stats.at(-1)!.value }
}
const view = (h: Household = household) => accountView(h, chequing.id, today)
const withItem = (change: (i: ScheduledItem) => ScheduledItem, name: string): Household => ({
  ...household,
  scheduling: { ...household.scheduling, items: household.scheduling.items.map((i) => (i.name === name ? change(i) : i)) }
})
const daysOf = (h: Household, name: string) => view(h).comingUp.filter((c) => c.item.name === name).map((c) => iso(c.item.day))

describe("what the window shows of an account", () => {
  it("groups accounts, with what's owed as a positive total", () => {
    expect(groupsToday(household, today).map((g) => [g.name, Money.compactMoney(g.total)])).toEqual([
      ["Cash", "$18.4k"], ["Investments", "$121.1k"], ["Home & assets", "$585k"], ["Credit cards owed", "$3.6k"], ["Loans owed", "$333k"]
    ])
  })
  it("today's balance is the one what's coming up starts from, also after a card payment was moved", () => {
    const card = household.ledger.accounts.find((a) => a.name === "Cashback Mastercard")!
    for (let day = today; day < today + 45; day++) {
      const on = Days.addDays(day, 0), gym = household.scheduling.items.find((i) => i.name === "Gym membership")!
      const h: Household = {
        ...household,
        ledger: {
          ...household.ledger,
          accounts: household.ledger.accounts.map((a) => a.id !== card.id ? a : {
            ...a, movedPayments: [{ kind: "charge", item: gym.id, nominal: Days.fromIso("2026-12-15")!, to: on }]
          })
        }
      }
      const f = householdForecast(h, on, { through: Days.addDays(on, daysAhead) })
      for (const { account, balance } of groupsToday(h, on).flatMap((g) => g.accounts)) {
        expect(balance).toBe(balanceAt(f, account.id, on) ?? balance)
        expect(accountView(h, account.id, on).balance).toBe(balance)
      }
    }
  })
  it("every past line carries the balance after it, ending at today's", () => {
    const { balance, past } = view()
    expect(past[0]!.balance).toBe(balance)
    past.forEach((l, i) => expect(l.balance).toBe((past[i + 1]?.balance ?? 0) + l.amount))
    expect(past.at(-1)!.name).toBe("Opening balance")
  })
  it("lists only what's still to come, in order, in the days ahead", () => {
    const days = view().comingUp.map((c) => c.item.day)
    expect(days.length).toBeGreaterThan(10)
    expect(days).toEqual(days.toSorted((a, b) => a - b))
    expect(days.every((d) => d >= today && d <= today + daysAhead)).toBe(true)
  })
  it("a pay from a job is worked out, and what it puts in the RRSP arrives there with it (PT-38)", () => {
    const job = household.payroll.main!, name = "Prairie Ridge Engineering", rrsp = job.rrspAccountID!, through = Days.addDays(today, daysAhead)
    const pays = view().comingUp.filter((c) => c.item.name === name)
    expect(pays.map((p) => p.amount)).toEqual(paysThrough(household, job, through).filter((p) => p.working && p.pay.payDate <= through).map((p) => p.pay.net))
    const into = (h: Household) => accountView(h, rrsp, today).comingUp.filter((c) => c.item.name === "Payroll RRSP contribution")
    expect(into(household).map((c) => [c.item.day, c.amount, c.choices])).toEqual(pays.map((p, i) => [p.item.day, [31_666, 31_666, 32_458, 32_458][i], { canSkip: false }]))
    const skipped = withItem((i) => ({ ...i, skipped: [pays[0]!.item.nominal] }), name)
    expect(into(skipped).map((c) => c.item.day)).toEqual(pays.slice(1).map((p) => p.item.day))
    // Nowhere for it to go, so it's said.
    const { rrspAccountID: _, ...without } = job
    expect(view({ ...household, payroll: { main: without } }).flow.notCounted).toContain("RRSP contributions taken from your pay")
  })
  it("each line ahead carries the balance at the end of its day, and says what isn't counted", () => {
    const { balance, comingUp, end, flow } = view()
    const moved = comingUp.reduce((n, c) => n + c.amount, 0)
    expect(end).toBe(balance + moved)
    expect(flow.stats.find((x) => x.label === "Lowest")!.value).toBeLessThanOrEqual(end)
    expect(flow.notCounted).toEqual(["transfers made as needed", "your retirement plan"])
  })
  it("FC-06: what an account has today is one figure everywhere, with what's due today in it", () => {
    const day = Days.fromIso("2026-12-11")!!
    const chequing = household.ledger.accounts[0]!
    const { balance, comingUp } = accountView(household, chequing.id, day)
    const inSidebar = groupsToday(household, day).flatMap((g) => g.accounts).find((a) => a.account.id === chequing.id)!.balance
    const dueToday = comingUp.filter((c) => c.item.day === day)
    expect(dueToday.length).toBeGreaterThan(0)
    expect([inSidebar, ...dueToday.map((c) => c.balance)]).toEqual(Array(dueToday.length + 1).fill(balance))
    expect(balance).not.toBe(balancesOn(household.ledger, day).get(chequing.id))
  })
  it("a job with no gross pay yet is said, not left out without a word", () => {
    const h = { ...household, payroll: { main: { ...household.payroll.main!, salary: [], statements: [] } } }
    expect(accountView(h, household.ledger.accounts[0]!.id, today).flow.notCounted).toContain("pay from a job that has no gross pay yet")
  })
  it("an item that stands for the mortgage's payment isn't a payment of its own beside it", () => {
    const item = household.scheduling.items.find((i) => i.name === "Enmax")!
    const h = { ...household, mortgage: { ...household.mortgage!, paymentRuleID: item.id } }
    expect([daysOf(household, item.name).length > 0, daysOf(h, item.name)]).toEqual([true, []])
  })
  it("a mortgage payment lowers what's owed by its principal", () => {
    const { balance, comingUp, end } = accountView(household, household.mortgage!.accountID, today)
    expect(balance + comingUp.reduce((n, c) => n + c.amount, 0)).toBe(end)
  })
  it("DM-68, OD-15: a payment sent out later moves once; the next stays; a skipped one is listed, but not counted", () => {
    const usual = daysOf(household, "Enmax")
    expect(usual).toEqual(["2026-12-20", "2027-01-20"])
    const nominal = Days.fromIso("2026-12-20")!
    expect(daysOf(withItem((i) => ({ ...i, moved: [{ from: nominal, to: Days.fromIso("2026-12-23")! }] }), "Enmax"), "Enmax"))
      .toEqual(["2026-12-23", "2027-01-20"])
    const { comingUp } = accountView(withItem((i) => ({ ...i, skipped: [nominal] }), "Enmax"), household.ledger.accounts[0]!.id, today)
    const skipped = comingUp.findIndex((c) => c.isSkipped)
    expect(comingUp[skipped]!.item).toMatchObject({ name: "Enmax", nominal })
    expect(comingUp[skipped]!.balance).toBeUndefined()
    expect(comingUp[skipped + 1]!.balance).toBe(comingUp[skipped - 1]!.balance! + comingUp[skipped + 1]!.amount)
  })
  it("a payment moved in from further ahead is listed, for what it comes to on its own date", () => {
    const from = Days.fromIso("2027-03-20")!, to = Days.fromIso("2027-01-25")!
    // Its amounts are its own, not its bills'.
    const h = { ...withItem((i) => ({
      ...i, moved: [{ from, to }],
      amount: { kind: "steps", steps: [{ from: today, amount: Money.cents(100) }, { from, amount: Money.cents(300) }] }
    }), "Enmax"), billing: [] }
    expect(view(h).comingUp.filter((c) => c.item.name === "Enmax").map((c) => [iso(c.item.day), c.amount]))
      // It also rises 2.1% each January.
      .toEqual([["2026-12-20", -100], ["2027-01-20", -102], ["2027-01-25", -306]])
  })
})
