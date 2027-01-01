import { Result } from "effect"
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"
import { createActor } from "xstate"
import { happened } from "../src/application/activity/recording.ts"
import { planFor } from "../src/application/budget/planning.ts"
import type { Dealing } from "../src/application/dealing.ts"
import { skipThisOne } from "../src/application/dealing.ts"
import { outlook } from "../src/application/household-forecast.ts"
import { fileUnder } from "../src/application/review.ts"
import { deleteScheduled, editScheduled } from "../src/application/scheduled.ts"
import { canRedo, canUndo, type SessionEvent, sessionMachine, stepsKept } from "../src/application/session.ts"
import type { Household } from "../src/contexts/household/index.ts"
import { monthOf } from "../src/contexts/budgeting/index.ts"
import { register } from "../src/contexts/ledger/index.ts"
import { type Cents, Days, type EntryId, type Moment } from "../src/shared-kernel/index.ts"
import { demo } from "./support/fixtures.ts"

const household = demo(), today = Days.fromIso("2026-12-08")!, chequing = household.ledger.accounts[0]!
const fresh = () => ({ now: 0 as Moment, id: () => crypto.randomUUID().toUpperCase() })
const balance = (amount: number, type: "change" | "assisted" = "change"): SessionEvent => {
  const command = { domain: "ledger", command: { kind: "setKnownBalance", account: chequing.id, adjustment: fresh().id() as EntryId, today, known: { amount: amount as Cents, day: today } } } as const
  return type === "change" ? { type, says: `Balance ${amount}`, command } : { type, by: "Claude", did: `set ${amount}`, command }
}
const cppAt = (h: Household, age: number, what = "when CPP starts"): SessionEvent => ({ type: "try", what, command: { domain: "retirement", command: { kind: "keepPlan", plan: { ...h.retirement!, cppStartAge: age } } } })
const through = (day: string): SessionEvent => ({ type: "keepUp", command: { domain: "scheduling", command: { kind: "noteRecorded", payments: [], through: Days.fromIso(day)! } } })

const start = async () => {
  const actor = createActor(sessionMachine, { input: { open: async () => household, save: async () => undefined, putInPlace: async () => undefined, fileNow: async () => "same", whatFollows: () => undefined } }).start()
  await vi.advanceTimersByTimeAsync(0)
  const now = () => actor.getSnapshot().context, h = () => now().household!
  const does = (dealing: Dealing) => actor.send({ type: "change", ...Result.getOrThrow(dealing) })
  return { actor, now, h, does, known: () => h().ledger.accounts[0]!.known.amount }
}
beforeEach(() => void vi.useFakeTimers())
afterEach(() => void vi.useRealTimers())

