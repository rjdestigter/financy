import { describe, expect, it } from "vitest"
import {
  allowedBy, alwaysAllowed, type Assistance, askedFor, askedToDelete, deleteAnswered, didWords, handleAssistance, isQuiet, mostKept, noQuestions, notNow, onlyLooks, questionWords, standing, switchFor, toolNames, wordsOf
} from "../src/contexts/assistance/index.ts"
import type { Moment, PartId } from "../src/shared-kernel/index.ts"

const at = (minutes: number): Moment => 700_000_000 + minutes * 60 as Moment
let made = 0
const did = (a: Assistance, tool: string, minutes: number, assistant?: string): Assistance =>
  handleAssistance(a, { kind: "remember", id: `did ${++made}` as PartId, tool, at: at(minutes), assistant })
const historyOf = ({ activity = [] }: Assistance) => activity

describe("what an assistant can do", () => {
  it("has 48 tools, each with words for the switches and for the history", () => {
    expect(toolNames).toHaveLength(48)
    for (const t of toolNames) {
      expect(wordsOf(t).may, t).not.toBe("")
      expect(didWords(t), t).not.toBe(didWords("gone_since"))
      if (switchFor(t)) expect(wordsOf(t).askedTo, t).toBeDefined()
    }
  })
  it("needs a switch for eleven that show money and twenty-two that change what's recorded", () => {
    expect(toolNames.filter((t) => switchFor(t) === "reading")).toHaveLength(11)
    expect(toolNames.filter((t) => switchFor(t) === "changing")).toHaveLength(22)
    expect(toolNames.filter((t) => switchFor(t) === undefined && onlyLooks(t))).toHaveLength(5)
    expect(allowedBy("reading").length + alwaysAllowed.length).toBeGreaterThan(20)
  })
  it("starts with both switches off, and turning one off leaves no trace", () => {
    const on = handleAssistance({}, { kind: "allow", which: "changing", isOn: true })
    expect(on).toEqual({ mayChange: true })
    expect(handleAssistance(on, { kind: "allow", which: "changing", isOn: false })).toEqual({})
  })
})

describe("what assistants have done", () => {
  it("tells looks close together as one", () => {
    const a = [0, 2, 4].reduce((so, m) => did(so, "get_budget", m, "Claude"), {} as Assistance)
    expect(historyOf(a)).toMatchObject([{ tool: "get_budget", times: 3, since: at(0), at: at(4), changed: false, assistant: "Claude" }])
  })
  it("keeps apart looks by another assistant, and ones more than five minutes later", () => {
    const a = did(did(did({}, "get_budget", 0, "Claude"), "get_budget", 1, "ChatGPT"), "get_budget", 6, "Claude")
    expect(historyOf(a)).toHaveLength(3)
  })
  it("keeps every change, and only the newest 200 things", () => {
    const a = Array.from({ length: 250 }, (_, i) => i).reduce((so, i) => did(so, "set_balance", i), {} as Assistance)
    expect(historyOf(a)).toHaveLength(mostKept)
    expect(historyOf(a)[0]?.at).toBe(at(50))
  })
  it("puts cleared entries back before the ones since", () => {
    const a = did(did({}, "set_balance", 0), "mark_paid", 1), cleared = historyOf(a)
    const since = did(handleAssistance(a, { kind: "clearHistory" }), "set_budget_plan", 2)
    expect(historyOf(since)).toHaveLength(1)
    expect(historyOf(handleAssistance(since, { kind: "putHistoryBack", cleared })).map((x) => x.tool)).toEqual(["set_balance", "mark_paid", "set_budget_plan"])
  })
})

describe("the app's questions", () => {
  it("asks once for each switch, about the newest call", () => {
    const q = askedFor(askedFor(noQuestions, "get_budget", "Claude", at(0)), "get_balances", undefined, at(1))
    expect(q.switches.map(questionWords)).toEqual(["An assistant asked to see your balances."])
    expect(askedFor(q, "mark_paid", "Claude", at(1)).switches).toHaveLength(2)
  })
  it("lets a question go after 15 minutes, and once its switch is on", () => {
    const q = askedFor(noQuestions, "get_budget", "Claude", at(0))
    expect(standing(q, { assistance: {}, now: at(14) }).switches).toHaveLength(1)
    expect(standing(q, { assistance: {}, now: at(15) }).switches).toEqual([])
    expect(standing(q, { assistance: { mayRead: true }, now: at(1) }).switches).toEqual([])
  })
  it("asks nothing for an hour after Not now", () => {
    const q = notNow(askedFor(noQuestions, "get_budget", "Claude", at(0)), "reading", at(1))
    expect(q.switches).toEqual([])
    expect(isQuiet(q, "reading", at(31))).toBe(true)
    expect(askedFor(q, "get_budget", "Claude", at(31)).switches).toEqual([])
    expect(askedFor(q, "mark_paid", "Claude", at(31)).switches).toHaveLength(1)
    expect(askedFor(q, "get_budget", "Claude", at(62)).switches).toHaveLength(1)
  })
  it("asks once about each transaction to delete", () => {
    const one = { about: "row", assistant: "Claude", at: at(0), what: "was" }, q = askedToDelete(askedToDelete(noQuestions, one), { ...one, what: "is" })
    expect(q.deletes.map((d) => d.what)).toEqual(["is"])
    expect(deleteAnswered(q, "row").deletes).toEqual([])
  })
})
