import { Option, Schema } from "effect"
import type { ActivityLog } from "../../application/activity/activity-log.ts"
import { ActivityEntry } from "../../contexts/activity/index.ts"

/** Text kept a line at a time, so adding to it never touches what's there. */
export interface KeptLines {
  readonly read: () => Promise<ReadonlyArray<string>>
  readonly add: (lines: ReadonlyArray<string>) => Promise<void>
  /** Takes these out, and leaves what else is there by then. */
  readonly remove: (lines: ReadonlyArray<string>) => Promise<void>
  readonly clear: () => Promise<void>
}

const decode = Schema.decodeUnknownOption(ActivityEntry)
/** A line that was cut short, or that a newer app wrote in its own way, is nothing. The others still count. */
export const readLine = (line: string): ReadonlyArray<ActivityEntry> => {
  try {
    return Option.match(decode(JSON.parse(line)), { onNone: () => [], onSome: (e) => [e] })
  } catch {
    return []
  }
}
export const writeLine = (entry: ActivityEntry): string => JSON.stringify(entry)

/** The activity, one entry on a line. */
export const activityIn = (kept: KeptLines): ActivityLog => ({
  read: async () => (await kept.read()).flatMap(readLine),
  add: (entries) => kept.add(entries.map(writeLine)),
  // What it can't read may be a newer app's, and stays.
  forget: async (isOver) => {
    const over = (await kept.read()).filter((line) => readLine(line).some(isOver))
    if (over.length > 0) await kept.remove(over)
  },
  clear: kept.clear
})
