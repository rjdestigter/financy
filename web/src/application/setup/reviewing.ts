import { Result } from "effect"
import { change, type Household } from "../../contexts/household/index.ts"
import { type Account, register } from "../../contexts/ledger/index.ts"
import { isSure, type RegularItem } from "../../contexts/regularity/index.ts"
import { type AccountId, type Day, type EntryId, Money, type RowId } from "../../shared-kernel/index.ts"
import { mainAccount } from "../account-view.ts"
import type { Fresh } from "../dealing.ts"
import { regularItems, scheduleRegular, stillFound } from "../regular-items.ts"
import { everydayAccount } from "./first-forecast.ts"

/* What repeats, as the person has gone through it. A tick belongs to the transactions it was put on, as items are found again after each change. */

/** An item the person was shown, by its transactions as the bank's files have them, and what they made of it. */
export interface Looked {
  readonly at: ReadonlySet<string>
  /** Undefined: left as it was. */
  readonly isOn?: boolean
}
export interface FoundItem {
  readonly item: RegularItem
  readonly isOn: boolean
  readonly isSeen: boolean
  readonly looked: Looked
}

const shared = (a: ReadonlySet<string>, b: ReadonlySet<string>): number => [...a].filter((x) => b.has(x)).length

/** For each item, the one of all they looked at that it shares most transactions with, which goes to no other. */
const matched = (items: ReadonlyArray<{ readonly item: RegularItem; readonly at: ReadonlySet<string> }>, looked: ReadonlyArray<Looked>): ReadonlyMap<RegularItem, Looked> => {
  const mine = new Map<RegularItem, Looked>()
  for (const l of looked) {
    const [best] = items.filter((i) => !mine.has(i.item)).map((i) => ({ item: i.item, both: shared(i.at, l.at) })).filter((i) => i.both > 0).toSorted((a, b) => b.both - a.both)
    if (best) mine.set(best.item, l)
  }
  return mine
}

/** What repeats now, each with what the person made of it. */
export const foundItems = (h: Household, looked: ReadonlyArray<Looked>): ReadonlyArray<FoundItem> => {
  const prints = new Map<RowId, string>(register(h.ledger).map((r) => [r.row, r.posting.bank?.fingerprint ?? r.row]))
  const items = regularItems(h).map((item) => ({ item, at: new Set(item.rows.map((r) => prints.get(r) ?? r)) })), mine = matched(items, looked)
  return items.map(({ at, item }) => {
    const isOn = mine.get(item)?.isOn
    return { item, isOn: isOn ?? isSure(item), isSeen: mine.has(item), looked: { at, ...(isOn === undefined ? {} : { isOn }) } }
  })
}

/** All of these have been in front of the person. What they made of one that isn't found just now is kept, for when it is again. */
export const lookedAt = (looked: ReadonlyArray<Looked>, found: ReadonlyArray<FoundItem>): ReadonlyArray<Looked> =>
  [...found.map((f) => f.looked), ...looked.filter((l) => !found.some((f) => shared(f.looked.at, l.at) > 0))]

export const turned = (found: ReadonlyArray<FoundItem>, one: FoundItem, isOn: boolean): ReadonlyArray<FoundItem> =>
  found.map((f) => (f === one ? { ...f, isOn, isSeen: true, looked: { ...f.looked, isOn } } : f))

/** The household as setting up leaves it, with what was kept scheduled. With no account made, it starts with an empty one. */
export const finish = (h: Household, found: ReadonlyArray<FoundItem>, { fresh, today }: { readonly today: Day; readonly fresh: () => Fresh }): Household => {
  const { setupPending: _, ...preferences } = h.preferences, ready: Household = { ...h, preferences: { ...preferences, nextSteps: true } }
  if (h.ledger.accounts.length > 0) {
    // Overview follows the first chequing account, so that's the one they were just shown.
    const main = mainAccount(ready), everyday = everydayAccount(ready)
    const first = main && everyday?.kind === "chequing" && everyday.id !== main.id
      ? Result.getOrThrow(change(ready, { domain: "ledger", command: { kind: "moveAccount", account: everyday.id, onto: main.id } })) : ready
    return found.filter((f) => f.isOn).reduce((so, { item }) => {
      const now = stillFound(so, item)
      return now ? Result.getOrThrow(change(so, scheduleRegular(so, now, fresh()).command)) : so
    }, first)
  }
  const account: Account = { id: fresh().id() as AccountId, name: "Chequing", kind: "chequing", known: { amount: Money.zero, day: today }, includeInCash: true, waitingForBalance: true }
  return Result.getOrThrow(change(ready, { domain: "ledger", command: { kind: "openAccount", account, entry: fresh().id() as EntryId } }))
}
