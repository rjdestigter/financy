import { describe, expect, it } from "vitest"
import { groupsToday } from "../src/application/account-view.ts"
import { type AheadRow, cashFlow, noFilter, type PastRow } from "../src/application/cash-flow.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { balanceAt } from "../src/contexts/forecast/index.ts"
import type { Household } from "../src/contexts/household/index.ts"
import { accountPostings, balancesOn } from "../src/contexts/ledger/index.ts"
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
  it("a pay from a job is taken to be the last one that came in, and says so", () => {
    const pays = view().comingUp.filter((c) => c.item.name === "Prairie Ridge Engineering")
    const last = view().past.find((l) => l.name.toLowerCase().includes("prairie ridge"))!
    expect(pays.length).toBeGreaterThan(2)
    for (const p of pays) expect([p.amount, p.item.detail]).toEqual([last.amount, "Taken to be the same as your last pay"])
  })
  it("a bonus isn't taken for the last pay", () => {
    const { entries } = household.ledger
    const job = household.payroll.main!.ruleID!
    const paid = entries.findLast((e) => e.kind === "recorded" && e.postings.some((p) => p.to === "account" && p.settles?.item === job))!
    if (paid.kind !== "recorded") return
    const bonus = {
      ...paid, id: "B0" as typeof paid.id, day: today,
      postings: paid.postings.map((p) => ({
        ...p, amount: Money.cents(p.amount * 3), ...(p.to === "account" ? { row: "B1" as typeof p.row, settles: { item: job } } : {})
      }))
    }
    const pays = view({ ...household, ledger: { ...household.ledger, entries: [...entries, bonus] } })
      .comingUp.filter((c) => c.item.name === "Prairie Ridge Engineering").map((c) => c.amount)
    expect(pays).toEqual(view().comingUp.filter((c) => c.item.name === "Prairie Ridge Engineering").map((c) => c.amount))
  })
  it("each line ahead carries the balance at the end of its day, and says what isn't counted", () => {
    const { balance, comingUp, end, flow } = view()
    const moved = comingUp.reduce((n, c) => n + c.amount, 0)
    expect(end).toBe(balance + moved)
    expect(flow.stats.find((x) => x.label === "Lowest")!.value).toBeLessThanOrEqual(end)
    expect(flow.notCounted).toEqual([
      "transfers made as needed", "your budget's plan for day-to-day spending", "RRSP contributions taken from your pay",
      "your retirement plan"
    ])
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
  it("a job with no pay recorded yet is said, not left out without a word", () => {
    const job = household.payroll.main!.ruleID!
    const entries = household.ledger.entries.filter((e) => !(e.kind === "recorded" && accountPostings(e).some((p) => p.settles?.item === job)))
    const h = { ...household, ledger: { ...household.ledger, entries } }
    expect(accountView(h, household.ledger.accounts[0]!.id, today).flow.notCounted).toContain("pay from a job that has none recorded yet")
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
