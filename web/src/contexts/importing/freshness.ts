import { type Day, Days } from "../../shared-kernel/index.ts"

/* How up to date an account's statements are, for as often as it gets them. Worked out from what's here, so nothing is kept. */

/** What's known of an account's statements. */
export interface StatementsOf {
  /** Kept up to date without files, by a sync. */
  readonly isSynced: boolean
  /** The newest of its transactions that came from a file, up to today. */
  readonly newest: Day | undefined
  /** The day its balance is as of. Undefined while it waits for its first. */
  readonly balanceDay: Day | undefined
  /** The days it was in a file that was imported. */
  readonly importedOn: ReadonlyArray<Day>
  /** What's on it can't change the forecast, however old its statements are. */
  readonly isUnused: boolean
}

export interface Freshness {
  readonly kind: "statements" | "synced" | "none"
  /** The last day it's known up to. */
  readonly through: Day | undefined
  /** How many days there usually are from one file to the next. */
  readonly cycle: number
  /** Time for a new one. */
  readonly isLate: boolean
  /** Would be late, were it used. */
  readonly isQuiet: boolean
}

/** About a month, until there's enough to go by. */
const usualCycle = 31
const shortest = 7, longest = 35, gapsToGoBy = 3

const cycleOf = (importedOn: ReadonlyArray<Day>): number => {
  const days = [...new Set(importedOn)].toSorted((a, b) => a - b), gaps = days.slice(1).map((d, i) => d - days[i]!).toSorted((a, b) => a - b)
  if (gaps.length < gapsToGoBy) return usualCycle
  const half = Math.trunc(gaps.length / 2), middle = gaps.length % 2 === 1 ? gaps[half]! : Math.trunc((gaps[half - 1]! + gaps[half]!) / 2)
  return Math.min(Math.max(middle, shortest), longest)
}

/** How many days past the cycle still isn't late. */
const leeway = (cycle: number): number => Math.max(3, Math.trunc(cycle / 4))

export const freshnessOf = ({ balanceDay, importedOn, isSynced, isUnused, newest }: StatementsOf, today: Day): Freshness => {
  const cycle = cycleOf(importedOn), known = balanceDay === undefined ? undefined : Days.earliest(balanceDay, today)
  if (isSynced) return { kind: "synced", through: known, cycle, isLate: false, isQuiet: false }
  // A statement can bring a balance and no rows. A balance that was typed in isn't one.
  const last = newest ?? (importedOn.length > 0 ? known : undefined)
  if (last === undefined) return { kind: "none", through: undefined, cycle, isLate: false, isQuiet: false }
  // A balance can be of a later day than the last transaction.
  const through = known === undefined ? last : Days.latest(last, known), isOld = today - through > cycle + leeway(cycle)
  return { kind: "statements", through, cycle, isLate: isOld && !isUnused, isQuiet: isOld && isUnused }
}
