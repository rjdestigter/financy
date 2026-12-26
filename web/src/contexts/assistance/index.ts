import { Schema } from "effect"
import { Moment, PartId } from "../../shared-kernel/index.ts"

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

/** The two switches, both off to begin with, and what assistants have done, oldest first. */
export const Assistance = Schema.Struct({
  mayRead: opt(Schema.Boolean),
  mayChange: opt(Schema.Boolean),
  activity: opt(Schema.Array(AssistantActivity))
})
export type Assistance = typeof Assistance.Type
