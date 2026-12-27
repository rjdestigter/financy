import type { Cents, Day } from "../../shared-kernel/index.ts"
import { Money } from "../../shared-kernel/index.ts"
import { grossOf, type PayLineKind, totalOf } from "./pay.ts"
import { type JobPay, type PayWorking, yearOf } from "./pays.ts"

/** A pay that's worked out ahead. */
export interface PayAhead extends JobPay {
  readonly payday: Day
  readonly working: PayWorking
}
const isAhead = (p: JobPay): p is PayAhead => p.working !== undefined && p.payday !== undefined

/** A pay ahead among the others of its year. */
export interface AmongOthers {
  readonly it: PayAhead
  /** The payday before. A bonus on a day of its own isn't one. */
  readonly before: JobPay | undefined
  /** Every pay of the year, in order: a bonus on its own too. */
  readonly year: ReadonlyArray<JobPay>
  /** Those of the year after this one. */
  readonly after: ReadonlyArray<JobPay>
  /** The first of the year that follows. */
  readonly next: JobPay | undefined
}

/** The pay ahead of a payday. Undefined for one with its statement, or a day that's no payday. */
export const amongOthers = (pays: ReadonlyArray<JobPay>, payday: Day, turn = 1): AmongOthers | undefined => {
  const it = pays.filter(isAhead).find((p) => p.payday === payday && p.turn === turn)
  if (!it) return undefined
  const paydays = pays.filter((p) => p.payday !== undefined), year = pays.filter((p) => yearOf(p) === yearOf(it))
  return { it, before: paydays[paydays.indexOf(it) - 1], year, after: year.slice(year.indexOf(it) + 1), next: pays.find((p) => yearOf(p) === yearOf(it) + 1) }
}

export type Takes = Extract<PayLineKind, "cpp" | "cpp2" | "ei" | "qpip">
/** What stops once the year's most is paid. */
export const stops = ["cpp", "cpp2", "ei", "qpip"] as const satisfies ReadonlyArray<Takes>

export const takes = ({ pay }: JobPay, ...kinds: ReadonlyArray<PayLineKind>): boolean => totalOf(pay, ...kinds) > 0

const lastTaking = (year: ReadonlyArray<JobPay>, ...kinds: ReadonlyArray<Takes>): number => year.findLastIndex((p) => takes(p, ...kinds))

/** The year's last pay with any of a kind, when there are pays after it: the one that finishes it. */
export const finishedBy = (year: ReadonlyArray<JobPay>, kind: Takes): JobPay | undefined => {
  const last = lastTaking(year, kind)
  return last < year.length - 1 ? year[last] : undefined
}

/** The pays from when none of them comes off any more this year. None when they come off to the end. */
export const whenDone = (year: ReadonlyArray<JobPay>): ReadonlyArray<JobPay> => {
  const last = lastTaking(year, ...stops)
  return last < 0 ? [] : year.slice(last + 1)
}

/** What each of those pays comes to, when it's the same for all of them. */
export const steadyNet = (year: ReadonlyArray<JobPay>): Cents | undefined => {
  const [first, ...rest] = whenDone(year).map((p) => p.pay.net)
  return rest.every((net) => net === first) ? first : undefined
}

export interface YearsTotals {
  readonly gross: Cents
  readonly net: Cents
  readonly rrsp: Cents
}
export const totalsOfYear = (year: ReadonlyArray<JobPay>): YearsTotals => ({
  gross: Money.sum(year.map((p) => grossOf(p.pay))), net: Money.sum(year.map((p) => p.pay.net)), rrsp: Money.sum(year.map((p) => totalOf(p.pay, "rrsp")))
})
