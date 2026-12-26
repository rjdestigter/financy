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
const daysOf = (h: Household, name: string) => view(h).ahead!.comingUp.filter((c) => c.item.name === name).map((c) => iso(c.item.day))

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
    const days = view().ahead!.comingUp.map((c) => c.item.day)
    expect(days.length).toBeGreaterThan(10)
    expect(days).toEqual(days.toSorted((a, b) => a - b))
    expect(days.every((d) => d >= today && d <= today + daysAhead)).toBe(true)
  })
  it("a pay from a job is taken to be the last one that came in, and says so", () => {
    const pays = view().ahead!.comingUp.filter((c) => c.item.name === "Prairie Ridge Engineering")
    const last = view().past.find((l) => l.kind === "row" && l.row.payee.toLowerCase().includes("prairie ridge"))!
    expect(pays.length).toBeGreaterThan(2)
    for (const p of pays) expect([p.amount, p.item.detail]).toEqual([last.amount, "Taken to be the same as your last pay"])
  })
  it("each line ahead carries the balance at the end of its day, and says what isn't counted", () => {
    const { ahead, balance } = view()
    const moved = ahead!.comingUp.reduce((n, c) => n + c.amount, 0)
    expect(ahead!.end).toBe(balance + moved)
    expect(ahead!.low!.balance).toBeLessThanOrEqual(ahead!.end)
    expect(ahead!.notCounted).toEqual(["transfers made as needed", "your budget's plan for day-to-day spending", "your retirement plan"])
  })
  it("a mortgage payment lowers what's owed by its principal", () => {
    const { ahead, balance } = accountView(household, household.mortgage!.accountID, today)!
    expect(balance + ahead!.comingUp.reduce((n, c) => n + c.amount, 0)).toBe(ahead!.end)
  })
  it("DM-68, OD-15: a payment sent out later moves once; the next stays; a skipped one is left out", () => {
    const usual = daysOf(household, "Enmax")
    expect(usual).toEqual(["2026-12-20", "2027-01-20"])
    const nominal = Days.fromIso("2026-12-20")!
    expect(daysOf(withItem((i) => ({ ...i, moved: [{ from: nominal, to: Days.fromIso("2026-12-23")! }] }), "Enmax"), "Enmax"))
      .toEqual(["2026-12-23", "2027-01-20"])
    expect(daysOf(withItem((i) => ({ ...i, skipped: [nominal] }), "Enmax"), "Enmax")).toEqual(["2027-01-20"])
  })
})
