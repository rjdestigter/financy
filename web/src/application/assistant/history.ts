import { type AssistantActivity, didWords, nameOf } from "../../contexts/assistance/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { type Day, Days, type Moment } from "../../shared-kernel/index.ts"
import type { Dealt } from "../dealing.ts"

/* What assistants did, as a person reads it back: the newest first, by day. */

export interface DidOnDay {
  readonly day: Day
  /** "Today", "Yesterday", "Dec 5", with the year when it isn't this one. */
  readonly name: string
  readonly did: ReadonlyArray<{ readonly id: string; readonly says: string; readonly isLook: boolean; readonly at: Moment; readonly since?: Moment }>
}

const dayName = (day: Day, today: Day): string =>
  day === today ? "Today" : day === today - 1 ? "Yesterday" : Days.civil(day).year === Days.civil(today).year ? Days.monthDay(day) : Days.mediumDate(day)

/** "Claude looked at your balances, 4 times" */
const saysOf = ({ assistant, times = 1, tool }: AssistantActivity): string => `${nameOf(assistant)} ${didWords(tool)}${times > 1 ? `, ${times} times` : ""}`

/** The newest `most`, by the day they were on. */
export const whatTheyDid = ({ assistance: { activity = [] } }: Household, most: number, today: Day, dayOf: (at: Moment) => Day): ReadonlyArray<DidOnDay> => {
  // Added in the order they were done, and a look that counts again moves to the end.
  const newest = activity.slice(-most).toReversed()
  return [...Map.groupBy(newest, (a) => dayOf(a.at))].map(([day, all]) => ({
    day, name: dayName(day, today), did: all.map((a) => ({ id: a.id, says: saysOf(a), isLook: !a.changed, at: a.at, ...(a.since === undefined ? {} : { since: a.since }) }))
  }))
}

export const clearHistory: Dealt = { command: { domain: "assistance", command: { kind: "clearHistory" } }, says: "Cleared the assistant history." }
