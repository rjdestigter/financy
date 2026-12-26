import type { Moment } from "../../shared-kernel/index.ts"

/* Which assistants are there: their connectors speak up now and then, and one that doesn't any more has gone. */

/** When each was last heard from, by its name. The one without a name is under an empty one. */
export type Heard = ReadonlyMap<string, Moment>
export const nobody: Heard = new Map()

/** In seconds: two of a connector's checks and a little. */
const thereFor = 75

export const heardFrom = (heard: Heard, assistant: string | undefined, now: Moment): Heard => new Map([...heard, [assistant ?? "", now]])

export interface Presence {
  /** Their names, or undefined for one without. It's left out beside one with a name: that may be the same. */
  readonly there: ReadonlyArray<string | undefined>
  /** The one heard from last, when none is there now. */
  readonly last?: { readonly assistant: string | undefined; readonly at: Moment }
}
export const presence = (heard: Heard, now: Moment): Presence => {
  const there = [...heard].filter(([, at]) => now - at <= thereFor).map(([name]) => name), named = there.filter((n) => n !== "").toSorted()
  if (there.length > 0) return { there: named.length > 0 ? named : [undefined] }
  const last = [...heard].toSorted(([, a], [, b]) => b - a)[0]
  return { there: [], ...(last ? { last: { assistant: last[0] || undefined, at: last[1] } } : {}) }
}

/** "3 minutes ago", for something in the last day or so. */
const ago = (seconds: number): string => {
  const [n, unit] = seconds < 3600 ? [Math.max(1, Math.round(seconds / 60)), "minute"] : seconds < 86_400 ? [Math.round(seconds / 3600), "hour"] : [Math.round(seconds / 86_400), "day"]
  return `${n} ${unit}${n === 1 ? "" : "s"} ago`
}

/** "Claude and Cursor are connected.", or that none is and which one was. */
export const presenceWords = (heard: Heard, now: Moment): string => {
  const { last, there } = presence(heard, now)
  if (there.length === 1) return `${there[0] ?? "An assistant"} is connected.`
  if (there.length > 1) return `${there.slice(0, -1).join(", ")} and ${there.at(-1)} are connected.`
  return `No assistant is connected.${last ? ` ${last.assistant ?? "One"} was, ${ago(now - last.at)}.` : ""}`
}
