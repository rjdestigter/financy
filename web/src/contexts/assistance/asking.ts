import type { Moment } from "../../shared-kernel/index.ts"
import { type Assistance } from "./activity.ts"
import { allowedBy, isOn, type Switch, switchFor, switchNames } from "./switches.ts"
import { type ToolName, wordsOf } from "./tools.ts"
import { nameOf } from "./who.ts"

/*
 * The app's own questions to the person: an assistant wanted something that a switch doesn't allow, or wants a transaction deleted. Only the person
 * answers them, in the window. They're about now, so they're never saved.
 */

export interface SwitchQuestion {
  readonly which: Switch
  readonly tool: ToolName
  readonly assistant: string | undefined
  readonly at: Moment
}
export interface DeleteQuestion<T> {
  /** What it's about, one question for each. */
  readonly about: string
  readonly assistant: string | undefined
  readonly at: Moment
  /** What was there when it was asked. */
  readonly what: T
}
export interface Questions<T> {
  readonly switches: ReadonlyArray<SwitchQuestion>
  readonly deletes: ReadonlyArray<DeleteQuestion<T>>
  /** Until when each switch isn't asked about, after "Not now". */
  readonly quiet: Partial<Readonly<Record<Switch, Moment>>>
}
export const noQuestions: Questions<never> = { switches: [], deletes: [], quiet: {} }

/** In seconds. */
const goesAfter = 15 * 60, quietFor = 60 * 60

/** The questions that still stand: not for long, and not once the switch is on. */
export const standing = <T>(q: Questions<T>, { assistance, now }: { readonly assistance: Assistance; readonly now: Moment }): Questions<T> => {
  const isRecent = ({ at }: { readonly at: Moment }): boolean => now - at < goesAfter
  const switches = q.switches.filter((s) => isRecent(s) && !isOn(assistance, s.which)), deletes = q.deletes.filter(isRecent)
  return switches.length === q.switches.length && deletes.length === q.deletes.length ? q : { ...q, switches, deletes }
}

export const isQuiet = ({ quiet }: Questions<unknown>, which: Switch, now: Moment): boolean => now < (quiet[which] ?? -Infinity)

/** With a question about the switch a tool needs. A newer one takes the older one's place; none is put within an hour of "Not now". */
export const askedFor = <T>(q: Questions<T>, tool: ToolName, assistant: string | undefined, now: Moment): Questions<T> => {
  const which = switchFor(tool), one = which && { which, tool, assistant, at: now }
  if (!one || isQuiet(q, one.which, now)) return q
  return { ...q, switches: q.switches.some((s) => s.which === which) ? q.switches.map((s) => (s.which === which ? one : s)) : [...q.switches, one] }
}
export const notNow = <T>(q: Questions<T>, which: Switch, now: Moment): Questions<T> =>
  ({ ...q, switches: q.switches.filter((s) => s.which !== which), quiet: { ...q.quiet, [which]: now + quietFor as Moment } })

export const askedToDelete = <T>(q: Questions<T>, one: DeleteQuestion<T>): Questions<T> =>
  ({ ...q, deletes: q.deletes.some((d) => d.about === one.about) ? q.deletes.map((d) => (d.about === one.about ? one : d)) : [...q.deletes, one] })
export const deleteAnswered = <T>(q: Questions<T>, about: string): Questions<T> => ({ ...q, deletes: q.deletes.filter((d) => d.about !== about) })

/** "Claude asked to see your balances." From the tool alone, so an assistant can't put words in the app's question. */
export const questionWords = ({ assistant, tool }: SwitchQuestion): string => `${nameOf(assistant)} asked to ${wordsOf(tool).askedTo ?? "use Financy"}.`

/** What turning the switch on allows. The name an assistant gives can't be checked, and the switch is for all of them, so it says so. */
export const questionMeans = ({ which }: SwitchQuestion): string => {
  const all = allowedBy(which), what = which === "reading"
    ? "see them, and your pay, mortgage, investments and retirement plan. What it sees becomes part of your conversation with it, so it goes to its provider."
    : `${all.slice(0, -1).join(", ")} and ${all.at(-1)} when you ask. Each change shows here with Undo, and nothing is paid or moved at your bank.`
  return `Turning on “${switchNames[which]}” lets any assistant you connect ${what}`
}