describe("taking back more than one change", () => {
  it("ten mixed changes go back one by one to exactly how it began, and come back again", async () => {
    const { actor, does, h, now } = await start(), seen: Array<Household> = [h()], trials = [now().trial]
    const item = h().scheduling.items.find((i) => i.isActive && i.flow.kind === "expense")!, groceries = h().ledger.categories.find((c) => c.name === "Groceries")!.id
    const row = register(h().ledger).findLast((r) => !r.isMove && r.parts.length === 1 && r.category !== undefined && r.category !== groceries)!
    const steps: ReadonlyArray<() => void> = [
      () => actor.send(balance(1)), () => does(fileUnder(h(), row.row, groceries, fresh(), { learns: true })), () => does(editScheduled(h(), item.id, { name: "Renamed" }, today)),
      () => does(planFor(h(), { category: groceries, amount: 12_300 as Cents, month: monthOf(today), onlyThisMonth: false } as never, today, fresh())),
      () => actor.send(cppAt(h(), 66)), () => actor.send({ type: "putBack" }), () => actor.send(balance(2, "assisted")),
      () => does(skipThisOne(h(), outlook(h(), today).items.find((i) => i.source.kind === "scheduled" && i.day > today)!, today)), () => does(deleteScheduled(h(), [item.id])), () => actor.send(balance(3))
    ]
    for (const step of steps) {
      step()
      expect(h()).not.toBe(seen.at(-1))
      seen.push(h())
      trials.push(now().trial)
    }
    for (let i = steps.length - 1; i >= 0; i--) {
      actor.send({ type: "undo" })
      expect([h() === seen[i], now().trial === trials[i], now().told?.isUndone]).toEqual([true, true, true])
    }
    expect([h() === household, canUndo(now())]).toEqual([true, false])
    for (let i = 1; i <= steps.length; i++) {
      actor.send({ type: "redo" })
      expect([h() === seen[i], now().trial === trials[i]]).toEqual([true, true])
    }
    expect(canRedo(now())).toBe(false)
  })
  it("goes back no further than it keeps", async () => {
    const { actor, known, now } = await start()
    for (let n = 1; n <= stepsKept + 5; n++) actor.send(balance(n))
    for (let n = 0; n < stepsKept + 5; n++) actor.send({ type: "undo" })
    expect([known(), canUndo(now())]).toEqual([5, false])
  })
  it("something new ends what could be done again", async () => {
    const { actor, known, now } = await start()
    actor.send(balance(1))
    actor.send(balance(2))
    actor.send({ type: "undo" })
    actor.send(balance(3))
    expect([canRedo(now()), now().undone]).toEqual([false, []])
    actor.send({ type: "redo" })
    expect(known()).toBe(3)
    actor.send({ type: "undo" })
    expect(known()).toBe(1)
  })
  it("what the app did by itself meanwhile stays, whichever way it goes", async () => {
    const { actor, h, known } = await start(), began = known(), day = () => h().scheduling.recordedThrough
    actor.send(balance(1))
    actor.send(balance(2))
    actor.send(balance(3))
    actor.send({ type: "undo" })
    actor.send(through("2026-12-09"))
    for (const [type, at] of [["undo", 1], ["undo", began], ["redo", 1], ["redo", 2], ["redo", 3]] as const) {
      actor.send({ type })
      expect([known(), day()]).toEqual([at, Days.fromIso("2026-12-09")])
    }
  })
  it("what's tried is one step for as long as it's the same thing", async () => {
    const { actor, h, now } = await start(), age = h().retirement!.cppStartAge
    for (const at of [61, 62, 63]) actor.send(cppAt(h(), at))
    actor.send(cppAt(h(), 64, "something else"))
    actor.send({ type: "undo" })
    expect([h().retirement!.cppStartAge, now().trial?.changes]).toEqual([63, ["when CPP starts"]])
    actor.send({ type: "undo" })
    expect([h().retirement!.cppStartAge, now().trial, canUndo(now())]).toEqual([age, undefined, false])
  })
  it("what was kept of what's tried isn't asked about again, whichever way it goes", async () => {
    for (const isBackFirst of [false, true]) {
      const { actor, h, now } = await start()
      for (const e of [cppAt(h(), 66), balance(1), ...(isBackFirst ? [{ type: "undo" } as const] : []), { type: "keepTrial" } as const, { type: isBackFirst ? "redo" : "undo" } as const]) actor.send(e)
      expect([now().trial, h().retirement!.cppStartAge]).toEqual([undefined, 66])
    }
  })
  it("one that was put back before it can still be tried again", async () => {
    const { actor, h, now } = await start()
    actor.send(cppAt(h(), 66))
    const first = now().trial
    actor.send({ type: "putBack" })
    actor.send(cppAt(h(), 68))
    for (const type of ["keepTrial", "undo", "undo"] as const) actor.send({ type })
    expect([first === undefined, now().trial === first, h().retirement!.cppStartAge]).toEqual([false, true, 66])
  })
  it("another household that was opened is one step between the others", async () => {
    const { actor, h, known, now } = await start(), other = { ...household, preferences: { ...household.preferences, lookAheadDays: 9 } }
    actor.send(balance(1))
    await vi.advanceTimersByTimeAsync(5000)
    actor.send({ type: "adopt", household: other })
    await vi.advanceTimersByTimeAsync(5000)
    actor.send(through("2026-12-09"))
    actor.send(balance(2))
    for (let n = 0; n < 2; n++) actor.send({ type: "undo" })
    expect([known(), h().preferences.lookAheadDays]).toEqual([1, household.preferences.lookAheadDays])
    actor.send({ type: "undo" })
    expect([h() === household, canUndo(now())]).toEqual([true, false])
  })
  it("the activity has each, by name", async () => {
    const { actor } = await start(), told: Array<string | undefined> = []
    actor.send(balance(1))
    actor.send(balance(2))
    for (const type of ["undo", "undo", "redo"] as const) {
      const before = actor.getSnapshot()
      actor.send({ type })
      told.push(happened(before, { type }, actor.getSnapshot(), undefined)?.says)
    }
    expect(told).toEqual(["Undid: Balance 2.", "Undid: Balance 1.", "Redid: Balance 1."])
  })
})
