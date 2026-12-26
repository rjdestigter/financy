import { Match, Result, Schema } from "effect"
import { type Day, Days, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import { type ItemOccurrence, itemOccurrences } from "./payments.ts"
import { paymentsOn, type Schedule } from "./schedule.ts"
import type { PaymentMove, ScheduledItem, Scheduling } from "./scheduled-item.ts"
import { settlements } from "./settlement.ts"

/*
 * What someone says of one payment, without changing the item it comes from: skip it, put it back, send it out on another
 * day. An item and a nominal date say which payment. A payment that went through is an entry in the ledger instead.
 */

export type SchedulingCommand =
  | { readonly kind: "skipPayment"; readonly item: ScheduledItemId; readonly nominal: Day }
  | { readonly kind: "putBackPayment"; readonly item: ScheduledItemId; readonly nominal: Day }
  /** To the day it was planned for puts it back. */
  | { readonly kind: "movePayment"; readonly item: ScheduledItemId; readonly nominal: Day; readonly to: Day; readonly today: Day }
  /** Items that record themselves were looked at through a day, and these payments of theirs were recorded. */
  | {
    readonly kind: "noteRecorded"
    readonly payments: ReadonlyArray<{ readonly item: ScheduledItemId; readonly nominal: Day }>
    readonly through: Day
  }

/** What a decision here rests on that others know. */
export interface SchedulingFacts {
  readonly calendar: BusinessCalendar
  /** How many recorded entries stand for an item's payments on a date. */
  readonly matches: (item: ScheduledItemId, nominal: Day) => number
  /** Their dates come from a job. */
  readonly paidByJob: ReadonlySet<ScheduledItemId>
}

export class SchedulingRefusal extends Schema.TaggedError<SchedulingRefusal>()("SchedulingRefusal", {
  reason: Schema.Literals([
    "unknownItem", "nothingToSkip", "notMovable", "noPayment", "recorded", "skipped", "sharedDate", "past", "tooEarly", "tooLate"
  ]),
  message: Schema.String
}) {}

const refuse = (reason: SchedulingRefusal["reason"], message: string) => Result.fail(new SchedulingRefusal({ reason, message }))
const notThere = () => refuse("unknownItem", "That scheduled item isn't there any more.")

const findItem = ({ items }: Scheduling, id: ScheduledItemId): ScheduledItem | undefined => items.find((i) => i.id === id)
const withItem = (s: Scheduling, item: ScheduledItem): Scheduling => ({
  ...s, items: s.items.map((i) => (i.id === item.id ? item : i))
})

const inOrder = (a: Day, b: Day): number => a - b
const setSkipped = ({ skipped: _, ...item }: ScheduledItem, skipped: ReadonlyArray<Day>): ScheduledItem =>
  skipped.length === 0 ? item : { ...item, skipped: skipped.toSorted(inOrder) }
const setMoves = ({ moved: _, ...item }: ScheduledItem, moved: ReadonlyArray<PaymentMove>): ScheduledItem =>
  moved.length === 0 ? item : { ...item, moved }

// ── Skipping ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** How many of the item's payments on a date nothing recorded stands for. */
const unrecorded = (item: ScheduledItem, nominal: Day, { calendar, matches }: SchedulingFacts): number =>
  paymentsOn(item.schedule, nominal, calendar) - matches(item.id, nominal)

const skipsOn = (item: ScheduledItem, nominal: Day): number => (item.skipped ?? []).filter((d) => d === nominal).length

const skip = (item: ScheduledItem, nominal: Day, facts: SchedulingFacts): Result.Result<ScheduledItem, SchedulingRefusal> =>
  // One can always be skipped on a date it's due: a match doesn't stop a transfer worked out on its day, but a skip does.
  paymentsOn(item.schedule, nominal, facts.calendar) === 0 || skipsOn(item, nominal) >= Math.max(1, unrecorded(item, nominal, facts))
    ? refuse("nothingToSkip", "There's no payment of it left to skip on that date.")
    // A skipped payment isn't going out on any other day.
    : Result.succeed(setMoves(setSkipped(item, [...item.skipped ?? [], nominal]), (item.moved ?? []).filter((m) => m.from !== nominal)))

/** One of the date's skips goes, with any the date has no payment left for. */
const putBack = (item: ScheduledItem, nominal: Day, facts: SchedulingFacts): ScheduledItem => {
  const left = Math.max(0, Math.min(skipsOn(item, nominal), unrecorded(item, nominal, facts)) - 1)
  return setSkipped(item, [...(item.skipped ?? []).filter((d) => d !== nominal), ...Array<Day>(left).fill(nominal)])
}

// ── Moving ──────────────────────────────────────────────────────────────────────────────────────────────────────────

/**
 * Whether an item's payments can be sent out on another day, one at a time. A pay's date comes from the job, a transfer
 * worked out on its day moves what's there then, and a spending estimate isn't a payment on a day.
 */
export const canMovePayments = (item: ScheduledItem, paidByJob: ReadonlySet<ScheduledItemId>): boolean =>
  item.isActive && item.sizing === undefined && !item.isEstimate && !paidByJob.has(item.id)

/** The days one payment can go on, and the one it's on now. */
export interface MoveRange {
  /** The day it's due with no move. Always open to it, even when that day has gone by. */
  readonly planned: Day
  readonly current: Day
  readonly earliest: Day
  readonly latest: Day
}

/** Days from one payment to the next, about: how far one can go with no neighbour to stop it. */
const periodDays = ({ recurrence }: Schedule): number =>
  Match.value(recurrence).pipe(
    Match.discriminatorsExhaustive("kind")({
      once: () => 366,
      dates: () => 366,
      yearly: () => 366,
      monthly: () => 31,
      twiceMonthly: () => 16,
      weekly: ({ weeks }) => weeks * 7,
      everyMonths: ({ months }) => months * 31
    })
  )

/** The most a payment moves off weekends and holidays, in days. */
const shiftReach = 7

const byNominal = (a: ItemOccurrence, b: ItemOccurrence): number => a.nominal - b.nominal || a.turn - b.turn

/** Where the item's payment due on a date can go, after the one before it and before the next, or why it can't move. */
export const moveRange = (
  item: ScheduledItem, nominal: Day, facts: SchedulingFacts
): Result.Result<MoveRange, SchedulingRefusal> => {
  if (!canMovePayments(item, facts.paidByJob)) {
    return refuse("notMovable", "Only a bill, payment or set transfer can be moved: a pay, a transfer worked out on its day and a spending estimate can't.")
  }
  const period = periodDays(item.schedule), reach = 2 * period + shiftReach
  const around = itemOccurrences(item, Days.addDays(nominal, -reach), Days.addDays(nominal, reach), facts.calendar).toSorted(byNominal)
  const at = around.findIndex((o) => o.nominal === nominal), it = around[at]
  if (!it) return refuse("noPayment", "There's no payment of it due that day.")
  if (around[at + 1]?.nominal === nominal) return refuse("sharedDate", "That date has two payments of it, so neither can be moved.")
  const settled = settlements(facts.matches, [item])
  if (settled.isMatched(item.id, it)) return refuse("recorded", "That payment is already recorded.")
  if (settled.isSkipped(item.id, it)) return refuse("skipped", "That payment is skipped. Put it back first.")
  const planned = it.planned ?? it.actual
  const before = around[at - 1]?.actual, after = around[at + 1]?.actual
  return Result.succeed({
    planned,
    current: it.actual,
    earliest: Days.addDays(before ?? planned, before === undefined ? -period : 1),
    latest: Days.addDays(after ?? planned, after === undefined ? period : -1)
  })
}

const move = (
  item: ScheduledItem, { nominal, to, today }: Extract<SchedulingCommand, { kind: "movePayment" }>, facts: SchedulingFacts
): Result.Result<ScheduledItem, SchedulingRefusal> =>
  Result.flatMap(moveRange(item, nominal, facts), ({ earliest, latest, planned }) => {
    const others = (item.moved ?? []).filter((m) => m.from !== nominal)
    if (to === planned) return Result.succeed(setMoves(item, others))
    if (to < today) return refuse("past", "A payment can't be moved to a day that's already gone.")
    if (to < earliest) {
      return refuse("tooEarly", `It has to stay after the payment before it, on ${Days.mediumDate(Days.addDays(earliest, -1))}.`)
    }
    if (to > latest) return refuse("tooLate", `It has to stay before the next payment, on ${Days.mediumDate(Days.addDays(latest, 1))}.`)
    return Result.succeed(setMoves(item, [...others, { from: nominal, to }]))
  })

// ── Recording by itself ─────────────────────────────────────────────────────────────────────────────────────────────

/** How many dates an item keeps as recorded by the app: only recent ones matter. */
const marksKept = 60

const noteRecorded = (s: Scheduling, { payments, through }: Extract<SchedulingCommand, { kind: "noteRecorded" }>): Scheduling => {
  const dates = Map.groupBy(payments, (p) => p.item)
  return {
    // Never back: a clock that was wrong for a while doesn't make the app look unopened since.
    recordedThrough: s.recordedThrough === undefined ? through : Days.latest(s.recordedThrough, through),
    items: s.items.map((item) => {
      const now = dates.get(item.id)
      return now === undefined ? item : {
        ...item,
        recordedByApp: [...new Set([...item.recordedByApp ?? [], ...now.map((p) => p.nominal)])].toSorted(inOrder).slice(-marksKept)
      }
    })
  }
}

// ── The door ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** What a command makes of what's scheduled, or why it's refused. */
export const handleScheduling = (
  s: Scheduling, command: SchedulingCommand, facts: SchedulingFacts
): Result.Result<Scheduling, SchedulingRefusal> => {
  if (command.kind === "noteRecorded") return Result.succeed(noteRecorded(s, command))
  const item = findItem(s, command.item)
  if (!item) return notThere()
  return Result.map(
    Match.value(command).pipe(
      Match.discriminatorsExhaustive("kind")({
        skipPayment: ({ nominal }) => skip(item, nominal, facts),
        putBackPayment: ({ nominal }) => Result.succeed(putBack(item, nominal, facts)),
        movePayment: (c) => move(item, c, facts)
      })
    ),
    (after) => withItem(s, after)
  )
}
