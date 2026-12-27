import { Result } from "effect"
import { callTool } from "../../src/application/assistant/calling.ts"
import type { ToolName } from "../../src/contexts/assistance/index.ts"
import { change, type Household } from "../../src/contexts/household/index.ts"
import { dateFromMoment, type Day, Days, type Moment } from "../../src/shared-kernel/index.ts"
import { d } from "./build.ts"

/* An assistant on the other end, for checks. */

export const allowing = (h: Household, which: { readonly reading?: boolean; readonly changing?: boolean }): Household =>
  ({ ...h, assistance: { ...h.assistance, ...(which.reading ? { mayRead: true } : {}), ...(which.changing ? { mayChange: true } : {}) } })

const dayOf = (at: Moment): Day => {
  const t = dateFromMoment(at)
  return Days.day(t.getUTCFullYear(), t.getUTCMonth() + 1, t.getUTCDate())
}

export interface Told {
  readonly ok: boolean
  readonly text: string
  /** The household after it. */
  readonly h: Household
  /** What the person reads. */
  readonly did: string | undefined
}
/** Never the same twice, as in the app. */
let ids = 0
export const call = (h: Household, tool: ToolName, sent: unknown = {}, on = "2026-12-07", learnsRules = true): Told => {
  const called = callTool(tool, sent, {
    household: h, today: d(on), dayOf, assistant: "Claude", learnsRules,
    fresh: { now: ((d(on) - d("2001-01-01")) * 86_400 + 43_200) as Moment, id: () => `00000000-0000-4000-8000-${String(++ids).padStart(12, "0")}` }
  })
  if (called.kind !== "answered") return { ok: false, text: called.text, h, did: undefined }
  const { change: made, text } = called.answer
  return { ok: true, text, did: made?.did, h: made ? Result.getOrThrow(change(h, made.command)) : h }
}
/** What a tool that shows figures answered. */
// eslint-disable-next-line @typescript-eslint/no-explicit-any
export const shown = (h: Household, tool: ToolName, sent: unknown = {}, on?: string): any => {
  const { ok, text } = call(h, tool, sent, on)
  if (!ok) throw new Error(text)
  return JSON.parse(text)
}
