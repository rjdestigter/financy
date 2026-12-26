import { Schema } from "effect"
import { Moment, type PartId as Id, PartId } from "../../shared-kernel/index.ts"
import { isTool, onlyLooks } from "./tools.ts"

/* What assistants did, for the person to look back on. */

const opt = Schema.optionalKey

/** What an assistant looked at or changed. Never an amount, a payee or an account. */
export const AssistantActivity = Schema.Struct({
  id: PartId,
  tool: Schema.String,
  changed: Schema.Boolean,
  at: Moment,
  assistant: opt(Schema.String),
  times: opt(Schema.Int),
  since: opt(Moment)
})
export type AssistantActivity = typeof AssistantActivity.Type

/** The two switches, both off to begin with, and what assistants have done, oldest first. */
export const Assistance = Schema.Struct({
  mayRead: opt(Schema.Boolean),
  mayChange: opt(Schema.Boolean),
  activity: opt(Schema.Array(AssistantActivity))
})
export type Assistance = typeof Assistance.Type

export const mostKept = 200
/** In seconds: looks closer together than this are told as one. */
const oneLookWithin = 5 * 60

const newest = (all: ReadonlyArray<AssistantActivity>): ReadonlyArray<AssistantActivity> => all.slice(-mostKept)

export interface Done {
  readonly id: Id
  readonly tool: string
  readonly at: Moment
  readonly assistant?: string | undefined
}

/** The history with one more thing in it. The same assistant looking at the same thing again soon after is one entry that counts them. */
export const remember = (all: ReadonlyArray<AssistantActivity>, { assistant, at, id, tool }: Done): ReadonlyArray<AssistantActivity> => {
  const isLook = isTool(tool) && onlyLooks(tool), who = assistant === undefined ? {} : { assistant }
  const before = isLook ? all.findLast((a) => a.tool === tool && a.assistant === assistant && !a.changed) : undefined
  if (!before || Math.abs(at - before.at) > oneLookWithin) return newest([...all, { id, tool, changed: !isLook, at, ...who }])
  return newest([...all.filter((a) => a !== before), { ...before, at, times: (before.times ?? 1) + 1, since: before.since ?? before.at }])
}

/** The history with entries that were cleared before the ones since. */
export const putBack = (cleared: ReadonlyArray<AssistantActivity>, since: ReadonlyArray<AssistantActivity>): ReadonlyArray<AssistantActivity> => {
  const have = new Set(since.map((a) => a.id))
  return newest([...cleared.filter((a) => !have.has(a.id)), ...since])
}
