import { Result } from "effect"
import type { BusinessCalendar } from "../calendar/index.ts"
import { type Day, Days, type EntryId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { Amount } from "./amount.ts"
import { type Match, refuse, type SchedulingFacts, type SchedulingRefusal, setMoves, setRecordedByApp, setSkipped } from "./facts.ts"
import { itemOccurrences } from "./payments.ts"
import { followsDaysOff, isByMonth, nominalDates, periodDays, type Schedule } from "./schedule.ts"
import type { Flow, PaymentMove, ScheduledItem, Scheduling } from "./scheduled-item.ts"

/*
 * Changing what's scheduled: an item added, edited or deleted, or given other dates. A payment is known by its item and its
 * nominal date, so other dates take the payments already dealt with along: this month's rent, paid on the 1st, is still this
 * month's rent once it's due on the 5th. Without that it would be expected again, and an item that records itself would
 * record it twice.
 */

export interface AddItem { readonly kind: "addItem"; readonly item: ScheduledItem }

/** What can be said of an item in place. `undefined` takes away what it had. Its dates change with `changeDates`. */
export type Edit = {
  readonly [K in "name" | "detail" | "note" | "flow" | "amount" | "matchText" | "isEstimate" | "isActive"]?: ScheduledItem[K]
} & {
  readonly [K in "category" | "amountVaries" | "sizing" | "rises" | "owner" | "recordsItselfFrom" | "keptWithBudget" | "runsForLife"]?: ScheduledItem[K] | undefined
}
export interface EditItem { readonly kind: "editItem"; readonly item: ScheduledItemId; readonly edit: Edit; readonly today: Day }

export interface ChangeDates {
  readonly kind: "changeDates"
  readonly item: ScheduledItemId
  readonly schedule: Schedule
  readonly today: Day
  /** What was dealt with goes to the nearest new date, also in another month or year: a term that starts on Jan 5 is still the one paid on Dec 31. */
  readonly toNearest?: true
}

/** The entries that stood for their payments stay in the ledger, and stand for nothing any more. */
export interface RemoveItems { readonly kind: "removeItems"; readonly items: ReadonlyArray<ScheduledItemId> }

/** Every item as it was before changes that are taken back. What the app recorded meanwhile stays noted, so it isn't recorded twice. */
export interface PutItemsBack { readonly kind: "putItemsBack"; readonly items: ReadonlyArray<ScheduledItem> }

type Decided<A> = Result.Result<A, SchedulingRefusal>

// ── What an item has to be ──────────────────────────────────────────────────────────────────────────────────────────

/** Why an amount can't be one. */
export const problemWithAmount = (a: Amount): string | undefined => (amountsIn(a).length === 0 || amountsIn(a).some((x) => x < 0) ? "An amount can't be less than zero." : undefined)

const amountsIn = (a: Amount): ReadonlyArray<number> =>
  a.kind === "fixed" ? [a.amount] : (a.kind === "seasonal" ? a.seasons : a.steps).map((x) => x.amount)

const accountsIn = (flow: Flow) => (flow.kind !== "transfer" ? [flow.account] : flow.to === undefined ? [flow.from] : [flow.from, flow.to])

/** The whole of an item is held to this, except for what was wrong with it already and isn't what's being changed. */
const checkedEdit = (edit: Edit, { accounts, categories }: SchedulingFacts): Decided<Edit> => {
  const { amount, category, flow, name } = edit
  if (name !== undefined && name.trim() === "") return refuse("noName", "Give it a name.")
  const badAmount = amount && problemWithAmount(amount)
  if (badAmount !== undefined) return refuse("badAmount", badAmount)
  if (flow && !accountsIn(flow).every((a) => accounts.has(a))) return refuse("unknownAccount", "That account isn't there any more.")
  if (flow?.kind === "transfer" && flow.to === flow.from) return refuse("sameAccount", "A transfer needs two different accounts.")
  if (category !== undefined && !categories.has(category)) return refuse("unknownCategory", "That category isn't there any more.")
  return Result.succeed(edit)
}

/** Why nothing could go by a schedule. */
export const problemWithDates = (s: Schedule): string | undefined =>
  s.recurrence.kind === "dates" && s.recurrence.on.length === 0 ? "It needs at least one date."
    : s.end.kind === "after" && s.end.count < 1 ? "It has to happen at least once."
    : s.end.kind === "on" && s.end.day < s.start ? "It can't end before it starts." : undefined

const checkedDates = (s: Schedule): Decided<Schedule> => {
  const problem = problemWithDates(s)
  return problem === undefined ? Result.succeed(s) : refuse("badDates", problem)
}

// ── Adding, editing and deleting ────────────────────────────────────────────────────────────────────────────────────

export const addItem = (s: Scheduling, { item }: AddItem, facts: SchedulingFacts): Decided<Scheduling> =>
  s.items.some((i) => i.id === item.id) ? refuse("alreadyThere", "That's scheduled already.")
    : Result.flatMap(checkedEdit(item, facts), () => Result.map(checkedDates(item.schedule), () => ({ ...s, items: [...s.items, item] })))

/** Without what's undefined: a missing key is how an item says it has none. */
const without = (item: ScheduledItem, edit: Edit): ScheduledItem => {
  const after = { ...item, ...edit }
  return Object.fromEntries(Object.entries(after).filter(([, value]) => value !== undefined)) as ScheduledItem
}

/** What goes with a change, whoever makes it. */
const withItsConsequences = (was: ScheduledItem, edit: Edit, today: Day): Edit => ({
  ...edit,
  ...(edit.name === undefined ? {} : { name: edit.name.trim() }),
  // A new amount is in that day's dollars, so a yearly rise counts from there.
  ...(edit.amount && was.rises && !("rises" in edit) ? { rises: { ...was.rises, from: today } } : {}),
  // An amount worked out on its day has nothing to rise.
  ...(edit.sizing === undefined ? {} : { rises: undefined }),
  // Only a transfer's amount can be worked out on its day, and only an income is somebody's.
  ...(edit.flow && edit.flow.kind !== "transfer" ? { sizing: undefined } : {}),
  ...(edit.flow && edit.flow.kind !== "income" ? { owner: undefined } : {}),
  // While it was paused nothing was due, so nothing from then is recorded now.
  ...(edit.isActive === true && !was.isActive && was.recordsItselfFrom !== undefined ? { recordsItselfFrom: Days.latest(was.recordsItselfFrom, today) } : {})
})

export const editItem = (item: ScheduledItem, { edit, today }: EditItem, facts: SchedulingFacts): Decided<ScheduledItem> =>
  Result.map(checkedEdit(edit, facts), (fine) => without(item, withItsConsequences(item, fine, today)))

export const removeItems = (s: Scheduling, { items }: RemoveItems): Scheduling => {
  const gone = new Set(items)
  return { ...s, items: s.items.filter((i) => !gone.has(i.id)) }
}

export const putItemsBack = (s: Scheduling, { items }: PutItemsBack): Scheduling => {
  const recorded = new Map(s.items.flatMap((i) => (i.recordedByApp ? [[i.id, i.recordedByApp] as const] : [])))
  return { ...s, items: items.map((i) => (recorded.has(i.id) ? setRecordedByApp(i, recorded.get(i.id)!) : i)) }
}

// ── Other dates ─────────────────────────────────────────────────────────────────────────────────────────────────────

/** A payment already dealt with that kept up with its item's new dates: for `from` before, for `to` now. */
export interface Carried {
  /**
   * `unrecorded` is one the app recorded and that was deleted since: it isn't recorded again. `moved` still goes out on the
   * day it was moved to. `unmoved` was moved to `to`, which the new dates have no room for, so it's back on its date.
   */
  readonly kind: "recorded" | "skipped" | "unrecorded" | "moved" | "unmoved"
  readonly from: Day
  readonly to: Day
}

export interface DatesChanged {
  readonly item: ScheduledItem
  readonly carried: ReadonlyArray<Carried>
  /** The recorded entries that stand for another date now. */
  readonly restated: ReadonlyArray<Match>
}

/** How long a late payment is still expected. */
const lateFor = 6
/** How far back a period reaches: a whole month for one paid by the month. */
const reachBack = (s: Schedule): number => (isByMonth(s) ? 31 : periodDays(s))

const countOf = (days: ReadonlyArray<Day>): ReadonlyMap<Day, number> => {
  const counts = new Map<Day, number>()
  for (const d of days) counts.set(d, (counts.get(d) ?? 0) + 1)
  return counts
}

const sameMonth = (a: Day, b: Day): boolean => Days.monthYear(a) === Days.monthYear(b)
const sameYear = (a: Day, b: Day): boolean => Days.civil(a).year === Days.civil(b).year

interface Change {
  readonly old: Schedule
  readonly oldDates: ReadonlyArray<Day>
  readonly next: Schedule
  readonly nextDates: ReadonlyArray<Day>
  readonly toNearest: boolean
}

/**
 * A free payment of the new dates in the same period as the one due on a date, whose `turn` counts from 0 there. By the
 * month: the same month, first for first and second for second where it can be. Yearly: the same year. Otherwise the nearest,
 * less than half a period away.
 */
const counterpart = (d: Day, turn: number, { next, nextDates, old, oldDates, toNearest }: Change, isFree: (day: Day) => boolean): Day | undefined => {
  if (!toNearest && isByMonth(old) && isByMonth(next)) {
    const now = nextDates.filter((x) => sameMonth(x, d)), was = oldDates.filter((x) => sameMonth(x, d))
    const same = now[Math.max(0, was.indexOf(d)) + turn]
    return same !== undefined && isFree(same) ? same : now.find(isFree)
  }
  if (!toNearest && old.recurrence.kind === "yearly" && next.recurrence.kind === "yearly") return nextDates.find((x) => sameYear(x, d) && isFree(x))
  const gap = Math.max(periodDays(old), periodDays(next)), away = (x: Day) => Math.abs(Days.daysBetween(d, x))
  return nextDates.filter((x) => isFree(x) && away(x) * 2 < gap).toSorted((a, b) => away(a) - away(b))[0]
}

/** Whether a day picked for one payment still falls between the ones before and after it. */
const stillFits = (item: ScheduledItem, { from, to }: PaymentMove, { calendar }: SchedulingFacts): boolean => {
  const reach = 2 * periodDays(item.schedule) + 7
  const around = itemOccurrences(item, Days.addDays(from, -reach), Days.addDays(from, reach), calendar).toSorted((a, b) => a.nominal - b.nominal || a.turn - b.turn)
  const at = around.findIndex((o) => o.nominal === from)
  if (at < 0) return true
  const before = around[at - 1]?.actual ?? -Infinity, after = around[at + 1]?.actual ?? Infinity
  return to > before && to < after
}

/** The payments sent out on other days, along to the new dates: each still goes out on the day picked, where that fits. */
const carryMoves = (item: ScheduledItem, change: Change, since: Day, facts: SchedulingFacts): { readonly item: ScheduledItem; readonly carried: ReadonlyArray<Carried> } => {
  const moves = item.moved ?? []
  if (!moves.some((m) => m.from >= since)) return { item, carried: [] }
  const there = new Set(change.nextDates), stays = (m: PaymentMove) => m.from < since || there.has(m.from)
  type So = { readonly taken: ReadonlySet<Day>; readonly kept: ReadonlyArray<PaymentMove>; readonly carried: ReadonlyArray<Carried> }
  const { carried, kept } = moves.reduce<So>((so, m) => {
    if (stays(m)) return { ...so, kept: [...so.kept, m] }
    const to = counterpart(m.from, 0, change, (d) => !so.taken.has(d))
    return to === undefined
      ? { ...so, carried: [...so.carried, { kind: "unmoved", from: m.from, to: m.to }] }
      : { taken: new Set([...so.taken, to]), kept: [...so.kept, { from: to, to: m.to }], carried: [...so.carried, { kind: "moved", from: m.from, to }] }
  }, { taken: new Set(moves.filter(stays).map((m) => m.from)), kept: [], carried: [] })
  // The new dates can bring a neighbour past the day picked.
  const after = setMoves(item, kept), misfits = kept.filter((m) => m.from >= since && !stillFits(after, m, facts))
  return misfits.length === 0 ? { item: after, carried } : {
    item: setMoves(item, kept.filter((m) => !misfits.includes(m))),
    carried: [
      ...carried.filter((c) => !(c.kind === "moved" && misfits.some((m) => m.from === c.to))),
      ...misfits.map((m) => ({ kind: "unmoved" as const, from: m.from, to: m.to }))
    ]
  }
}

/**
 * Gives an item other dates. What was dealt with lately, that the forecast could still expect again, goes along where the
 * new dates don't have its own: a date takes no more than its payments there. Only what stood for one of the old payments
 * goes: a skip left behind a recorded payment stands for nothing, and taken along it would skip the period's other one.
 */
export const changeDates = (was: ScheduledItem, change: ChangeDates, facts: SchedulingFacts): Decided<DatesChanged> => {
  // What the new dates say was due before today never was, so it isn't recorded by itself now.
  const recordsFrom = was.recordsItselfFrom === undefined ? {} : { recordsItselfFrom: Days.latest(was.recordsItselfFrom, change.today) }
  return Result.map(checkedDates(change.schedule), () => keepingUp(was, { ...was, schedule: change.schedule, ...recordsFrom }, change, facts, facts.calendar))
}

/** An item whose dates go by days off, once those are others: `before` is the calendar they went by. */
export const afterDaysOff = (item: ScheduledItem, today: Day, facts: SchedulingFacts, before: BusinessCalendar): DatesChanged =>
  followsDaysOff(item.schedule) ? keepingUp(item, item, { today }, facts, before) : { item, carried: [], restated: [] }

const keepingUp = (was: ScheduledItem, item: ScheduledItem, { toNearest, today }: Pick<ChangeDates, "toNearest" | "today">, facts: SchedulingFacts, before: BusinessCalendar): DatesChanged => {
  const old = was.schedule, { schedule } = item
  const nothing: DatesChanged = { item, carried: [], restated: [] }
  // The mortgage's payments are due on the mortgage's days, whatever the item that stands for them says.
  if (facts.paidByMortgage.has(was.id)) return nothing
  const reach = Math.max(reachBack(old), reachBack(schedule)), since = Days.addDays(today, -(lateFor + reach))

  // Everything dealt with, in the order it's given turns: recorded ones, then skips.
  type Dealt = { readonly date: Day; readonly entry?: EntryId; readonly turn: number }
  const seen = new Map<Day, number>()
  const dealt = [
    ...facts.matchesOf(was.id).map((m) => ({ date: m.nominal, entry: m.entry })), ...(was.skipped ?? []).map((date) => ({ date }))
  ].filter((x) => x.date >= since).map((x): Dealt => {
    const turn = seen.get(x.date) ?? 0
    seen.set(x.date, turn + 1)
    return { ...x, turn }
  })
  const marks = was.recordedByApp ?? []
  const marksAlone = [...new Set(marks.filter((d) => d >= since && !seen.has(d)))]
  const dates = [...dealt.map((x) => x.date), ...marksAlone, ...(was.moved ?? []).map((m) => m.from).filter((d) => d >= since)]
  if (dates.length === 0) return nothing

  const through = Days.addDays(dates.reduce(Days.latest), reach + 7)
  const oldDates = nominalDates(old, through, before)
  const lookFrom = Days.addDays(since, -Math.max(periodDays(old), periodDays(schedule)))
  const nextDates = nominalDates(schedule, through, facts.calendar).filter((d) => d >= lookFrom)
  const change: Change = { old, oldDates, next: schedule, nextDates, toNearest: toNearest === true }
  const oldCount = countOf(oldDates), there = new Set(nextDates)
  const stoodFor = (d: Day, turn: number): boolean => turn < (oldCount.get(d) ?? 0)
  const moves = carryMoves(item, change, since, facts)

  const room = new Map(countOf(nextDates)), take = (d: Day) => room.set(d, (room.get(d) ?? 0) - 1), isFree = (d: Day) => (room.get(d) ?? 0) > 0
  const leaving = dealt.filter((x) => {
    const isPayment = stoodFor(x.date, x.turn)
    // A leftover skip stays, and takes no payment a recorded one could have.
    if (x.entry === undefined && !isPayment) return false
    if (!isFree(x.date)) return isPayment
    take(x.date)
    return false
  })
  const goes = new Map(leaving.toSorted((a, b) => a.date - b.date || a.turn - b.turn).flatMap((x) => {
    const to = counterpart(x.date, x.turn, change, isFree)
    if (to === undefined) return []
    take(to)
    return [[x, to] as const]
  }))
  const marksGo = new Map(marksAlone.filter((d) => !there.has(d) && stoodFor(d, 0)).flatMap((d) => {
    const to = counterpart(d, 0, change, () => true)
    return to === undefined ? [] : [[d, to] as const]
  }))

  const nowFor = (x: Dealt): Day => goes.get(x) ?? x.date
  const stayed = new Set(dealt.filter((x) => !goes.has(x)).map((x) => x.date)), marked = new Set(marks)
  // A date the app recorded goes with its payment, unless the date's still there or something's left on it.
  const isLeft = (d: Day): boolean => !there.has(d) && !stayed.has(d) && [...goes.keys()].some((x) => x.date === d)
  return {
    item: setRecordedByApp(
      setSkipped(moves.item, [...(was.skipped ?? []).filter((d) => d < since), ...dealt.filter((x) => x.entry === undefined).map(nowFor)]),
      [
        ...marks.filter((d) => !marksGo.has(d) && !isLeft(d)), ...marksGo.values(),
        ...[...goes].flatMap(([x, to]) => (marked.has(x.date) ? [to] : []))
      ]
    ),
    restated: [...goes].flatMap(([{ entry }, nominal]) => (entry === undefined ? [] : [{ entry, nominal }])),
    carried: [
      ...moves.carried,
      ...[...goes].map(([x, to]): Carried => ({ kind: x.entry === undefined ? "skipped" : "recorded", from: x.date, to })),
      ...[...marksGo].toSorted(([a], [b]) => a - b).map(([from, to]): Carried => ({ kind: "unrecorded", from, to }))
    ]
  }
}
