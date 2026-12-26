import { type AccountId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import { amountOn, riseFactor } from "./amount.ts"
import { type Occurrence, occurrences } from "./schedule.ts"
import type { ScheduledItem } from "./scheduled-item.ts"

/** A payment that's still to come. */
export interface ExpectedPayment {
  readonly item: ScheduledItem
  readonly occurrence: Occurrence
  /** The day it's expected: its own, or the one it was moved to. */
  readonly day: Day
  /** Undefined when it's worked out on its day: a transfer that moves what's needed then. */
  readonly amount: Cents | undefined
}

export interface Expecting {
  readonly from: Day
  readonly through: Day
  readonly calendar: BusinessCalendar
  /** How many rows already stand for a payment. */
  readonly settled: (item: ScheduledItem["id"], nominal: Day) => number
  /** A year, for a rise with no rate of its own. */
  readonly inflation: number
}

/** The furthest a payment can have been moved. */
const furthestMove = 366

/** The payments an item still has to come, without those skipped or already recorded. A moved one is on its new day. */
export const expectedPayments = (item: ScheduledItem, e: Expecting): ReadonlyArray<ExpectedPayment> => {
  if (!item.isActive) return []
  // One can be moved in from either side of the days asked for.
  const reach = item.moved?.length ? furthestMove : 0
  const all = occurrences(item.schedule, Days.addDays(e.from, -reach), Days.addDays(e.through, reach), e.calendar)
  return [...Map.groupBy(all, (o) => o.nominal)].flatMap(([nominal, turns]) => {
    // Payments on one nominal date are alike: whichever are recorded or skipped, the rest are still to come.
    const gone = e.settled(item.id, nominal) + (item.skipped?.filter((s) => s === nominal).length ?? 0)
    const moves = item.moved?.filter((m) => m.from === nominal) ?? []
    return turns.slice(gone).map((occurrence, i): ExpectedPayment => {
      const day = moves[i]?.to ?? occurrence.actual
      // Moving it changes its day, never its amount.
      const usual = amountOn(item.amount, nominal)
      return {
        item,
        occurrence,
        day,
        amount: item.sizing
          ? undefined
          : item.rises
          ? Money.cents(Math.round(usual * riseFactor(item.rises, nominal, e.inflation)))
          : usual
      }
    })
  }).filter((p) => p.day >= e.from && p.day <= e.through)
}

/** What a payment does to an account: in, out, or undefined when it's another account's. */
export const directionIn = ({ flow }: ScheduledItem, account: AccountId): "in" | "out" | undefined => {
  if (flow.kind === "transfer") return flow.from === account ? "out" : flow.to === account ? "in" : undefined
  return flow.account !== account ? undefined : flow.kind === "income" ? "in" : "out"
}
