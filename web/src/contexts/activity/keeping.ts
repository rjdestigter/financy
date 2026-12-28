import { dateFromMoment, type Moment, momentFromDate } from "../../shared-kernel/index.ts"
import type { ActivityEntry } from "./entry.ts"

/** For how many months an entry is kept. */
export const monthsKept = 12

/** The moment that entries from before it are let go of. */
export const keptSince = (now: Moment): Moment => {
  const then = dateFromMoment(now)
  then.setUTCMonth(then.getUTCMonth() - monthsKept)
  return momentFromDate(then)
}
export const stillKept = (entries: ReadonlyArray<ActivityEntry>, now: Moment): ReadonlyArray<ActivityEntry> => {
  const since = keptSince(now)
  return entries.every((e) => e.at >= since) ? entries : entries.filter((e) => e.at >= since)
}
