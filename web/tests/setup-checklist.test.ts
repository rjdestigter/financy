import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { setupChecklist } from "../src/application/setup/checklist.ts"
import { finish, foundItems } from "../src/application/setup/reviewing.ts"
import type { Province } from "../src/contexts/calendar/index.ts"
import { change, type Household, newHousehold } from "../src/contexts/household/index.ts"
import { call } from "./support/assistant.ts"
import { demo } from "./support/fixtures.ts"
import { draftWith, fresh, halfAYear, made, today } from "./support/setting-up.ts"
import { cardOfx } from "./support/statements.ts"

/* What the first-run setup lists while an assistant does it. */

const waiting = (h: Household): Household => ({ ...h, preferences: { ...h.preferences, setupPending: true } })
const empty = (p: Province = "AB"): Household => waiting(newHousehold(p, () => fresh().id()))
const filled = (): Household => waiting(made(draftWith(["chequing.qfx", halfAYear], ["visa.ofx", cardOfx])).household)
const list = (h: Household) => setupChecklist(h, today, foundItems(h, []).length)
const row = (h: Household, id: string) => list(h).rows.find((r) => r.id === id)!

describe("the setup's checklist", () => {
  it("says nothing has been added when only the province is there (UB-58)", () => {
    const { isWaiting, rows } = list(empty())
    expect(isWaiting).toBe(true)
    expect(rows.map((r) => [r.id, r.mark])).toEqual([["province", "done"], ["accounts", "notYet"], ["regularItems", "notYet"], ["pay", "notYet"], ["bills", "notYet"], ["mortgage", "notYet"]])
    expect(row(empty(), "province").detail).toBe("Alberta.")
    expect(row(empty(), "accounts").detail).toBe("None yet. They're made from the statements you hand your assistant.")
    expect(row(empty(), "regularItems").detail).toBe("Nothing yet. Financy finds them in your statements.")
  })
  it("a receipt is something added too, also without an account", () => {
    const given = call(empty(), "add_receipt", { store: "Corner Grocer", date: "2026-12-05", total: 12.5, lines: [{ text: "Apples", amount: 12.5 }] })
    expect(given.ok, given.text).toBe(true)
    expect(list(given.h).isWaiting).toBe(false)
  })
  it("says what isn't built for Quebec, and nothing more of the others", () => {
    expect(row(empty("ON"), "province").detail).toBe("Ontario.")
    expect(row(empty("QC"), "province").detail).toMatch(/^Quebec\. Income tax .*retirement plan/)
  })
  it("fills in as statements come in, and what repeats waits until it's all scheduled", () => {
    const h = filled()
    expect(list(h).isWaiting).toBe(false)
    expect(row(h, "accounts").detail).toMatch(/^2 accounts: .+\. \d+ transactions from statements, .+ to .+\.$/)
    expect(row(h, "regularItems")).toMatchObject({ mark: "needsYou", detail: "4 found repeating in your statements. Tick the ones to keep." })

    const some = call(h, "schedule_regular_items", { items: ["Rent Maple Court"] }).h
    expect(row(some, "regularItems")).toMatchObject({ mark: "needsYou", detail: "3 found repeating in your statements, besides 1 bill or payment already scheduled. Tick the ones to keep." })
    const all = call(h, "schedule_regular_items", { everySureOne: true }).h
    expect(row(all, "regularItems")).toMatchObject({ mark: "done", detail: "1 income, 3 bills and payments scheduled." })
    expect(["pay", "bills", "mortgage"].map((id) => row(all, id).mark)).toEqual(["notYet", "notYet", "notYet"])
  })
  it("has every row done when everything is there", () => {
    expect(setupChecklist(demo(), today, 0).rows.map((r) => r.mark)).toEqual(["done", "done", "done", "done", "done", "done"])
    expect(row(demo(), "bills").detail).toContain("set up from")
  })
})

describe("finishing it", () => {
  const cardIn = (h: Household) => h.ledger.accounts.find((a) => a.kind === "creditCard")!
  it("schedules what's ticked, pays the cards as they said, and leaves the setup", () => {
    const h = filled(), found = foundItems(h, []).map((f) => ({ ...f, isOn: f.item.name !== "City Hydro" })), from = h.ledger.accounts.find((a) => a.kind === "chequing")!.id
    const done = finish(h, found, { fresh, today }, [{ card: cardIn(h).id, payment: { kind: "asYouGo" }, from }])
    expect(done.scheduling.items).toHaveLength(3)
    expect(cardIn(done)).toMatchObject({ cardHabit: { kind: "payAsYouGo" }, paidFrom: from })
    expect([done.preferences.setupPending, done.preferences.nextSteps]).toEqual([undefined, true])
  })
  it("the province is changed there", () => {
    const moved = Result.getOrThrow(change(empty(), { domain: "daysOff", command: { kind: "setProvince", province: "QC", today } }))
    expect(moved.daysOff).toEqual({ ...empty().daysOff, province: "QC" })
  })
})
