import { Result } from "effect"
import { beforeEach, describe, expect, it, vi } from "vitest"
import { createActor, waitFor } from "xstate"
import {
  clearable, dayOfMonth, day as aDay, type Given, group, inputSchema, listOf, money, needed, oneOf, phrases, readArguments, type Takes, text, whole
} from "../src/application/assistant/arguments.ts"
import { catalogue } from "../src/application/assistant/catalogue.ts"
import { type Desk, openDesk } from "../src/application/assistant/desk.ts"
import { fingerprintOf } from "../src/application/assistant/relay.ts"
import { requestIn } from "../src/application/assistant/request.ts"
import type { Documents } from "../src/application/documents.ts"
import { canUndo, type SessionEvent, sessionMachine } from "../src/application/session.ts"
import { type Assistance, onlyLooks, switchFor, switchNames, toolNames, type ToolName } from "../src/contexts/assistance/index.ts"
import type { Household } from "../src/contexts/household/index.ts"
import { findAccount } from "../src/contexts/ledger/index.ts"
import type { Cents, EntryId, Moment } from "../src/shared-kernel/index.ts"
import { allowing, call, shown } from "./support/assistant.ts"
import { d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

const h = demo(), reading = allowing(h, { reading: true })

describe("what a tool takes", () => {
  const read = <T extends Takes>(takes: T, sent: unknown): Given<T> | string => Result.match(readArguments(takes, sent), { onFailure: (why) => why, onSuccess: (given) => given })

  it.each([[1250.5, 125_050], ["1,250.50", 125_050], ["$1,250.50", 125_050], ["-$5", -500], ["−5.10", -510], [0.1 + 0.2, 30]])("reads %s as money to the cent", (sent, cents) => {
    expect(read({ amount: money() }, { amount: sent })).toEqual({ amount: cents })
  })
  it.each([["lots"], [1e17], [1_000_000_000.01], [true], ["1,2"], [Number.NaN]])("refuses %s as money, by the argument's name", (sent) => {
    expect(read({ amount: money() }, { amount: sent })).toMatch(/^`amount` should be/)
  })
  it("refuses days that aren't there", () => {
    expect(read({ date: aDay() }, { date: "2026-11-31" })).toBe("`date` should be a date like 2026-12-15.")
    expect(read({ date: aDay() }, { date: "2026-11-30" })).toEqual({ date: d("2026-11-30") })
  })
  it("says where in a list something is wrong", () => {
    const takes = { lines: listOf(needed(group({ name: needed(text()), amount: needed(money()) }))) }
    expect(read(takes, { lines: [{ name: "Milk", amount: 4 }, { name: "Eggs", amount: "x" }] })).toMatch(/^`lines\[1\]\.amount` should be/)
    expect(read(takes, { lines: [{ amount: 4 }] })).toBe("It needs `lines[0].name`.")
    expect(read(takes, { lines: "none" })).toBe("`lines` should be a list.")
  })
  it("takes null and nothing for left out, and an empty text only where it clears something", () => {
    const takes = { a: text(), b: clearable(), c: phrases("Words"), e: oneOf(["x", "y"]), f: whole("One", 1, 5), g: dayOfMonth("On") }
    expect(read(takes, { a: " ", b: " ", c: ["", "one"], e: null, g: "LAST" })).toEqual({ a: undefined, b: "", c: ["one"], e: undefined, f: undefined, g: "last" })
    expect(read(takes, { e: "z" })).toBe("`e` should be x or y.")
    expect(read(takes, { f: 6 })).toBe("`f` should be a whole number from 1 to 5.")
  })
  it("isn't fooled by what every object has", () => {
    expect(read({ constructor: text() }, {})).toEqual({ constructor: undefined })
  })
  it("lists what's needed", () => {
    expect(inputSchema({ id: needed(text("The id.")), on: aDay() })).toEqual({
      type: "object", required: ["id"], properties: { id: { type: "string", description: "The id." }, on: { type: "string", description: "yyyy-mm-dd" } }
    })
  })
})

describe("a tool that a switch allows", () => {
  const built = catalogue.tools.map((t) => t.name as ToolName)

  it("shows and changes nothing while its switch is off", () => {
    for (const t of built.filter((t) => switchFor(t))) {
      const { h: after, ok, text } = call(h, t)
      expect(ok, t).toBe(false)
      expect(text, t).toContain(`"${switchNames[switchFor(t)!]}" in the Financy app, under Settings → AI assistants.`)
      expect(after).toBe(h)
    }
  })
  it("is told of on the setup screen until that's done", () => {
    const settingUp: Household = { ...h, preferences: { ...h.preferences, setupPending: true } }
    expect(call(settingUp, "get_balances").text).toContain("on Financy's setup screen, under “What your assistant may do”")
  })
  it("changes nothing when it only looks", () => {
    for (const t of built.filter(onlyLooks)) expect(call(reading, t).h, t).toBe(reading)
  })
  it("isn't there when it's a name of something else", () => {
    expect(call(h, "toString" as ToolName).text).toBe("There's no tool called toString.")
  })
  it("gives no amount of the household's while reading is off", () => {
    // Every figure an account has, as it's printed.
    const figures = shown(reading, "get_balances").accounts.flatMap((a: { readonly balance: number }) => (a.balance === 0 ? [] : [String(Math.abs(a.balance))])) as ReadonlyArray<string>
    for (const t of ["get_finance_context", "get_setup_status", "list_items", "list_receipts", "find_regular_items"] as const) {
      const { ok, text } = call(h, t)
      expect(ok, t).toBe(true)
      for (const f of figures) expect(text, `${t} ${f}`).not.toMatch(new RegExp(`(?<![\\d.])${f.replace(".", "\\.")}(?![\\d.])`))
    }
  })
})

describe("the list a connector offers", () => {
  it("describes every tool, and says which only look", () => {
    for (const t of catalogue.tools) {
      expect(t.description.length, t.name).toBeGreaterThan(40)
      expect(t.annotations?.readOnlyHint === true, t.name).toBe(onlyLooks(t.name as ToolName))
    }
    expect(catalogue.tools.map((t) => t.name)).toEqual(toolNames.filter((t) => catalogue.tools.some((x) => x.name === t)))
  })
  it("has another fingerprint when a tool or a prompt changes, but not when it's only written in another order", () => {
    const { fingerprint, instructions, prompts, tools } = catalogue
    expect(fingerprint).toMatch(/^[0-9a-f]{1,16}$/)
    expect(fingerprintOf({ prompts, tools, instructions })).toBe(fingerprint)
    expect(fingerprintOf({ instructions, tools, prompts: prompts.slice(1) })).not.toBe(fingerprint)
    expect(fingerprintOf({ instructions, prompts, tools: tools.map((t, i) => (i === 0 ? { ...t, description: "Else" } : t)) })).not.toBe(fingerprint)
  })
  it("reads only what a connector sends", () => {
    expect(requestIn("{")).toBeUndefined()
    expect(requestIn("[]")).toBeUndefined()
    expect(requestIn("{\"tool\":1}")).toBeUndefined()
    expect(requestIn("{\"tool\":\"list_items\",\"relay\":0}")).toEqual({ kind: "tooOld" })
    expect(requestIn("{\"tool\":\"list_items\",\"client\":\"claude-ai\",\"relay\":2}")).toMatchObject({ kind: "call", tool: "list_items", assistant: "Claude" })
  })
})

// ── At the desk ─────────────────────────────────────────────────────────────────────────────────────────────────────

interface AtDesk {
  readonly desk: Desk
  readonly session: ReturnType<typeof open>["session"]
  readonly called: () => number
  readonly later: (minutes: number) => void
}
const open = (household: Household, save: (h: Household) => Promise<void> = async () => undefined) => ({
  session: createActor(sessionMachine, { input: { open: async () => household, save, putInPlace: async () => undefined, fileNow: async () => "same" as const, whatFollows: () => undefined } }).start()
})
const atDesk = (household: Household = h, save?: (h: Household) => Promise<void>, keepDocument: Documents["keep"] = async (_, as) => ({ as })): AtDesk => {
  const { session } = open(household, save)
  let n = 0, calls = 0, now = 700_000_000
  const desk = openDesk({
    session, today: () => d("2026-12-07"), dayOf: () => d("2026-12-07"), learnsRules: () => true, callForAttention: () => void calls++, keepDocument,
    fresh: () => ({ now: now as Moment, id: () => `00000000-0000-4000-9000-${String(++n).padStart(12, "0")}` })
  })
  return { desk, session, called: () => calls, later: (minutes) => void (now += minutes * 60) }
}
const ask = async ({ desk }: AtDesk, tool: string, given: object = {}, more: object = { client: "claude-ai", relay: 2 }) =>
  JSON.parse(await desk.answer(JSON.stringify({ tool, arguments: given, ...more }))) as { readonly ok: boolean; readonly text: string; readonly fingerprint: string }
const assistanceIn = ({ session }: AtDesk): Assistance => session.getSnapshot().context.household?.assistance ?? {}

describe("the desk", () => {
  beforeEach(() => void vi.useRealTimers())

  it("gives the list to a connector that asks for it", async () => {
    expect(JSON.parse(await atDesk().desk.answer("{\"list\":true,\"relay\":2}"))).toMatchObject({ ok: true, relay: 2, fingerprint: catalogue.fingerprint, instructions: catalogue.instructions })
  })
  it("answers, and says when the connector is out of date without naming an assistant", async () => {
    const at = atDesk(reading), told = await ask(at, "get_balances"), old = await ask(at, "get_balances", {}, {})
    expect(told).toMatchObject({ ok: true, fingerprint: catalogue.fingerprint })
    expect(old.text).toContain("(Note for the user: the Financy connector this assistant is running is out of date")
    expect(old.text).not.toMatch(/Claude/)
    expect(await ask(at, "get_balances", {}, { relay: 0 })).toMatchObject({ ok: false })
  })
  it("asks the person when a switch is off, and only they turn it on", async () => {
    const at = atDesk(), told = await ask(at, "get_budget")
    expect(told.ok).toBe(false)
    expect(told.text).toMatch(/Financy is asking them now/)
    expect(at.called()).toBe(1)
    await ask(at, "get_balances")
    expect(at.desk.now().questions.switches).toMatchObject([{ which: "reading", tool: "get_balances", assistant: "Claude" }])
    expect(assistanceIn(at).mayRead).toBeUndefined()
    at.desk.turnOn(at.desk.now().questions.switches[0]!)
    expect(assistanceIn(at).mayRead).toBe(true)
    expect(at.session.getSnapshot().context.undo?.of).toBe(`Turned on “${switchNames.reading}”. Let Claude know, and it can try again.`)
    at.desk.look()
    expect(at.desk.now().questions.switches).toEqual([])
    expect((await ask(at, "get_balances")).ok).toBe(true)
  })
  it("asks about the household that's open, and never turns a switch on in another", async () => {
    const at = atDesk()
    await ask(at, "get_budget")
    const [asked] = at.desk.now().questions.switches
    at.session.send({ type: "adopt", household: { ...h } })
    await waitFor(at.session, (s) => s.context.opened === 2)
    at.desk.turnOn(asked!)
    expect([assistanceIn(at).mayRead, at.desk.now().questions.switches]).toEqual([undefined, []])
    await ask(at, "get_budget")
    at.desk.turnOn(at.desk.now().questions.switches[0]!)
    expect(assistanceIn(at).mayRead).toBe(true)
  })
  it("asks nothing more for an hour after Not now", async () => {
    const at = atDesk()
    await ask(at, "get_budget")
    at.desk.leaveOff(at.desk.now().questions.switches[0]!)
    at.later(30)
    expect((await ask(at, "get_budget")).text).toMatch(/chose Not now/)
    expect(at.desk.now().questions.switches).toEqual([])
    at.later(31)
    await ask(at, "get_budget")
    expect(at.desk.now().questions.switches).toHaveLength(1)
  })
  it("remembers what was looked at, and nothing for what was refused", async () => {
    const at = atDesk(reading)
    await ask(at, "get_budget")
    await ask(at, "get_budget")
    await ask(at, "get_budget", { month: "2026-13" })
    expect(assistanceIn(at).activity).toMatchObject([{ tool: "get_budget", times: 2, assistant: "Claude", changed: false }])
  })
  it("works a bill out again when the household changed while its document was copied", async () => {
    const sent = { biller: "Telus", date: "2026-11-26", total: 243.5, document: "/made/up.pdf", lines: [{ name: "Internet 1 Gbps", amount: 85 }, { name: "Mobile, 2 lines", amount: 115 }, { name: "Phone payment", amount: 33.5 }, { name: "GST", amount: 10 }] }
    const billOf = ({ session }: AtDesk) => JSON.stringify(session.getSnapshot().context.household).includes("2026-11-26.pdf")
    let copies = 0
    const meanwhile = (what: (at: AtDesk) => void) => {
      const at: AtDesk = atDesk(h, undefined, async (_, as) => {
        copies++
        what(at)
        return { as }
      })
      return at
    }
    const other = meanwhile(({ session }) => session.send({ type: "change", command: { domain: "assistance", command: { kind: "allow", which: "reading", isOn: true } }, says: "" }))
    expect(await ask(other, "add_bill", sent)).toMatchObject({ ok: true })
    expect([copies, billOf(other), assistanceIn(other).mayRead]).toEqual([1, true, true])

    const telus = h.scheduling.items.find((i) => i.name === "Telus")!.id
    const gone = meanwhile(({ session }) => session.send({ type: "change", command: { domain: "scheduling", command: { kind: "removeItems", items: [telus] } }, says: "" }))
    expect(await ask(gone, "add_bill", sent)).toMatchObject({ ok: false, text: expect.stringContaining("Nothing was added.") })
    expect([billOf(gone), assistanceIn(gone).activity]).toEqual([false, undefined])

    // Never in another household, though it has the same biller.
    const another = meanwhile(({ session }) => session.send({ type: "adopt", household: { ...h } }))
    expect(await ask(another, "add_bill", sent)).toMatchObject({ ok: false, text: expect.stringMatching(/^Financy opened another copy of the household while .* Nothing was added\.$/) })
    expect(billOf(another)).toBe(false)

    const over = meanwhile(({ session }) => session.send({ type: "startOver" }))
    expect(await ask(over, "add_bill", sent)).toMatchObject({ ok: false, text: expect.stringContaining("no household") })
  })
  it("goes by the name its copy got, when another document had the one it wanted", async () => {
    let copies = 0
    const at = atDesk(h, undefined, async () => ({ as: `telus/2026-11-26-${++copies + 1}.pdf` }))
    const sent = { biller: "Telus", date: "2026-11-26", total: 243.5, document: "/made/up.pdf", lines: [{ name: "Internet 1 Gbps", amount: 243.5 }] }
    expect(await ask(at, "add_bill", sent)).toMatchObject({ ok: true })
    const bills = at.session.getSnapshot().context.household!.billing.flatMap((b) => b.received ?? [])
    expect([copies, bills.filter((b) => b.document !== undefined).map((b) => b.document)]).toEqual([1, ["telus/2026-11-26-2.pdf"]])
  })
  it("refuses what a tool doesn't take, and dates that aren't whole", async () => {
    const at = atDesk(allowing(h, { changing: true }))
    expect((await ask(at, "update_mortgage", { extra: { amount: 1500, frequency: "once", date: "2026-12-07" } })).text).toMatch(/^`extra\.date` isn't something this takes there: it takes .*`startDate`/)
    for (const date of ["2026-1-5", "0001-01-01", "2026-02-30"]) expect((await ask(at, "record_transaction", { amount: 1, account: "Everyday Chequing", date })).text).toContain("`date` should be a date like 2026-12-15.")
  })
  it("answers one call at a time, however many come at once", async () => {
    const at = atDesk(reading), all = await Promise.all(Array.from({ length: 5 }, () => ask(at, "get_balances")))
    expect(all.every((a) => a.ok)).toBe(true)
    expect(assistanceIn(at).activity).toMatchObject([{ times: 5 }])
  })
  it("doesn't pass on what went wrong inside, which can have a figure in it", async () => {
    const { session } = open(reading), said = vi.spyOn(console, "error").mockImplementation(() => undefined), wrong = new RangeError("123.45 is too much")
    const desk = openDesk({ session, today: () => { throw wrong }, dayOf: () => d("2026-12-07"), learnsRules: () => true, keepDocument: async (_, as) => ({ as }), callForAttention: () => undefined, fresh: () => ({ now: 0 as Moment, id: () => "x" }) })
    const told = JSON.parse(await desk.answer("{\"tool\":\"list_items\",\"relay\":2}")) as { readonly ok: boolean; readonly text: string }
    expect([told.ok, told.text.includes("123.45"), said.mock.calls]).toEqual([false, false, [[wrong]]])
    said.mockRestore()
  })
  it("says so when there's no household, or it can't be read", async () => {
    const { session } = { session: createActor(sessionMachine, { input: { open: async () => undefined, save: async () => undefined, putInPlace: async () => undefined, fileNow: async () => "same" as const, whatFollows: () => undefined } }).start() }
    const desk = openDesk({ session, today: () => d("2026-12-07"), dayOf: () => d("2026-12-07"), learnsRules: () => true, callForAttention: () => undefined, keepDocument: async (_, as) => ({ as }), fresh: () => ({ now: 0 as Moment, id: () => "x" }) })
    expect(JSON.parse(await desk.answer("{\"tool\":\"list_items\",\"relay\":2}"))).toMatchObject({ ok: false, text: "There's no household in Financy yet. The user sets one up in the app's own window first." })
  })
})

describe("a run of changes by one assistant", () => {
  const chequing = h.ledger.accounts[0]!
  let n = 0
  const setTo = (amount: number, by: string | undefined): SessionEvent => ({
    type: "assisted", by, did: `set ${chequing.name}.`,
    command: { domain: "ledger", command: { kind: "setKnownBalance", account: chequing.id, adjustment: `adjusted ${++n}` as EntryId, today: d("2026-12-07"), known: { amount: amount as Cents, day: d("2026-12-07") } } }
  })
  const started = async () => {
    const { session } = open(h)
    await vi.waitFor(() => expect(session.getSnapshot().matches("ready")).toBe(true))
    return { session, now: () => session.getSnapshot(), balance: () => findAccount(session.getSnapshot().context.household!.ledger, chequing.id)!.known.amount }
  }

  it("is undone all at once", async () => {
    const { balance, now, session } = await started(), before = balance()
    for (const amount of [1, 2, 3]) session.send(setTo(amount, "Claude"))
    expect(balance()).toBe(3)
    session.send({ type: "undo" })
    expect(balance()).toBe(before)
    expect(canUndo(now().context)).toBe(false)
  })
  it("ends when the person or another assistant changes something", async () => {
    const { balance, session } = await started()
    session.send(setTo(1, "Claude"))
    session.send(setTo(2, "ChatGPT"))
    session.send({ type: "undo" })
    expect(balance()).toBe(1)
  })
})
