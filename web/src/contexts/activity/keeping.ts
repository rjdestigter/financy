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
/**
 * Whether an entry is over, among all there are. It's counted from the newest when that's earlier than now: a computer
 * whose clock is a year ahead lets go of nothing before it changed something.
 */
export const isOver = (entries: ReadonlyArray<ActivityEntry>, now: Moment): (entry: ActivityEntry) => boolean => {
  const newest = entries.reduce((so, e) => Math.max(so, e.at), 0), since = keptSince(Math.min(now, newest) as Moment)
  return (e) => e.at < since
}
