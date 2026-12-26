import { describe, expect, it } from "vitest"
import { accountGroups, accountView, daysAhead } from "../src/application/account-view.ts"
import type { Household } from "../src/contexts/household/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { Days, Money } from "../src/shared-kernel/index.ts"
import { demo } from "./support/fixtures.ts"

const today = Days.fromIso("2026-12-07")!
const iso = Days.toIso
const household = demo()
const chequing = household.ledger.accounts[0]!
const view = (h: Household = household) => accountView(h, chequing.id, today)!
const withItem = (change: (i: ScheduledItem) => ScheduledItem, name: string): Household => ({
  ...household,
  scheduling: { ...household.scheduling, items: household.scheduling.items.map((i) => (i.name === name ? change(i) : i)) }
})
const daysOf = (h: Household, name: string) => view(h).comingUp.filter((c) => c.payment.item.name === name).map((c) => iso(c.payment.day))

describe("what the window shows of an account", () => {
  it("groups accounts, with what's owed as a positive total", () => {
    expect(accountGroups(household, today).map((g) => [g.name, Money.compactMoney(g.total)])).toEqual([
      ["Cash", "$18.4k"], ["Investments", "$121.1k"], ["Home & assets", "$585k"], ["Credit cards owed", "$3.6k"], ["Loans owed", "$333k"]
    ])
  })
  it("every past line carries the balance after it, ending at today's", () => {
    const { balance, past } = view()
    expect(past[0]!.balance).toBe(balance)
    past.forEach((l, i) => expect(l.balance).toBe((past[i + 1]?.balance ?? 0) + l.amount))
    expect(past.at(-1)!.kind).toBe("opening")
  })
  it("lists only what's still to come, in order, in the days ahead", () => {
    const days = view().comingUp.map((c) => c.payment.day)
    expect(days.length).toBeGreaterThan(10)
    expect(days).toEqual(days.toSorted((a, b) => a - b))
    expect(days.every((d) => d >= today && d <= today + daysAhead)).toBe(true)
  })
  it("an item that stands for the mortgage's payment isn't listed as a payment of its own", () => {
    const [item] = household.scheduling.items
    const h = { ...household, mortgage: { ...household.mortgage!, paymentRuleID: item!.id } }
    expect([daysOf(household, item!.name).length > 0, daysOf(h, item!.name)]).toEqual([true, []])
  })
  it("a pay worked out from a job shows no made-up amount", () => {
    expect(view().comingUp.find((c) => c.payment.item.name === "Prairie Ridge Engineering")?.amount).toBe("fromPay")
  })
  it("DM-68, OD-15: a payment sent out later moves once; the next stays; a skipped one is left out", () => {
    const usual = daysOf(household, "Enmax")
    expect(usual).toEqual(["2026-12-20", "2027-01-20"])
    const nominal = Days.fromIso("2026-12-20")!
    expect(daysOf(withItem((i) => ({ ...i, moved: [{ from: nominal, to: Days.fromIso("2026-12-23")! }] }), "Enmax"), "Enmax"))
      .toEqual(["2026-12-23", "2027-01-20"])
    expect(daysOf(withItem((i) => ({ ...i, skipped: [nominal] }), "Enmax"), "Enmax")).toEqual(["2027-01-20"])
  })
  it("a payment moved in from further ahead is listed, for what it comes to on its own date", () => {
    const from = Days.fromIso("2027-03-20")!, to = Days.fromIso("2027-01-25")!
    const h = withItem((i) => ({
      ...i, moved: [{ from, to }],
      amount: { kind: "steps", steps: [{ from: today, amount: Money.cents(100) }, { from, amount: Money.cents(300) }] }
    }), "Enmax")
    expect(view(h).comingUp.filter((c) => c.payment.item.name === "Enmax").map((c) => [iso(c.payment.day), c.amount]))
      // It also rises 2.1% each January.
      .toEqual([["2026-12-20", -100], ["2027-01-20", -102], ["2027-01-25", -306]])
  })
})
