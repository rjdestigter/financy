import type { Day, ScheduledItemId } from "../../shared-kernel/index.ts"
import type { Occurrence } from "./schedule.ts"
import type { ScheduledItem } from "./scheduled-item.ts"

/*
 * How scheduled payments are dealt with. What's saved is an item and a nominal date, never which of that date's payments
 * it was: payments on one date are alike, and their turns are counted fresh on every read. Matches come first, then skips.
 */

type Payment = Pick<Occurrence, "nominal" | "turn">

export interface Settlements {
  /** A recorded entry stands for it. */
  readonly isMatched: (item: ScheduledItemId, payment: Payment) => boolean
  /** A skip falls on it. A match beats a skip, which then slides on to the date's next payment. */
  readonly isSkipped: (item: ScheduledItemId, payment: Payment) => boolean
  /** Whether the date has a skip at all: a transfer worked out on its day moves once a day, whatever its turn. */
  readonly isSkippedOn: (item: ScheduledItemId, nominal: Day) => boolean
}

/** `matches`: how many recorded entries stand for an item's payments on a date. */
export const settlements = (
  matches: (item: ScheduledItemId, nominal: Day) => number,
  items: ReadonlyArray<Pick<ScheduledItem, "id" | "skipped">>
): Settlements => {
  const skipped = new Map(items.flatMap((i) => (i.skipped?.length ? [[i.id, i.skipped] as const] : [])))
  const skips = (item: ScheduledItemId, nominal: Day): number =>
    skipped.get(item)?.filter((d) => d === nominal).length ?? 0
  return {
    isMatched: (item, { nominal, turn }) => turn <= matches(item, nominal),
    isSkipped: (item, { nominal, turn }) => {
      const matched = matches(item, nominal)
      return turn > matched && turn <= matched + skips(item, nominal)
    },
    isSkippedOn: (item, nominal) => skips(item, nominal) > 0
  }
}
