import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"
import { createActor } from "xstate"
import { ChangedElsewhere, FileNewer, StoreFailed } from "../src/application/refusals.ts"
import { canUndo, finishSaving, hasUnsaved, type SessionEvent, sessionMachine, type SessionPorts } from "../src/application/session.ts"
import type { Household } from "../src/contexts/household/index.ts"
import { type Cents, Days, type EntryId } from "../src/shared-kernel/index.ts"
import { demo } from "./support/fixtures.ts"

const household = demo()
const chequing = household.ledger.accounts[0]!
const setBalance = (amount: number): SessionEvent => ({
  type: "change",
  says: "balance",
  command: {
    domain: "ledger",
    command: {
      kind: "setKnownBalance", account: chequing.id, adjustment: crypto.randomUUID().toUpperCase() as EntryId,
      today: Days.fromIso("2026-12-08")!,
      known: { amount: amount as Cents, day: Days.fromIso("2026-12-08")! }
    }
  }
})
const knownIn = (h: Household | undefined) => h?.ledger.accounts[0]?.known.amount

const start = async (ports: Partial<SessionPorts> = {}) => {
  const saved: Array<number | undefined> = []
  const actor = createActor(sessionMachine, {
    input: {
      open: async () => household,
      save: async (h) => void saved.push(knownIn(h)),
      putInPlace: async () => undefined,
      fileNow: async () => "same",
      whatFollows: () => undefined,
      ...ports
    }
  }).start()
  await vi.advanceTimersByTimeAsync(0)
  return { actor, saved, now: () => actor.getSnapshot() }
}

beforeEach(() => void vi.useFakeTimers())
afterEach(() => void vi.useRealTimers())

