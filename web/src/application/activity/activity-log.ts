import type { ActivityEntry } from "../../contexts/activity/index.ts"

/** Where the activity is kept: on this computer, beside the household and never in it. The app works the same without it. */
export interface ActivityLog {
  /** Oldest first. What can't be read is left out. */
  readonly read: () => Promise<ReadonlyArray<ActivityEntry>>
  readonly add: (entries: ReadonlyArray<ActivityEntry>) => Promise<void>
  /** Lets go of the ones that are over. */
  readonly forget: (isOver: (entry: ActivityEntry) => boolean) => Promise<void>
  readonly clear: () => Promise<void>
}
