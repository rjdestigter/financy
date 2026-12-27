import { Result } from "effect"
import { isOn, isTool, onlyLooks, type Switch, switchFor, type ToolName, wordsOf } from "../../contexts/assistance/index.ts"
import { readArguments } from "./arguments.ts"
import { type Answer, type Asked, turnedOff } from "./tool.ts"
import { tools } from "./tools/index.ts"

/* One call by an assistant, from what it sent to what there is to say. */

export type Called =
  | { readonly kind: "answered"; readonly tool: ToolName; readonly answer: Answer }
  | { readonly kind: "refused"; readonly text: string }
  /** Its switch is off, which the person can be asked about. */
  | { readonly kind: "off"; readonly tool: ToolName; readonly which: Switch; readonly text: string }

/** A tool that could have changed something says that it didn't. */
export const withNothingChanged = (tool: ToolName, why: string): string =>
  onlyLooks(tool) || /\b[Nn]othing (was )?\w+( up)?\.$/.test(why) ? why : `${why} Nothing was ${tool === "set_up_mortgage" ? "set up" : tool.startsWith("add_") && wordsOf(tool).kind === "adds" ? "added" : "changed"}.`

export const callTool = (name: string, sent: unknown, asked: Asked): Called => {
  const tool = isTool(name) ? tools[name] : undefined
  if (!isTool(name) || !tool) return { kind: "refused", text: `There's no tool called ${name}.` }
  const which = switchFor(name)
  if (which && !isOn(asked.household.assistance, which)) return { kind: "off", tool: name, which, text: turnedOff(asked.household, which) }
  const { answer, takes } = tool
  const refused = (why: string): Called => ({ kind: "refused", text: withNothingChanged(name, why) })
  return Result.match(readArguments(takes, sent), {
    onFailure: refused,
    onSuccess: (given) => Result.match(answer(given as never, asked), {
      onFailure: ({ message }) => refused(message),
      onSuccess: (made): Called => ({ kind: "answered", tool: name, answer: made })
    })
  })
}
