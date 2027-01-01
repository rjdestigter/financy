import { mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { Result, Struct } from "effect"
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"
import { createActor } from "xstate"
import type { ActivityLog } from "../src/application/activity/activity-log.ts"
import { householdRecords, untold } from "../src/application/activity/household-records.ts"
import { lookedBack } from "../src/application/activity/looking-back.ts"
import { inShort, recordActivity } from "../src/application/activity/recording.ts"
import { ChangedElsewhere } from "../src/application/refusals.ts"
import { type Session, type SessionEvent, sessionMachine, type SessionPorts, type SessionSnapshot } from "../src/application/session.ts"
import { type ActivityEntry, didWhat, difference, isAlike, isOver, keptSince, records } from "../src/contexts/activity/index.ts"
import { Household } from "../src/contexts/household/index.ts"
import { read } from "../src/infrastructure/household-file/codec.ts"
import { activityIn, readLine, writeLine } from "../src/infrastructure/activity/lines.ts"
import { nodeLines } from "../src/infrastructure/activity/node-lines.ts"
import { type Cents, Days, type EntryId, type Moment } from "../src/shared-kernel/index.ts"
import { demo, everyShapeText } from "./support/fixtures.ts"

const household = demo()
const chequing = household.ledger.accounts[0]!, today = Days.fromIso("2026-12-08")!
const setKnown = (amount: number) => ({
  domain: "ledger" as const, command: { kind: "setKnownBalance" as const, account: chequing.id, adjustment: crypto.randomUUID().toUpperCase() as EntryId, today, known: { amount: amount as Cents, day: today } }
})
const setBalance = (amount: number): SessionEvent => ({ type: "change", says: "Everyday Chequing's balance is set.", command: setKnown(amount) })

const memory = (all: Array<ActivityEntry> = []): ActivityLog & { readonly all: Array<ActivityEntry> } => ({
  all, read: async () => [...all], add: async (more) => void all.push(...more), clear: async () => void all.splice(0),
  forget: async (isOver) => void all.splice(0, all.length, ...all.filter((e) => !isOver(e)))
})

const start = async ({ isShared = false, log = memory(), ...ports }: Partial<SessionPorts> & { readonly log?: ActivityLog; readonly isShared?: boolean } = {}) => {
  const clock = 800_000_000
  const activity = recordActivity({ log, isShared, fresh: () => ({ now: clock as Moment, id: () => crypto.randomUUID().toUpperCase() }) })
  const session: Session = createActor(sessionMachine, {
    inspect: (seen) => {
      if (seen.type === "@xstate.snapshot" && seen.actorRef === session) activity.take({ event: seen.event, snapshot: seen.snapshot as SessionSnapshot })
    },
    input: { open: async () => household, save: async () => undefined, putInPlace: async () => undefined, fileNow: async () => "same", whatFollows: () => undefined, ...ports }
  })
  session.start()
  await vi.advanceTimersByTimeAsync(0)
  return { session, activity, saved: () => vi.advanceTimersByTimeAsync(500) }
}

describe("what's different between two states", () => {
  interface Shelf { readonly books: ReadonlyArray<{ readonly id: string; readonly title: string; readonly pages?: number | undefined }> }
  const kinds = [records({ what: "book", of: (s: Shelf) => s.books, idOf: (b) => b.id, tell: (b) => ({ name: b.title, facts: [["Title", b.title]] }), isOrdered: true })]
  const before: Shelf = { books: [{ id: "a", title: "One" }, { id: "b", title: "Two", pages: 5 }] }

  it("is each record that came, went or isn't the same, with both sides of it", () => {
    expect(difference(kinds, before, { books: [{ id: "a", title: "Won" }, { id: "c", title: "Three" }] })).toEqual([
      { what: "book", id: "a", name: "Won", facts: [{ label: "Title", before: "One", after: "Won" }], was: { id: "a", title: "One" }, is: { id: "a", title: "Won" } },
      { what: "book", id: "c", name: "Three", facts: [{ label: "Title", after: "Three" }], is: { id: "c", title: "Three" } },
      { what: "book", id: "b", name: "Two", facts: [{ label: "Title", before: "Two" }], was: { id: "b", title: "Two", pages: 5 } }
    ])
  })
  it("keeps what has no words, and another order, without telling them", () => {
    expect(difference(kinds, before, { books: [before.books[1]!, before.books[0]!] })).toEqual([{ what: "order", id: "book", name: "", facts: [], was: ["a", "b"], is: ["b", "a"], isAside: true }])
    expect(difference(kinds, before, { books: [before.books[0]!, { id: "b", title: "Two", pages: 6 }] })).toMatchObject([{ id: "b", isAside: true }])
  })
  it("is nothing when a part is only missing instead of undefined", () => {
    expect(isAlike({ a: 1, b: undefined }, { a: 1 })).toBe(true)
    expect(isAlike([1, 2], [1, 2, 3])).toBe(false)
    expect(difference(kinds, before, { books: before.books.map((b) => ({ ...b })) })).toEqual([])
  })
})

describe("the records of a household", () => {
  /** Every place in the household that holds something, as a path, and a household without it. */
  const parts = (h: Household) => {
    const ofParts = ["ledger", "scheduling", "budget", "importing", "purchases", "payroll", "investments", "assistance"] as const
    return [
      ...ofParts.flatMap((part) => Object.keys(h[part]).map((key) => ({ path: `${part}.${key}`, without: { ...h, [part]: Struct.omit(h[part] as Record<string, unknown>, [key]) } as unknown as Household }))),
      ...(["billing"] as const).map((part) => ({ path: part, without: { ...h, [part]: [] } })), ...(["mortgage", "retirement"] as const).map((part) => ({ path: part, without: Struct.omit(h, [part]) as Household }))
    ]
  }
  /** The parts of one that are in no record. A list that's gone is an empty one to what reads it. */
  const missedIn = (h: Household) => parts(h).filter(({ path, without }) => {
    const [part, key] = path.split("."), was = key === undefined ? undefined : (h[part as "ledger"] as unknown as Record<string, unknown>)[key]
    const now = Array.isArray(was) ? { ...without, [part!]: { ...without[part as "ledger"], [key!]: [] } } as Household : without
    return difference(householdRecords, h, now).length === 0
  }).map(({ path }) => path)
  const examples = [
    { ...household, investments: { ...household.investments, costs: [{ of: "security", id: "x", rate: 0.0019, on: today }], splits: [{ of: "security", id: "x", stocks: 0.6, bonds: 0.4, on: today }], limits: { mostInOne: 0.05 } }, payroll: { ...household.payroll, others: [household.payroll.main!] }, assistance: { mayChange: true } } as Household,
    Result.getOrThrow(read(everyShapeText)).household
  ]
  it("have an example here of every part there is, so a new one isn't forgotten", () => {
    const has = new Set(examples.flatMap(parts).map(({ path }) => path))
    const all = Object.entries(Household.fields).flatMap(([part, of]) => (["version", "preferences", "daysOff"].includes(part) ? [] : "fields" in of ? Object.keys(of.fields as object).map((key) => `${part}.${key}`) : [part]))
    expect(all.filter((path) => !has.has(path))).toEqual([])
  })
  it("miss nothing but what's named", () => {
    const [first, second] = examples.map((h) => ({ missed: missedIn(h), has: new Set(parts(h).map(({ path }) => path)) }))
    const isShown = (path: string) => [first!, second!].some((e) => e.has.has(path) && !e.missed.includes(path))
    expect([...new Set([...first!.has, ...second!.has])].filter((path) => !isShown(path))).toEqual(untold.assistance.map((key) => `assistance.${key}`))
  })
  it("tell which job was taken out, and what a mortgage payment was of", () => {
    const main = household.payroll.main!, job = (employer: string) => ({ ...main, employer, ruleID: undefined as never, statements: main.statements.slice(0, 1).map((s) => ({ ...s, id: employer as never })) })
    const withJobs = (...employers: ReadonlyArray<string>): Household => ({ ...household, payroll: { main, others: employers.map(job) } })
    const told = (a: Household, b: Household) => difference(householdRecords, a, b).filter((c) => !c.isAside).map((c) => [didWhat(c), c.what, c.name])
    expect(told(withJobs("Second Co", "Third Co"), withJobs("Third Co"))).toEqual([["removed", "pay statement", "Second Co"], ["removed", "job", "Second Co"]])
    expect(told(withJobs("Second Co"), withJobs("New Name"))).toContainEqual(["changed", "job", "New Name"])
    const all = difference(householdRecords, { ...household, ledger: { ...household.ledger, entries: [] } }, household).flatMap((c) => c.facts).filter((f) => f.label === "Payment of").map((f) => f.after)
    expect(all.some((text) => text?.startsWith("Your mortgage payment"))).toBe(true)
    expect(all.filter((text) => text?.includes("that's gone"))).toEqual([])
  })
  it("have none of what only a sync sees", () => {
    const seen = (value: number): Household => ({ ...household, investments: { ...household.investments, wealthsimple: { ...household.investments.wealthsimple!, lastSync: value as Moment, holdingsAsOf: value as Moment } } })
    expect(difference(householdRecords, seen(1), seen(2))).toEqual([])
  })
})

describe("the activity", () => {
  beforeEach(() => void vi.useFakeTimers())
  afterEach(() => void vi.useRealTimers())

  it("has a change by its action's name, with what was there before and after, once it's saved", async () => {
    const log = memory(), { saved, session } = await start({ log })
    session.send(setBalance(200_000))
    expect(log.all).toEqual([])
    await saved()
    expect(log.all).toMatchObject([{ actions: ["ledger/setKnownBalance"], by: { kind: "you" }, says: "Everyday Chequing's balance is set.", version: 6 }])
    const account = log.all[0]!.changes.find((c) => c.what === "account")!
    expect(account).toMatchObject({ name: "Everyday Chequing", facts: [{ label: "Balance", after: "$2,000.00 on Dec 8, 2026" }] })
    expect(account.was).toEqual(chequing)
    expect(account.is).toEqual(session.getSnapshot().context.household!.ledger.accounts[0])
  })
  it("says who: an assistant, a file, a sync, or the app", async () => {
    const log = memory(), { saved, session } = await start({ log }), command = (n: number) => setKnown(n)
    const record = { id: crypto.randomUUID().toUpperCase(), date: 0, fileName: "dec.ofx", accountNames: ["Everyday Chequing"], added: 3, duplicates: 0, matched: 0, needsReview: 0 }
    session.send({ type: "assisted", by: "Claude", did: "set a balance.", command: command(1) })
    session.send({ type: "keepUp", says: "Added 3.", command: { domain: "together", commands: [command(2), { domain: "importing", command: { kind: "keepRecord", record: record as never } }] } })
    session.send({ type: "keepUp", command: command(3) })
    await saved()
    expect(log.all.map(({ by, says }) => [by, says])).toEqual([
      [{ kind: "assistant", name: "Claude" }, "Claude set a balance."], [{ kind: "import" }, "Added 3."], [{ kind: "app" }, "Changed the account “Everyday Chequing”."]
    ])
  })
  it("has undoing a change as one more, the other way round", async () => {
    const log = memory(), { saved, session } = await start({ log })
    session.send(setBalance(200_000))
    session.send({ type: "undo" })
    await saved()
    const [did, undid] = log.all
    expect(undid).toMatchObject({ actions: ["session/undo"], says: "Undid: Everyday Chequing's balance is set." })
    expect(undid!.changes.map((c) => [c.is, c.was])).toEqual(did!.changes.map((c) => [c.was, c.is]))
  })
  it("has nothing of a change that's refused, or changes nothing", async () => {
    const log = memory(), { saved, session } = await start({ log })
    session.send({ type: "change", says: "?", command: { domain: "ledger", command: { kind: "renameCategory", category: "NONE" as never, name: "x" } } })
    session.send({ type: "change", says: "Off.", command: { domain: "preferences", command: { kind: "setImportFromDownloads", isOn: household.preferences.importFromDownloads === true } } })
    await saved()
    expect(log.all).toEqual([])
  })
  it("has another household as one line, without what's in it, and going back to the one before", async () => {
    const log = memory(), { saved, session } = await start({ log })
    session.send({ type: "adopt", household: { ...household, billing: [] } })
    await saved()
    session.send({ type: "undo" })
    await saved()
    expect(log.all.map(({ changes, says }) => [says, changes])).toEqual([["Opened another household.", []], ["Went back to the household that was open before.", []]])
  })
  it("has what changed somewhere else, and not what was lost to it", async () => {
    const log = memory(), other: Household = { ...household, preferences: { ...household.preferences, lookAheadDays: 77 } }
    let opened = household
    const { saved, session } = await start({
      log, open: async () => opened,
      save: async () => {
        opened = other
        throw new ChangedElsewhere({ copy: "household (kept)" } as never)
      }
    })
    session.send(setBalance(200_000))
    await saved()
    expect(log.all).toMatchObject([{ actions: ["session/changedElsewhere"], by: { kind: "elsewhere" }, changes: [{ what: "choices", facts: [{ label: "Days looked ahead", after: "77" }] }] }])
    expect(log.all[0]!.changes).toHaveLength(1)
  })
  it("has each change that got into the file, also when the next one didn't", async () => {
    const log = memory(), saves: Array<{ readonly done: () => void; readonly fail: (e: unknown) => void }> = []
    const { saved, session } = await start({ log, save: () => new Promise((done, fail) => saves.push({ done: () => done(undefined), fail })) })
    session.send(setBalance(1))
    await saved()
    session.send({ ...setBalance(2), says: "Second." } as SessionEvent)
    saves[0]!.done()
    await saved()
    expect(log.all).toHaveLength(1)
    saves[1]!.fail(new ChangedElsewhere({ copy: "household (kept)" } as never))
    await saved()
    expect(log.all.map((e) => e.says)[0]).toBe("Everyday Chequing's balance is set.")
    expect(log.all.some((e) => e.says === "Second.")).toBe(false)
  })
  it("doesn't tell twice what another tab wrote in it, nor all of another household", async () => {
    const other: Household = { ...household, preferences: { ...household.preferences, lookAheadDays: 77 } }
    const elsewhere = async (isShared: boolean, now: Household) => {
      const log = memory()
      let opened = household
      const { saved, session } = await start({ log, isShared, open: async () => opened, fileNow: async () => (opened === household ? "same" : "changed") })
      opened = now
      session.send({ type: "look" })
      await saved()
      return log.all
    }
    expect(await elsewhere(true, other)).toEqual([])
    expect(await elsewhere(false, other)).toHaveLength(1)
    expect(await elsewhere(false, { ...household, ledger: { ...household.ledger, accounts: household.ledger.accounts.map((a) => ({ ...a, id: crypto.randomUUID().toUpperCase() as never })) } })).toMatchObject([{ changes: [] }])
  })
  it("says it was you when you chose something that needs no Undo", async () => {
    const log = memory(), { saved, session } = await start({ log })
    session.send({ type: "keepUp", asked: "Chose the optimistic returns.", command: { domain: "preferences", command: { kind: "chooseReturns", scenario: "optimistic" } } })
    await saved()
    expect(log.all).toMatchObject([{ by: { kind: "you" }, says: "Chose the optimistic returns." }])
  })
  it("never stands in a change's way when it can't be written, says so, and writes it with the next", async () => {
    const log = memory()
    let works = false
    const { activity, saved, session } = await start({ log: { ...log, add: async (more) => { if (!works) throw new Error("full"); await log.add(more) } } })
    session.send(setBalance(1))
    await saved()
    expect(session.getSnapshot().matches({ ready: "saved" })).toBe(true)
    expect(activity.now().hasTrouble).toBe(true)
    works = true
    session.send(setBalance(2))
    await saved()
    expect(log.all).toHaveLength(2)
    expect(activity.now().hasTrouble).toBe(false)
  })
  it("is read once it's looked at, goes on from there, lets go of what's a year old, and can be cleared", async () => {
    const entry = (at: number): ActivityEntry => ({ id: crypto.randomUUID().toUpperCase() as never, at: at as Moment, actions: ["x/y"], by: { kind: "you" }, says: String(at), version: 6, changes: [] })
    const log = memory([entry(700_000_000), entry(799_000_000)]), { activity, saved, session } = await start({ log })
    expect(activity.now().entries).toBeUndefined()
    session.send(setBalance(1))
    await saved()
    activity.look()
    await saved()
    expect(activity.now().entries).toHaveLength(2)
    expect(log.all.map((e) => e.says)).toEqual(["799000000", "Everyday Chequing's balance is set."])
    session.send(setBalance(2))
    await saved()
    expect(activity.now().entries).toHaveLength(3)
    await activity.clear()
    expect([activity.now().entries, log.all]).toEqual([[], []])
  })
})

describe("looking back", () => {
  const dayOf = (at: Moment) => (Math.floor(at / 86_400) as Days.Day)
  const at = (day: number, seconds = 0) => (day * 86_400 + seconds) as Moment
  const did = (when: Moment, by: ActivityEntry["by"], says: string, changes: ActivityEntry["changes"] = []): ActivityEntry => ({ id: `${when}${says}` as never, at: when, actions: ["x/y"], by, says, version: 6, changes })
  const paid = (id: string, payee: string, category: string) => ({ what: "transaction", id, name: payee, facts: [{ label: "Category", before: "Not filed", after: category }], was: {}, is: {} })
  const claude = { kind: "assistant", name: "Claude" } as const, you = { kind: "you" } as const
  const all = [
    did(at(9), you, "Deleted a transaction.", [{ what: "transaction", id: "0", name: "Café Lune", facts: [{ label: "Payee", before: "Café Lune" }, { label: "Amount", before: "-$8.00" }], was: {} }]),
    did(at(10), claude, "Claude filed Corner Grocer.", [paid("1", "Corner Grocer", "Groceries")]), did(at(10, 60), claude, "Claude filed City Transit.", [paid("2", "City Transit", "Transport")]),
    did(at(10, 2000), claude, "Claude filed Book Nook.", [paid("3", "Book Nook", "Gifts")]), did(at(10, 3000), { kind: "import" }, "Added 3.")
  ]
  const look = (who: Parameters<typeof lookedBack>[1]["who"] = "everything", search = "", most = 100) => lookedBack(all, { who, search, most }, 10 as Days.Day, dayOf)
  const lines = (of: ReturnType<typeof look>) => of.days.flatMap((d) => d.lines.map((l) => l.says))

  it("is by day, newest first, with what an assistant did in one go on one line", () => {
    expect(look().days.map((d) => [d.name, d.lines.map((l) => [l.who, l.says])])).toEqual([
      ["Today", [["Import", "Added 3."], ["Claude", "Filed Book Nook."], ["Claude", "Made 2 changes"]]], ["Yesterday", [["You", "Deleted a transaction."]]]
    ])
    expect(look().days[0]!.lines[2]!.parts.map((p) => p.says)).toEqual(["Filed City Transit.", "Filed Corner Grocer."])
  })
  it("shows whose were picked, and finds a payee, a category or an amount in what was changed", () => {
    expect(lines(look("brought"))).toEqual(["Added 3."])
    expect(lines(look("you"))).toEqual(["Deleted a transaction."])
    expect(lines(look("everything", "cafe 8.00"))).toEqual(["Deleted a transaction."])
    expect(lines(look("assistant", "gifts"))).toEqual(["Filed Book Nook."])
    expect(lines(look("everything", "nobody"))).toEqual([])
  })
  it("shows some at a time", () => {
    const some = look("everything", "", 2)
    expect([lines(some).length, some.hasMore, look().hasMore]).toEqual([2, true, false])
  })
  it("says many changes in short", () => {
    expect(inShort([...all[1]!.changes, ...all[2]!.changes, ...all[0]!.changes])).toBe("Changed 2 transactions and removed the transaction “Café Lune”.")
  })
})

describe("the activity's file", () => {
  const entry: ActivityEntry = { id: "00000000-0000-4000-8000-000000000001" as never, at: 1 as Moment, actions: ["a/b"], by: { kind: "assistant" }, says: "One\nmore", version: 6, changes: [{ what: "account", id: "x", name: "Y", facts: [], is: { a: 1 } }] }
  it("has a line for each, and passes over one it can't read", () => {
    expect(readLine(writeLine(entry))).toEqual([entry])
    expect([...readLine("{\"id\":"), ...readLine("{}"), ...readLine("4")]).toEqual([])
  })
  it("is added to without touching what's there, even after a line that was cut short, and only its owner can open it", async () => {
    const folder = await mkdtemp(join(tmpdir(), "financy-activity-")), path = join(folder, "activity", "activity.jsonl"), log = activityIn(nodeLines(path))
    try {
      expect(await log.read()).toEqual([])
      await log.add([entry])
      if (process.platform !== "win32") expect((await stat(path)).mode & 0o777).toBe(0o600)
      await writeFile(path, `${await readFile(path, "utf8")}{"id":"cut`)
      await Promise.all([log.add([entry]), log.add([entry])])
      expect(await log.read()).toEqual([entry, entry, entry])
      await log.add([{ ...entry, at: 2 as Moment }])
      await log.forget((e) => e.at === 1)
      expect(await log.read()).toEqual([{ ...entry, at: 2 }])
      // What it can't read isn't its to throw away.
      expect(await readFile(path, "utf8")).toContain("{\"id\":\"cut\n")
      await log.clear()
      await expect(readFile(path)).rejects.toThrow()
    } finally {
      await rm(folder, { recursive: true, force: true })
    }
  })
  it("keeps 12 months", () => {
    const now = 800_000_000 as Moment
    expect(now - keptSince(now)).toBe(365 * 86_400)
    const recent = { ...entry, at: now }
    expect([entry, recent].map(isOver([entry, recent], now))).toEqual([true, false])
    expect(isOver([recent], (now + 400 * 86_400) as Moment)(recent)).toBe(false)
  })
})
