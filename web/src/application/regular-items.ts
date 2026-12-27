import { type Household, type HouseholdCommand, schedulingFacts } from "../contexts/household/index.ts"
import { accountPostings, isFiled, joined, otherSideOf, type RecordedEntry, refiled, register, type RegisterRow, registerRows, settledCount } from "../contexts/ledger/index.ts"
import { answered, findRegular, isEverydaySpending, type RegularItem, type Speaker, spokenFor, tiedWithin } from "../contexts/regularity/index.ts"
import { amountOn, isRoughlyMatched, occurrences, type ScheduledItem } from "../contexts/scheduling/index.ts"
import { Days, type EntryId, type RowId, type ScheduledItemId, remembered } from "../shared-kernel/index.ts"
import type { Dealt, Fresh } from "./dealing.ts"
import { comesFromBills } from "./bills/expected-bills.ts"

/* What repeats in what's recorded and isn't scheduled yet, and scheduling it with nothing to type. */

const speakers = (h: Household): ReadonlyArray<Speaker> => h.scheduling.items.filter((i) => i.isActive).map((i) => ({
  item: i.id, account: i.flow.kind === "transfer" ? i.flow.from : i.flow.account, isIncome: i.flow.kind === "income", matchText: i.matchText, schedule: i.schedule, moved: i.moved,
  amountOn: (nominal) => (comesFromBills(h, i) ? undefined : { amount: amountOn(i.amount, nominal), isRough: isRoughlyMatched(i) })
}))

export const regularItems = remembered((h: Household): ReadonlyArray<RegularItem> => {
  const { calendar } = schedulingFacts(h), rows = register(h.ledger), { mortgage } = h
  return findRegular({
    accounts: h.ledger.accounts, rows, calendar,
    spokenFor: spokenFor(rows.filter((r) => !r.posting.settles && r.amount !== 0), speakers(h), settledCount(h.ledger), calendar),
    mortgage: mortgage && { account: mortgage.payFromAccountID, matchText: mortgage.paymentMatchText }
  })
})

/** One that was found before, as it's found now. Undefined when what was scheduled since has taken its rows. */
export const stillFound = (h: Household, found: RegularItem): RegularItem | undefined => {
  const rows = new Set(found.rows)
  return regularItems(h).find((i) => i.flow.kind === found.flow.kind && i.rows.some((r) => rows.has(r)))
}

const scheduledAs = ({ amount, category, flow, matchText, name, schedule, varies, ...found }: RegularItem, id: ScheduledItemId): ScheduledItem => {
  const isEstimate = isEverydaySpending({ ...found, flow, schedule, varies })
  return {
    id, name, detail: "", note: "", flow, amount: { kind: "fixed", amount }, schedule, matchText, isEstimate, isActive: true,
    ...(category === undefined ? {} : { category }), ...(varies && !isEstimate ? { amountVaries: true } : {})
  }
}

/** The entry with one of its rows no longer waiting for a category, when it has one or needs none. */
const settledIn = (entry: RecordedEntry, row: RowId): RecordedEntry => {
  const isDone = isFiled(registerRows(entry).find((r) => r.row === row)!)
  return { ...entry, postings: entry.postings.map((p) => {
    if (p.to !== "account" || p.row !== row || !isDone) return p
    const { needsReview: _, ...posting } = p
    return posting
  }) }
}

/**
 * Schedules a found item, and ties each of its rows to the date it's for, so none is expected again. A transfer's two sides become the one
 * move they are, and a row with no category takes the item's.
 */
export const scheduleRegular = (h: Household, found: RegularItem, fresh: Fresh): Dealt => {
  const item = scheduledAs(found, fresh.id() as ScheduledItemId), { calendar } = schedulingFacts(h)
  const all = register(h.ledger), wanted = new Set(found.rows), entries = new Map(h.ledger.entries.flatMap((e) => (e.kind === "recorded" ? [[e.id, e] as const] : [])))
  const rows = all.filter((r) => wanted.has(r.row) && !r.posting.settles).toSorted((a, b) => a.day - b.day)
  const days = rows.map((r) => r.day), add: HouseholdCommand = { domain: "scheduling", command: { kind: "addItem", item } }, says = `Scheduled ${item.name}.`
  if (days.length === 0) return { command: add, says }
  const expected = occurrences(item.schedule, Days.addDays(days[0]!, -tiedWithin), Days.addDays(days.at(-1)!, tiedWithin), calendar), answers = answered(days, expected, tiedWithin)

  const to = item.flow.kind === "transfer" ? item.flow.to : undefined, now = new Map<EntryId, RecordedEntry | undefined>()
  const arriving = all.filter((r) => r.account === to && accountPostings(entries.get(r.entry)!).length === 1).map((r) => ({ r }))
  const tied = (r: RegisterRow, nominal: (typeof expected)[number]["nominal"]): RecordedEntry => {
    const was = entries.get(r.entry)!, settles = { item: item.id, nominal }
    const entry = { ...was, postings: was.postings.map((p) => (p.to === "account" && p.row === r.row ? { ...p, settles } : p)) }
    if (item.flow.kind !== "transfer") return r.category === undefined && r.parts.every((p) => p.category === undefined) && item.category !== undefined ? settledIn(refiled(entry, r.row, { category: item.category, isMove: false }), r.row) : entry
    if (accountPostings(entry).length > 1) return settledIn(entry, r.row)
    const side = otherSideOf(r, arriving.filter((x) => !now.has(x.r.entry)))
    if (!side) return settledIn(refiled(entry, r.row, { category: r.category, isMove: true }), r.row)
    now.set(side.r.entry, undefined)
    return joined(entry, entries.get(side.r.entry)!)
  }
  rows.forEach((r, i) => {
    const o = answers[i]
    if (o) now.set(r.entry, tied(r, o.nominal))
  })
  const revised = [...now.values()].filter((e) => e !== undefined), removed = [...now].flatMap(([id, e]) => (e ? [] : [id]))
  const sides = [...now.keys()].map((id) => entries.get(id)!).concat(revised).reduce((n, e) => n + accountPostings(e).length, 0)
  const adjustments = Array.from({ length: sides }, () => fresh.id() as EntryId)
  return { command: revised.length === 0 ? add : { domain: "together", commands: [add, { domain: "ledger", command: { kind: "recordStatement", added: [], revised, removed, adjustments } }] }, says }
}
