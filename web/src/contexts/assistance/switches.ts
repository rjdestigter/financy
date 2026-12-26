import type { Assistance } from "./activity.ts"
import { type ToolName, toolNames, tools, wordsOf } from "./tools.ts"

/* The two switches a person has over every assistant at once. Both are off to begin with. */

export type Switch = "reading" | "changing"

export const switchNames: Readonly<Record<Switch, string>> = {
  reading: "Let assistants see balances, transactions and the budget",
  changing: "Let assistants make changes you ask for"
}
export const switchMeans: Readonly<Record<Switch, string>> = {
  reading: "Your assistant can look at your balances, transactions, budget, pay, mortgage, investments and retirement plan. What it sees becomes part of your chat with it, so it goes to the company that makes the assistant. Looking never changes anything.",
  changing: "Your assistant can change what Financy has recorded when you ask it to, like marking a bill paid or filing a transaction. Each change shows in Financy with Undo. Nothing is ever paid or moved at your bank."
}

/** The switch a tool needs, if any. */
export const switchFor = (tool: ToolName): Switch | undefined => {
  const { kind } = tools[tool]
  return kind === "sees" ? "reading" : kind === "changes" ? "changing" : undefined
}
export const isOn = ({ mayChange, mayRead }: Assistance, which: Switch): boolean => (which === "reading" ? mayRead : mayChange) === true

/** All that a switch allows, one line each. Tools that come to the same are one line. */
export const allowedBy = (which: Switch): ReadonlyArray<string> => [...new Set(toolNames.filter((t) => switchFor(t) === which).map((t) => wordsOf(t).may))]
/** All that needs no switch. */
export const alwaysAllowed: ReadonlyArray<string> = toolNames.filter((t) => switchFor(t) === undefined).map((t) => wordsOf(t).may)
