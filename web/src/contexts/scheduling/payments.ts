import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { adjusted, type BusinessCalendar } from "../calendar/index.ts"
import { amountOn, riseFactor } from "./amount.ts"
import { type Occurrence, occurrences } from "./schedule.ts"
import type { PaymentMove, ScheduledItem } from "./scheduled-item.ts"

/** A payment of an item, on the day it's expected to be made. */
export interface ItemOccurrence extends Occurrence {
  /** The day it was due before it was moved by hand. */
  readonly planned?: Day
}

const inOrder = (a: Occurrence, b: Occurrence): number =>
  a.actual - b.actual || a.nominal - b.nominal || a.turn - b.turn

/** Puts each moved payment on its day. A move on a date with two payments is ignored: it can't say which it is. */
const applyMoves = (moves: ReadonlyArray<PaymentMove>, all: ReadonlyArray<Occurrence>): ReadonlyArray<ItemOccurrence> => {
  const to = new Map(moves.map((m) => [m.from, m.to]))
  const onDate = Map.groupBy(all, (o) => o.nominal)
  return all.map((o): ItemOccurrence => {
    const day = to.get(o.nominal)
    return day === undefined || day === o.actual || onDate.get(o.nominal)?.length !== 1
      ? o
      : { ...o, actual: day, planned: o.actual, movedReason: `You moved this from ${Days.shortDate(o.actual)}` }
  }).toSorted(inOrder)
}

/** An item's payments from one day through another, by the day each is made: a moved one counts where it was moved to. */
export const itemOccurrences = (
  { moved, schedule }: Pick<ScheduledItem, "moved" | "schedule">,
  from: Day,
  through: Day,
  calendar: BusinessCalendar
): ReadonlyArray<ItemOccurrence> => {
  if (!moved?.length) return occurrences(schedule, from, through, calendar)
  // One planned outside the range can be moved into it: look as far as its own days, however long the days off are.
  const reach = moved
    .filter((m) => m.to >= from && m.to <= through)
    .flatMap((m) => [m.from, adjusted(calendar, m.from, schedule.shift, schedule.calendar)])
  const first = reach.reduce(Days.earliest, from), last = reach.reduce(Days.latest, through)
  return applyMoves(moved, occurrences(schedule, first, last, calendar))
    .filter((o) => o.actual >= from && o.actual <= through)
}

/** The days one payment is due: off weekends and holidays, and where it was moved to. */
export const dueOn = ({ moved = [], schedule }: Pick<ScheduledItem, "moved" | "schedule">, nominal: Day, calendar: BusinessCalendar): ReadonlyArray<Day> =>
  [adjusted(calendar, nominal, schedule.shift, schedule.calendar), ...moved.filter((m) => m.from === nominal).map((m) => m.to)]

/** What an item's payment due on a nominal date comes to, grown as its rise says. */
export const scheduledAmount = (item: Pick<ScheduledItem, "amount" | "rises">, nominal: Day, inflation: number): Cents => {
  const usual = amountOn(item.amount, nominal)
  return item.rises ? Money.rounded(usual * riseFactor(item.rises, nominal, inflation)) : usual
}
