import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { deleteScheduled, editScheduled, newItem, rescheduled, scheduledDetails, scheduledList } from "../src/application/scheduled.ts"
import type { Household } from "../src/contexts/household/index.ts"
import type { Account } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import type { Moment } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, income, ledger, monthly, on, transfer } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

const today = d("2026-12-07"), fresh = { now: 0 as Moment, id: () => "DDDDDDDD-0000-4000-8000-000000000001" }
const home = (accounts: ReadonlyArray<Account>, items: ReadonlyArray<ScheduledItem>): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return { ...h, ledger: { ...ledger(accounts), categories: h.ledger.categories }, scheduling: { items }, payroll: { others: [] } as unknown as Household["payroll"] }
}
const chequing = () => account("Chequing", 3000, "2026-12-06"), savings = () => account("Savings", 100, "2026-12-06", { kind: "savings" })
const between = (i: ScheduledItem, start: string, end?: string): ScheduledItem =>
  ({ ...i, schedule: { ...i.schedule, start: d(start), ...(end ? { end: { kind: "on", day: d(end) } } : {}) } })
const says = (doing: ReturnType<typeof editScheduled>) => Result.match(doing, { onFailure: (e) => `No: ${e.message}`, onSuccess: (x) => x.says })

describe("the list", () => {
  it("UA-51: a month counts what's still running, not a job that ended or what starts years from now", () => {
    const a = chequing()
    const h = home([a], [
      income("Old job", 4000, monthly(1), a), income("New job", 5000, monthly(1), a), bill("Rent", 1500, monthly(1), a), bill("Later", 900, monthly(1), a)
    ].map((i) => i.name === "Old job" ? between(i, "2025-01-01", "2026-11-30") : i.name === "Later" ? between(i, "2049-05-01") : i))
    const list = scheduledList(h, today)
    expect([list.inEachMonth, list.outEachMonth, list.hasMortgage]).toEqual([$(5000), $(1500), false])
    expect(list.groups[0]!.rows.map((r) => r.summary)).toEqual([expect.stringMatching(/^To Nov 2026 · /), expect.stringMatching(/^Monthly/)])
    expect(list.groups[1]!.rows[1]!.summary).toMatch(/^From May 2049 · /)
  })
  it("in groups, with one-time ones by date and what a transfer moves", () => {
    const a = chequing(), b = savings()
    const h = home([a, b], [
      bill("Trip", 800, on("2027-03-01"), a), bill("Fridge", 1200, on("2027-01-09"), a), transfer("Save", 200, monthly(16), a, b),
      { ...transfer("Close it", 0, on("2027-02-01"), b, a), sizing: "wholeBalance" }, { ...bill("Food", 500, monthly(5), a), isEstimate: true }
    ])
    expect(scheduledList(h, today).groups.map((g) => [g.name, ...g.rows.map((r) => [r.item.name, r.amount])])).toEqual([
      ["Transfers between your accounts", ["Save", $(-200)]], ["Spending estimates", ["Food", $(-500)]],
      ["One-time", ["Fridge", $(-1200)], ["Close it", "Everything in it"], ["Trip", $(-800)]]
    ])
    expect(scheduledList(h, today).groups[0]!.rows[0]!.summary).toMatch(/to Savings/)
  })
})

describe("one item", () => {
  it("is added empty, and a transfer needs somewhere to go", () => {
    const a = chequing(), h = home([a], []), kind = { isOnce: false, isTransfer: false }
    expect(Result.getOrThrow(newItem(h, kind, a.id, today, fresh)).command).toMatchObject({ command: { item: { amount: { amount: 0 }, schedule: { start: today } } } })
    const refused = newItem(h, { ...kind, isTransfer: true }, a.id, today, fresh)
    expect(Result.isFailure(refused) && refused.failure.message).toBe("A transfer needs a second account to go to.")
  })
  it("says what a change did, and refuses one that's gone", () => {
    const a = chequing(), rent = bill("Rent", 1500, monthly(1), a), h = home([a], [rent])
    expect(says(editScheduled(h, rent.id, { isActive: false }, today))).toBe("Paused “Rent”. It isn't part of the forecast.")
    expect(says(editScheduled(h, rent.id, { name: "Home" }, today))).toBe("Renamed “Rent” to “Home”.")
    expect(says(deleteScheduled(h, [rent.id]))).toBe("Deleted “Rent”.")
    expect(says(rescheduled(home([a], []), rent.id, rent.schedule, today))).toMatch(/^No: /)
  })
  it("shows its next six dates, and what's locked in", () => {
    const a = chequing(), locked = account("LIRA", 5000, "2026-12-06", { kind: "investment", shelter: "lira" } as never)
    const rent = bill("Rent", 1500, monthly(1), a), move = transfer("Out", 100, monthly(1), locked, a), h = home([a, locked], [rent, move])
    expect(scheduledDetails(h, rent, today).dates).toHaveLength(6)
    expect(scheduledDetails(h, rent, today).lockedIn).toBeUndefined()
  })
})
