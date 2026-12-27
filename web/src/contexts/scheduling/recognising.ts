import { type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import { itemOccurrences, type ItemOccurrence } from "./payments.ts"
import type { PaymentOn } from "./schedule.ts"
import type { ScheduledItem } from "./scheduled-item.ts"

/*
 * Which scheduled payment a row on a statement is: by its words, its amount and its day. A bank says none of that the way a
 * schedule does, so each has some room.
 */

/** A payment a row could be. */
export interface Expected {
  readonly nominal: Day
  readonly turn: number
  /** The day it's due, and the one it was planned for before it was moved. */
  readonly days: ReadonlyArray<Day>
  /** Signed as the row would be. */
  readonly amount: Cents
}

/** Something that's paid on a schedule, and what's known of it on a statement. */
export interface Recognisable {
  readonly key: ScheduledItemId
  /** Any of these is in the row's words. With none, only the exact amount within a few days will do. */
  readonly matchText: ReadonlyArray<string>
  /** Its amount is only about right: an estimate, or one that varies. */
  readonly isRough: boolean
  readonly payments: ReadonlyArray<Expected>
}

export interface StatementRow {
  readonly day: Day
  readonly amount: Cents
  readonly words: string
}

/** How long before a row its payment can have been due, and how long after, in days. */
export const recognisedFrom = 9, recognisedThrough = 6
/** The same without any words to go by. */
export const withoutWords = 3

const room = (expected: number, isRough: boolean): number =>
  isRough ? Math.max(Math.trunc(expected * 45 / 100), 2_000) : Math.max(Math.trunc(expected / 50), 100)

/** Whether an amount on a statement is near enough to what was expected. */
export const isNearAmount = (paid: Cents, expected: Cents, isRough: boolean): boolean =>
  Math.abs(Math.abs(paid) - Math.abs(expected)) <= room(Math.abs(expected), isRough)

/** Whether any of these is in the words. None is in any words. */
export const isIn = (words: string, some: ReadonlyArray<string>): boolean => {
  const text = words.toLowerCase()
  return some.some((t) => t !== "" && text.includes(t.toLowerCase()))
}

/** What a day away counts for beside a cent off, so $20 off on the day is no better than right two days later. */
const dayWeighs = 1_000

/** The payment a row is: the nearest, by its day and its amount together. Undefined when it's none that's still open. */
export const recognise = (
  row: StatementRow, among: ReadonlyArray<Recognisable>, isDealtWith: (key: ScheduledItemId, payment: Expected) => boolean
): { readonly item: ScheduledItemId; readonly nominal: Day } | undefined => {
  // Nothing moved, so nothing was paid.
  if (row.amount === 0) return undefined
  const could = among.flatMap(({ isRough, key, matchText, payments }) => {
    if (matchText.length > 0 && !isIn(row.words, matchText)) return []
    return payments.flatMap((p) => {
      const isNear = p.days.some((d) => d >= Days.addDays(row.day, -recognisedFrom) && d <= Days.addDays(row.day, recognisedThrough))
      if (!isNear || p.amount === 0 || p.amount > 0 !== row.amount > 0 || isDealtWith(key, p)) return []
      const off = Math.abs(Math.abs(p.amount) - Math.abs(row.amount)), away = Math.min(...p.days.map((d) => Math.abs(d - row.day)))
      if (!isNearAmount(row.amount, p.amount, isRough) || (matchText.length === 0 && (off > 0 || away > withoutWords))) return []
      return [{ settles: { item: key, nominal: p.nominal }, score: away * dayWeighs + off }]
    })
  })
  return could.toSorted((a, b) => a.score - b.score)[0]?.settles
}

/** An item's payments that rows between two days could be, by the day they're due or the one they were planned for. */
export const paymentsNear = (item: ScheduledItem, first: Day, last: Day, calendar: BusinessCalendar, amountOf: (payment: PaymentOn) => Cents): ReadonlyArray<Expected> => {
  const from = Days.addDays(first, -recognisedFrom), through = Days.addDays(last, recognisedThrough)
  // One moved out of the range was planned in it.
  const to = (item.moved ?? []).map((m) => m.to)
  const isNear = (d: Day) => d >= from && d <= through
  const sign = item.flow.kind === "income" ? 1 : -1
  return itemOccurrences(item, to.reduce(Days.earliest, from), to.reduce(Days.latest, through), calendar)
    .map((o: ItemOccurrence) => ({ o, days: o.planned === undefined ? [o.actual] : [o.actual, o.planned] }))
    .filter(({ days }) => days.some(isNear))
    .map(({ days, o }) => ({ nominal: o.nominal, turn: o.turn, days, amount: Money.cents(sign * amountOf(o)) }))
}

/** Its amount is only about right on a statement: an estimate, one that varies, or one that changes over the year. */
export const isRoughlyMatched = ({ amount, amountVaries, isEstimate }: Pick<ScheduledItem, "amount" | "amountVaries" | "isEstimate">): boolean =>
  isEstimate || amountVaries === true || amount.kind !== "fixed"
