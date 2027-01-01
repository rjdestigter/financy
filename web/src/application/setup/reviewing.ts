import { Result } from "effect"
import { change, type Household, type HouseholdCommand } from "../../contexts/household/index.ts"
import { type Account, categoryPath, register } from "../../contexts/ledger/index.ts"
import { isSure, type RegularItem } from "../../contexts/regularity/index.ts"
import { type AccountId, type CategoryId, type Day, type EntryId, Money, type RowId } from "../../shared-kernel/index.ts"
import { mainAccount } from "../account-view.ts"
import { type Fresh, together } from "../dealing.ts"
import { regularItems, scheduleRegular, stillFound } from "../regular-items.ts"
import { type CardPayment, habitOf } from "./card-payment.ts"
import { everydayAccount } from "./first-forecast.ts"
import { likelyCategory } from "./likely-category.ts"

/* What repeats, as the person has gone through it. A tick belongs to the transactions it was put on, as items are found again after each change. */

/** An item the person was shown, by its transactions as the bank's files have them, and what they made of it. */
export interface Looked {
  readonly at: ReadonlySet<string>
  /** Undefined: left as it was. */
  readonly isOn?: boolean
  /** What they said it's for, as the category's path: a household that's worked out again has other ids. Undefined inside: it has none. */
  readonly under?: { readonly path: string | undefined }
}
export interface FoundItem {
  /** With the category it's scheduled under: what they said, or else what it's probably for. */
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
  const items = regularItems(h).map((item) => ({ item, at: new Set(item.rows.map((r) => prints.get(r) ?? r)) })), mine = matched(items, looked), path = categoryPath(h.ledger.categories)
  return items.map(({ at, item }) => {
    const { isOn, under } = mine.get(item) ?? {}, category = under ? h.ledger.categories.find((c) => path(c.id) === under.path)?.id : likelyCategory(h, item)
    return { item: { ...item, category }, isOn: isOn ?? isSure(item), isSeen: mine.has(item), looked: { at, ...(isOn === undefined ? {} : { isOn }), ...(under === undefined ? {} : { under }) } }
  })
}

/** All of these have been in front of the person. What they made of one that isn't found just now is kept, for when it is again. */
export const lookedAt = (looked: ReadonlyArray<Looked>, found: ReadonlyArray<FoundItem>): ReadonlyArray<Looked> =>
  [...found.map((f) => f.looked), ...looked.filter((l) => !found.some((f) => shared(f.looked.at, l.at) > 0))]

export const turned = (found: ReadonlyArray<FoundItem>, one: FoundItem, isOn: boolean): ReadonlyArray<FoundItem> =>
  found.map((f) => (f === one ? { ...f, isOn, isSeen: true, looked: { ...f.looked, isOn } } : f))

export const filed = (h: Household, found: ReadonlyArray<FoundItem>, one: FoundItem, category: CategoryId | undefined): ReadonlyArray<FoundItem> =>
  found.map((f) => (f === one ? { ...f, item: { ...f.item, category }, isSeen: true, looked: { ...f.looked, under: { path: category && categoryPath(h.ledger.categories)(category) } } } : f))

/** How a card is paid, as the person said it here. */
export interface CardPaid { readonly card: AccountId; readonly payment: CardPayment; readonly from: AccountId | undefined }

/** Leaves the setup, with what was kept scheduled. With no account made, the household starts with an empty one. */
export const finishing = (h: Household, found: ReadonlyArray<FoundItem>, { fresh, today }: { readonly today: Day; readonly fresh: () => Fresh }, cards: ReadonlyArray<CardPaid> = []): HouseholdCommand => {
  const done: HouseholdCommand = { domain: "preferences", command: { kind: "finishSetup" } }
  if (h.ledger.accounts.length === 0) {
    const account: Account = { id: fresh().id() as AccountId, name: "Chequing", kind: "chequing", known: { amount: Money.zero, day: today }, includeInCash: true, waitingForBalance: true }
    return together([done, { domain: "ledger", command: { kind: "openAccount", account, entry: fresh().id() as EntryId } }])
  }
  // Overview follows the first chequing account, so that's the one they were just shown.
  const main = mainAccount(h), everyday = everydayAccount(h), isMoved = main && everyday?.kind === "chequing" && everyday.id !== main.id
  const first = together([
    done, ...(isMoved ? [{ domain: "ledger", command: { kind: "moveAccount", account: everyday.id, onto: main.id } } as const] : []),
    ...cards.map(({ card, from, payment }) => ({ domain: "ledger", command: { kind: "setCardPayment", card, habit: habitOf(payment), from } }) as const)
  ])
  // Each is scheduled in what the ones before it left.
  return together(found.filter((f) => f.isOn).reduce<{ readonly so: Household; readonly commands: ReadonlyArray<HouseholdCommand> }>(({ commands, so }, { item }) => {
    const now = stillFound(so, item)
    if (!now) return { commands, so }
    const { command } = scheduleRegular(so, { ...now, category: item.category }, fresh())
    return { so: Result.getOrThrow(change(so, command)), commands: [...commands, command] }
  }, { so: Result.getOrThrow(change(h, first)), commands: [first] }).commands)
}
/** The household as setting up leaves it. */
export const finish = (h: Household, found: ReadonlyArray<FoundItem>, work: Parameters<typeof finishing>[2], cards?: ReadonlyArray<CardPaid>): Household =>
  Result.getOrThrow(change(h, finishing(h, found, work, cards)))
