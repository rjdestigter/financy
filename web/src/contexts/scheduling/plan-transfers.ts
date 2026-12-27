import { Result } from "effect"
import { type AccountId, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { addItem } from "./changing.ts"
import type { SchedulingFacts, SchedulingRefusal } from "./facts.ts"
import type { Ends } from "./schedule.ts"
import type { ScheduledItem, Scheduling } from "./scheduled-item.ts"

/*
 * Transfers the app makes for a retirement plan, and how one takes over from another. They're told from yours by their note:
 * change it and the transfer is yours, whatever it moves. What clears or replaces the app's never touches yours.
 */

export const appNotes = {
  asNeeded: "As needed",
  shortStretch: "Covers a short stretch in your plan",
  pilingUp: "Puts away cash that was piling up",
  /** An earlier version made these from a plan's money rules. */
  moneyRules: "Was moved by your plan's money rules",
  played: "From playing your plan"
} as const
const notes: ReadonlySet<string> = new Set(Object.values(appNotes))

export const isAppMade = ({ detail, flow }: ScheduledItem): boolean => flow.kind === "transfer" && notes.has(detail)
export const appMadeTransfers = ({ items }: Scheduling): ReadonlyArray<ScheduledItem> => items.filter(isAppMade)

/** Which way a transfer goes for the everyday account: topping it up, or taking away what's more than it needs. */
export type Way = "into" | "outOf"
const everydayOf = (way: Way, { flow }: ScheduledItem): AccountId | undefined => (flow.kind !== "transfer" ? undefined : way === "into" ? flow.to : flow.from)

/** An account, and what it's called. */
interface Named { readonly id: AccountId; readonly name: string }
/** Moves what's needed on the 1st of each month, with no amount of its own. */
export const asNeededTransfer = (
  { detail = appNotes.asNeeded, end, from, id, start, to }: {
    readonly id: ScheduledItemId; readonly from: Named; readonly to: Named; readonly start: Day; readonly end?: Day | undefined; readonly detail?: string
  }
): ScheduledItem => ({
  id, name: `${from.name} to ${to.name}`, detail, note: "", flow: { kind: "transfer", from: from.id, to: to.id }, amount: { kind: "fixed", amount: Money.zero }, sizing: "asNeeded",
  schedule: { recurrence: { kind: "monthly", on: { kind: "day", day: 1 } }, shift: "keep", calendar: "bank", start, end: end === undefined ? { kind: "never" } : { kind: "on", day: end } },
  matchText: [], isEstimate: true, isActive: true
})

/** An answer about the plan: its transfer replaces the app's own as-needed ones the same way from its start on. */
export interface TakeOver { readonly kind: "takeOver"; readonly transfer: ScheduledItem; readonly way: Way }
/** An answer taken back, with the app's transfers that came after it. */
export interface TakeBack { readonly kind: "takeBack"; readonly transfer: ScheduledItemId }

const withEnds = (s: Scheduling, ends: ReadonlyMap<ScheduledItemId, Ends>): Scheduling => ({
  ...s, items: s.items.map((i) => (ends.has(i.id) ? { ...i, schedule: { ...i.schedule, end: ends.get(i.id)! } } : i))
})

/** Without some transfers. What they took over from gets back the ends it had, the newest answer's first. */
const without = (s: Scheduling, gone: ReadonlySet<ScheduledItemId>): Scheduling => {
  const back = new Map(s.items.filter((i) => gone.has(i.id)).toReversed().flatMap((i) => i.tookOver ?? []).map((t) => [t.item, t.end]))
  const { items, ...rest } = withEnds(s, back)
  return { ...rest, items: items.filter((i) => !gone.has(i.id)) }
}

export const takeOver = (s: Scheduling, { transfer, way }: TakeOver, facts: SchedulingFacts): Result.Result<Scheduling, SchedulingRefusal> => {
  const { start } = transfer.schedule, everyday = everydayOf(way, transfer)
  const isTaken = (i: ScheduledItem): boolean => i.sizing === "asNeeded" && isAppMade(i) && everydayOf(way, i) === everyday
  const left = without(s, new Set(s.items.filter((i) => isTaken(i) && i.schedule.start > start).map((i) => i.id)))
  const cut = left.items.filter((i) => isTaken(i) && !(i.schedule.end.kind === "on" && i.schedule.end.day < start))
  // One that starts the same day was an answer that ran dry at once. It keeps its one month, so what it had is used.
  const lastDay = (i: ScheduledItem): Day => Days.addDays(i.schedule.start === start ? Days.addMonths(start, 1) : start, -1)
  const taken = withEnds(left, new Map(cut.map((i) => [i.id, { kind: "on", day: lastDay(i) }])))
  return addItem(taken, { kind: "addItem", item: { ...transfer, ...(cut.length === 0 ? {} : { tookOver: cut.map((i) => ({ item: i.id, end: i.schedule.end })) }) } }, facts)
}

export const takeBack = (s: Scheduling, { transfer }: TakeBack): Scheduling => {
  const at = s.items.findIndex((i) => i.id === transfer), it = s.items[at]
  if (!it) return s
  // One it took over from came before it, also when they start on the same day.
  const kept = new Set((it.tookOver ?? []).map((t) => t.item)), { start } = it.schedule
  const isLater = (i: ScheduledItem, n: number): boolean => i.schedule.start > start || (i.schedule.start === start && n > at)
  return without(s, new Set(s.items.filter((i, n) => n === at || (isAppMade(i) && !kept.has(i.id) && isLater(i, n))).map((i) => i.id)))
}
