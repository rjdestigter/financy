import { Option, Schema } from "effect"
import type { ActivityLog } from "../../application/activity/activity-log.ts"
import { ActivityEntry } from "../../contexts/activity/index.ts"

/** Text kept a line at a time, so adding to it never touches what's there. */
export interface KeptLines {
  readonly read: () => Promise<ReadonlyArray<string>>
  readonly add: (lines: ReadonlyArray<string>) => Promise<void>
  /** These, in place of all there are. */
  readonly replace: (lines: ReadonlyArray<string>) => Promise<void>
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
  keepOnly: (entries) => kept.replace(entries.map(writeLine))
})