describe("a session", () => {
  it("saves once, 400 ms after the last of a run of changes", async () => {
    const { actor, saved, now } = await start()
    for (const n of [1, 2, 3]) {
      actor.send(setBalance(n))
      await vi.advanceTimersByTimeAsync(300)
    }
    expect(saved).toEqual([])
    await vi.advanceTimersByTimeAsync(100)
    expect(saved).toEqual([3])
    expect(now().matches({ ready: "saved" })).toBe(true)
  })
  it("saves at once when the window goes away", async () => {
    const { actor, saved } = await start()
    actor.send(setBalance(5))
    actor.send({ type: "saveNow" })
    await vi.advanceTimersByTimeAsync(0)
    expect(saved).toEqual([5])
  })
  it("a change made during a save is saved after it", async () => {
    const saved: Array<number | undefined> = []
    const { actor } = await start({
      save: async (h) => { await new Promise((r) => setTimeout(r, 1000)); saved.push(knownIn(h)) }
    })
    actor.send(setBalance(1))
    await vi.advanceTimersByTimeAsync(500)
    actor.send(setBalance(2))
    await vi.advanceTimersByTimeAsync(5000)
    expect(saved).toEqual([1, 2])
  })
  it("DM-37: Undo takes back one change, and goes once something else changed", async () => {
    const { actor, now } = await start()
    actor.send(setBalance(1))
    expect(canUndo(now().context)).toBe(true)
    actor.send({ type: "undo" })
    expect(now().context.household).toBe(household)
    expect(canUndo(now().context)).toBe(false)
  })
  it("what the app does by itself is saved, with news only when there is some, and keeps the Undo for the change before it", async () => {
    const { actor, now, saved } = await start()
    const through = (day: string, says?: string): SessionEvent => ({
      type: "keepUp", says,
      command: { domain: "scheduling", command: { kind: "noteRecorded", payments: [], through: Days.fromIso(day)! } }
    })
    const lookedAt = () => now().context.household?.scheduling.recordedThrough
    actor.send(setBalance(1))
    actor.send(through("2026-12-08"))
    expect([canUndo(now().context), now().context.notice]).toEqual([true, undefined])
    actor.send({ type: "undo" })
    expect([knownIn(now().context.household), lookedAt()]).toEqual([knownIn(household), Days.fromIso("2026-12-08")])
    actor.send(setBalance(2))
    actor.send(through("2026-12-09", "Recorded automatically: Rent"))
    expect([canUndo(now().context), now().context.notice]).toEqual([false, { kind: "news", text: "Recorded automatically: Rent" }])
    await vi.advanceTimersByTimeAsync(400)
    expect(saved).toEqual([2])
  })
  it("changed elsewhere: opens those changes, says where the copy is, and drops Undo", async () => {
    const theirs = { ...household, preferences: { ...household.preferences, lookAheadDays: 9 } }
    let file: Household = household
    const { actor, now } = await start({
      open: async () => file,
      save: async () => { throw new ChangedElsewhere({ copy: "household (copy 2026-12-07 19.42).json" }) }
    })
    actor.send(setBalance(1))
    file = theirs
    await vi.advanceTimersByTimeAsync(400)
    expect(now().context.household).toBe(theirs)
    expect(now().context.undo).toBeUndefined()
    expect(now().context.notice).toEqual({
      kind: "news",
      text: "This file was changed somewhere else, so Financy opened those changes. What you just did here is kept in a copy: household (copy 2026-12-07 19.42).json. It's under Kept copies, in the menu at the top right."
    })
  })
  it("when its file is gone, what's shown stays, and can be saved again", async () => {
    const { actor, now, saved } = await start({ fileNow: async () => "gone", open: async () => household })
    actor.send({ type: "look" })
    await vi.advanceTimersByTimeAsync(0)
    expect(now().context.household).toBe(household)
    expect(now().context.notice?.text).toContain("file isn't there any more")
    expect(hasUnsaved(now())).toBe(true)
    actor.send({ type: "tryAgain" })
    await vi.advanceTimersByTimeAsync(0)
    expect(saved).toEqual([knownIn(household)])
    // A change taken back leaves what was in the file, but there's no file.
    actor.send({ type: "look" })
    await vi.advanceTimersByTimeAsync(0)
    actor.send(setBalance(1))
    actor.send({ type: "undo" })
    await vi.advanceTimersByTimeAsync(400)
    expect(saved).toEqual([knownIn(household), knownIn(household)])
    expect(now().context.notice).toBeUndefined()
    expect(now().matches({ ready: "saved" })).toBe(true)
  })
  it("a save that fails keeps what's shown, says so, and can be tried again", async () => {
    let full = true
    const { actor, now } = await start({ save: async () => { if (full) throw new StoreFailed({ detail: "disk full" }) } })
    actor.send(setBalance(1))
    await vi.advanceTimersByTimeAsync(400)
    expect(now().matches({ ready: "unsaved" })).toBe(true)
    expect(knownIn(now().context.household)).toBe(1)
    expect(now().context.notice?.kind).toBe("problem")
    full = false
    actor.send({ type: "tryAgain" })
    await vi.advanceTimersByTimeAsync(0)
    expect(now().matches({ ready: "saved" })).toBe(true)
    expect(now().context.notice).toBeUndefined()
  })
  it("the next change takes the place of news, so its Undo shows", async () => {
    const { actor, now } = await start()
    actor.send({ type: "tell", notice: { kind: "news", text: "This file was changed somewhere else" } })
    actor.send(setBalance(1))
    expect([now().context.notice, canUndo(now().context)]).toEqual([undefined, true])
  })
  it("a file that can't be read shows why, and no change gets through", async () => {
    const { actor, now, saved } = await start({ open: async () => { throw new FileNewer({ version: 99, reads: 6 }) } })
    actor.send(setBalance(1))
    await vi.advanceTimersByTimeAsync(1000)
    expect(now().matches("refused")).toBe(true)
    expect(now().context.household).toBeUndefined()
    expect(saved).toEqual([])
  })
  it("with no file, it waits for one; taking another in later can be undone", async () => {
    const { actor, now } = await start({ open: async () => undefined })
    expect(now().matches("welcome")).toBe(true)
    actor.send({ type: "adopt", household })
    await vi.advanceTimersByTimeAsync(0)
    expect(now().matches({ ready: "saved" })).toBe(true)
    expect(canUndo(now().context)).toBe(false)
    actor.send({ type: "adopt", household: { ...household, preferences: { ...household.preferences, lookAheadDays: 9 } } })
    await vi.advanceTimersByTimeAsync(0)
    expect(canUndo(now().context)).toBe(true)
  })
  it("says what putting another in its place was, and Undo brings back the one before", async () => {
    const { actor, now } = await start()
    actor.send({ type: "adopt", household: { ...household, preferences: { ...household.preferences, lookAheadDays: 9 } }, says: "Started over." })
    await vi.advanceTimersByTimeAsync(0)
    expect(now().context.undo?.of).toMatch(/^Started over\./)
    actor.send({ type: "undo" })
    expect(now().context.household).toEqual(household)
  })
  it("opens the file afresh when the person picked another one, and says so", async () => {
    let file = household
    const { actor, now } = await start({ open: async () => file })
    file = { ...household, preferences: { ...household.preferences, lookAheadDays: 9 } }
    actor.send({ type: "reopen", says: "Another file now." })
    await vi.advanceTimersByTimeAsync(0)
    expect([now().context.household, canUndo(now().context), now().context.notice]).toEqual([file, false, { kind: "news", text: "Another file now." }])
  })
  it("what's being tried waits with its household, and is there again when that one comes back", async () => {
    const { actor, now } = await start(), plan = household.retirement!
    actor.send({ type: "try", what: "when CPP starts", command: { domain: "retirement", command: { kind: "keepPlan", plan: { ...plan, cppStartAge: 66 } } } })
    await vi.advanceTimersByTimeAsync(5000)
    actor.send({ type: "adopt", household: { ...household, preferences: { ...household.preferences, lookAheadDays: 9 } } })
    await vi.advanceTimersByTimeAsync(0)
    expect(now().context.trial).toBeUndefined()
    actor.send({ type: "undo" })
    expect(now().context.trial?.changes).toEqual(["when CPP starts"])
    actor.send({ type: "putBack" })
    expect(now().context.household?.retirement).toEqual(plan)
  })
  it("counts each household that takes another's place, also one that Undo brings back", async () => {
    const { actor, now } = await start(), before = now().context.opened, opened = () => now().context.opened - before
    actor.send({ type: "adopt", household: { ...household, preferences: { ...household.preferences, lookAheadDays: 9 } } })
    await vi.advanceTimersByTimeAsync(0)
    expect(opened()).toBe(1)
    actor.send({ type: "undo" })
    expect([opened(), now().context.household]).toEqual([2, household])
    actor.send(setBalance(1))
    actor.send({ type: "undo" })
    expect(opened()).toBe(2)
  })
  it("a change made while a save finds the file changed elsewhere is kept in a copy too", async () => {
    const kept: Array<number | undefined> = []
    const { actor, now } = await start({
      save: async (h) => {
        await new Promise((r) => setTimeout(r, 1000))
        kept.push(knownIn(h))
        throw new ChangedElsewhere({ copy: `copy ${kept.length}` })
      }
    })
    actor.send(setBalance(1))
    await vi.advanceTimersByTimeAsync(500)
    actor.send(setBalance(2))
    await vi.advanceTimersByTimeAsync(5000)
    expect(kept).toEqual([1, 2])
    expect(now().context.notice?.text).toContain("copy 2")
    expect(now().context.household).toBe(household)
  })
  it("when another tab puts a household here first, that one is opened", async () => {
    let file: Household | undefined
    const { actor, now } = await start({
      open: async () => file,
      putInPlace: async () => {
        file = household
        throw new ChangedElsewhere({ copy: "copy 1" })
      }
    })
    expect(now().matches("welcome")).toBe(true)
    actor.send({ type: "adopt", household: { ...household, preferences: { ...household.preferences, lookAheadDays: 9 } } })
    await vi.advanceTimersByTimeAsync(0)
    expect(now().context.household).toBe(household)
    expect(now().context.notice).toMatchObject({ kind: "news" })
  })
  it("a file picked while it's looking for changes is still opened", async () => {
    const { actor, now } = await start({ fileNow: () => new Promise((r) => setTimeout(() => r("same"), 1000)) })
    actor.send({ type: "look" })
    const other = { ...household, preferences: { ...household.preferences, lookAheadDays: 9 } }
    actor.send({ type: "adopt", household: other })
    await vi.advanceTimersByTimeAsync(2000)
    expect(now().context.household).toBe(other)
  })
  it("what can't be done while a file is being opened is said, not dropped", async () => {
    const { actor, now } = await start({ putInPlace: () => new Promise((r) => setTimeout(() => r(undefined), 1000)) })
    actor.send({ type: "adopt", household })
    actor.send(setBalance(1))
    expect(now().context.notice?.text).toContain("wasn't done. Try it again.")
  })
  it("closing waits for the saves under way, and says when one didn't work", async () => {
    const saved: Array<number | undefined> = []
    let full = false
    const { actor, now } = await start({
      save: async (h) => {
        await new Promise((r) => setTimeout(r, 1000))
        if (full) throw new StoreFailed({ detail: "disk full" })
        saved.push(knownIn(h))
      }
    })
    actor.send(setBalance(1))
    await vi.advanceTimersByTimeAsync(500)
    const closing = finishSaving(actor)
    // Something else happens meanwhile, which used to set off an endless round of asking.
    actor.send(setBalance(2))
    actor.send({ type: "putNoticeAway" })
    await vi.advanceTimersByTimeAsync(5000)
    expect([await closing, saved, hasUnsaved(now())]).toEqual([true, [1, 2], false])

    full = true
    actor.send(setBalance(3))
    const again = finishSaving(actor)
    await vi.advanceTimersByTimeAsync(5000)
    expect([await again, hasUnsaved(now())]).toEqual([false, true])
  })
})

