import { Result } from "effect"
import { isOn, isTool, onlyLooks, type Switch, switchFor, type ToolName, wordsOf } from "../../contexts/assistance/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { readArguments } from "./arguments.ts"
import { type Answer, type Asked, turnedOff } from "./tool.ts"
import { tools } from "./tools/index.ts"
import { withoutNumbers } from "./words.ts"

/* One call by an assistant, from what it sent to what there is to say. */

export type Called =
  | { readonly kind: "answered"; readonly tool: ToolName; readonly answer: Answer }
  | { readonly kind: "refused"; readonly text: string }
  /** Its switch is off, which the person can be asked about. */
  | { readonly kind: "off"; readonly tool: ToolName; readonly which: Switch; readonly text: string }

/** A tool that could have changed something says that it didn't. */
export const withNothingChanged = (tool: ToolName, why: string): string =>
  onlyLooks(tool) || /\b[Nn]othing (was )?\w+( up)?\.$/.test(why) ? why : `${why} Nothing was ${tool === "set_up_mortgage" ? "set up" : tool.startsWith("add_") && wordsOf(tool).kind === "adds" ? "added" : "changed"}.`

/**
 * Without the account numbers that are typed into names of what's scheduled, or of a biller's lines and meters. It's done here for every answer and
 * refusal, so no tool has to think of it.
 */
const withoutTheirNumbers = ({ billing, scheduling }: Household, text: string): string =>
  [...scheduling.items, ...billing.flatMap(({ template }) => (template ? [...template.lines, ...template.meters] : []))].map((n) => n.name)
    // An answer that's JSON has a quote in a name written another way.
    .flatMap((name) => [name, JSON.stringify(name).slice(1, -1)])
    .filter((name) => withoutNumbers(name) !== name).toSorted((a, b) => b.length - a.length)
    .reduce((so, name) => so.replaceAll(name, () => withoutNumbers(name)), text)

export const callTool = (name: string, sent: unknown, asked: Asked): Called => {
  const tool = isTool(name) ? tools[name] : undefined
  if (!isTool(name) || !tool) return { kind: "refused", text: `There's no tool called ${name}.` }
  const which = switchFor(name)
  if (which && !isOn(asked.household.assistance, which)) return { kind: "off", tool: name, which, text: turnedOff(asked.household, which) }
  const { answer, takes } = tool
  const refused = (why: string): Called => ({ kind: "refused", text: withoutTheirNumbers(asked.household, withNothingChanged(name, why)) })
  return Result.match(readArguments(takes, sent), {
    onFailure: refused,
    onSuccess: (given) => Result.match(answer(given as never, asked), {
      onFailure: ({ message }) => refused(message),
      onSuccess: (made): Called => ({ kind: "answered", tool: name, answer: { ...made, text: withoutTheirNumbers(asked.household, made.text) } })
    })
  })
}
