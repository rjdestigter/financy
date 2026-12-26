import { type AccountId, type Cents, type Day, Days, type RowId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import type { RegisterRow } from "../ledger/index.ts"
import { isIn, isNearAmount, itemOccurrences, type Schedule, type ScheduledItem } from "../scheduling/index.ts"
import { answered } from "./fitting.ts"

/** An item that's scheduled already, as far as its payments can be told by it. */
export interface Speaker {
  readonly item: ScheduledItemId
  readonly account: AccountId
  readonly isIncome: boolean
  readonly matchText: ReadonlyArray<string>
  readonly schedule: Schedule
  /** Payments that were given another day. */
  readonly moved: ScheduledItem["moved"] | undefined
  /** About what it comes to on a date, or undefined when any amount could be it. */
  readonly amountOn: (nominal: Day) => { readonly amount: Cents; readonly isRough: boolean } | undefined
}

/** How far from its day a payment is still tied to it. */
export const tiedWithin = 6

/** It may have been set up to start from today: its dates as far back as there's something to look at. */
const since = (s: Schedule, first: Day): Schedule => {
  if (s.start <= first || s.end.kind !== "never") return s
  const { recurrence: r } = s
  if (r.kind !== "weekly" || r.anchor <= first) return { ...s, start: first }
  const step = r.weeks * 7
  return { ...s, start: first, recurrence: { ...r, anchor: Days.addDays(r.anchor, -Math.ceil((r.anchor - first) / step) * step) } }
}

/**
 * Rows that a scheduled item stands for already, though they were never tied to it: it was set up after they came in. Each is on a date of
 * its own, so one of two subscriptions from a company doesn't speak for the other's payments.
 */
export const spokenFor = (
  open: ReadonlyArray<RegisterRow>, speakers: ReadonlyArray<Speaker>, settled: (item: ScheduledItemId, nominal: Day) => number, calendar: BusinessCalendar
): ReadonlySet<RowId> => {
  const taken = new Set<RowId>()
  if (open.length === 0) return taken
  const first = open.map((r) => r.day).reduce(Days.earliest), last = open.map((r) => r.day).reduce(Days.latest)
  for (const { account, amountOn, isIncome, item, matchText, moved, schedule } of speakers) {
    const mine = open.filter((r) => r.account === account && r.amount > 0 === isIncome && !taken.has(r.row) && isIn(`${r.payee} ${r.memo}`, matchText))
    if (mine.length === 0) continue
    const expected = itemOccurrences({ schedule: since(schedule, first), ...(moved ? { moved } : {}) }, Days.addDays(first, -tiedWithin), Days.addDays(last, tiedWithin), calendar).filter((o) => o.turn > settled(item, o.nominal))
    const answers = answered(mine.map((r) => r.day), expected, tiedWithin, (i, o) => {
      const asked = amountOn(o.nominal)
      return !asked || isNearAmount(mine[i]!.amount, asked.amount, asked.isRough)
    })
    mine.forEach((r, i) => answers[i] && taken.add(r.row))
  }
  return taken
}
