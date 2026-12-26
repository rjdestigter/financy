import { Result, Schema } from "effect"
import type { AccountId, CategoryId, Day, EntryId, ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import type { PaymentMove, ScheduledItem } from "./scheduled-item.ts"

/** A recorded entry that stands for an item's payment due on a date. */
export interface Match {
  readonly entry: EntryId
  readonly nominal: Day
}

/** What a decision here rests on that others know. */
export interface SchedulingFacts {
  readonly calendar: BusinessCalendar
  /** How many recorded entries stand for an item's payments on a date. */
  readonly matches: (item: ScheduledItemId, nominal: Day) => number
  /** Those entries, in the order they were recorded. */
  readonly matchesOf: (item: ScheduledItemId) => ReadonlyArray<Match>
  /** Their dates come from a job. */
  readonly paidByJob: ReadonlySet<ScheduledItemId>
  /** Stands for the mortgage's payment, whose dates and amounts come from the mortgage. */
  readonly paidByMortgage: ReadonlySet<ScheduledItemId>
  readonly accounts: ReadonlySet<AccountId>
  readonly categories: ReadonlySet<CategoryId>
}

export class SchedulingRefusal extends Schema.TaggedError<SchedulingRefusal>()("SchedulingRefusal", {
  reason: Schema.Literals([
    "unknownItem", "nothingToSkip", "notMovable", "noPayment", "recorded", "skipped", "sharedDate", "past", "tooEarly", "tooLate",
    "alreadyThere", "noName", "badAmount", "badDates", "unknownAccount", "unknownCategory", "sameAccount"
  ]),
  message: Schema.String
}) {}

export const refuse = (reason: SchedulingRefusal["reason"], message: string) => Result.fail(new SchedulingRefusal({ reason, message }))

const inOrder = (a: Day, b: Day): number => a - b
export const setSkipped = ({ skipped: _, ...item }: ScheduledItem, skipped: ReadonlyArray<Day>): ScheduledItem =>
  skipped.length === 0 ? item : { ...item, skipped: skipped.toSorted(inOrder) }
export const setMoves = ({ moved: _, ...item }: ScheduledItem, moved: ReadonlyArray<PaymentMove>): ScheduledItem =>
  moved.length === 0 ? item : { ...item, moved }
export const setRecordedByApp = ({ recordedByApp: _, ...item }: ScheduledItem, days: Iterable<Day>): ScheduledItem => {
  const recordedByApp = [...new Set(days)].toSorted(inOrder)
  return recordedByApp.length === 0 ? item : { ...item, recordedByApp }
}
