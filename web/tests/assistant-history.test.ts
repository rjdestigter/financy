import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { clearHistory, whatTheyDid } from "../src/application/assistant/history.ts"
import { handleAssistance, questionMeans } from "../src/contexts/assistance/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import type { Day, Moment, PartId } from "../src/shared-kernel/index.ts"
import { d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* What assistants did, as Settings shows it. */

const today = d("2026-12-07"), dayLong = 86_400
const at = (day: Day, hour: number): Moment => (day - today) * dayLong + hour * 3_600 as Moment
const dayOf = (at: Moment): Day => today + Math.floor(at / dayLong) as Day
const did = (...all: ReadonlyArray<readonly [tool: string, at: Moment, assistant?: string]>): Household => ({
  ...demo(), assistance: all.reduce((so, [tool, at, assistant], i) => handleAssistance(so, { kind: "remember", id: `did ${i}` as PartId, tool, at, assistant }), {})
})

describe("what assistants have done, read back", () => {
  it("is by day, the newest first, with a name for each day", () => {
    const h = did(["get_balances", at(d("2025-12-30"), 9), "Claude"], ["add_receipt", at(d("2026-11-02"), 9), "Claude"], ["get_balances", at(d("2026-12-06"), 9)], ["get_balances", at(today, 9), "Claude"], ["add_receipt", at(today, 10), "Claude"])
    const days = whatTheyDid(h, 10, today, dayOf)
    expect(days.map((x) => [x.name, x.did.length])).toEqual([["Today", 2], ["Yesterday", 1], ["Nov 2", 1], ["Dec 30, 2025", 1]])
    expect(days[0]!.did.map((x) => [x.says.startsWith("Claude "), x.isLook])).toEqual([[true, false], [true, true]])
    expect(whatTheyDid(h, 3, today, dayOf).map((x) => x.name)).toEqual(["Today", "Yesterday"])
  })

  it("says how often it looked, and from when", () => {
    const h = did(["get_balances", at(today, 9), "Claude"], ["get_balances", at(today, 9) + 60 as Moment, "Claude"], ["get_balances", at(today, 9) + 120 as Moment, "Claude"])
    expect(whatTheyDid(h, 10, today, dayOf)[0]!.did).toEqual([{ id: expect.any(String), says: "Claude looked at your balances, 3 times", isLook: true, at: at(today, 9) + 120, since: at(today, 9) }])
  })

  it("is empty once it's cleared", () => {
    const h = did(["get_balances", at(today, 9)])
    expect(whatTheyDid(Result.getOrThrow(change(h, clearHistory.command)), 10, today, dayOf)).toEqual([])
  })
})

it("a question says what the switch would allow, to any assistant", () => {
  const ask = (which: "reading" | "changing") => questionMeans({ which, tool: "get_balances", assistant: "Claude", at: at(today, 9) })
  expect(ask("reading")).toMatch(/^Turning on “Let assistants see balances.*lets any assistant you connect see them, and your pay, mortgage, investments and retirement plan\..*goes to its provider\.$/)
  expect(ask("changing")).toMatch(/lets any assistant you connect .+, .+ and .+ when you ask\..*nothing is paid or moved at your bank\.$/)
})