describe("trying a change to what's planned", () => {
  const plan = household.retirement!
  const cppAt = (age: number): SessionEvent => ({ type: "try", what: "when CPP starts", command: { domain: "retirement", command: { kind: "keepPlan", plan: { ...plan, cppStartAge: age } } } })
  it("keeps the way back over several changes, and puts it all back at once", async () => {
    const { actor, now } = await start()
    for (const e of [cppAt(62), cppAt(63), cppAt(63), setBalance(4)]) actor.send(e)
    expect(now().context.trial).toEqual({ before: household, changes: ["when CPP starts"] })
    actor.send({ type: "putBack" })
    // What isn't planned stays as it is now.
    expect([now().context.household!.retirement, knownIn(now().context.household), now().context.trial]).toEqual([plan, 4, undefined])
    actor.send({ type: "undo" })
    expect(now().context.household!.retirement!.cppStartAge).toBe(63)
  })
  it("is over once it's kept, and nothing's tried when nothing changes", async () => {
    const { actor, now } = await start()
    actor.send(cppAt(plan.cppStartAge))
    expect([now().context.trial, now().context.household === household]).toEqual([undefined, true])
    actor.send(cppAt(61))
    actor.send({ type: "keepTrial" })
    actor.send({ type: "putBack" })
    expect([now().context.trial, now().context.household!.retirement!.cppStartAge]).toEqual([undefined, 61])
  })
})

describe("starting over", () => {
  it("goes back to where a household is set up, and the next one takes its place", async () => {
    const { actor, now } = await start()
    actor.send({ type: "startOver" })
    expect(now().matches("welcome")).toBe(true)
    expect(now().context).toMatchObject({ household: undefined, undo: undefined })
    actor.send({ type: "adopt", household })
    await vi.advanceTimersByTimeAsync(0)
    expect(now().context.household).toBe(household)
  })
  it("waits for a change that isn't saved yet", async () => {
    const { actor, now } = await start()
    actor.send(setBalance(100))
    actor.send({ type: "startOver" })
    expect(now().matches("ready")).toBe(true)
    expect(now().context.household).toBeDefined()
  })
})
