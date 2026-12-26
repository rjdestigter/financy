import { type CategoryId, type Cents, Money } from "../../shared-kernel/index.ts"
import type { Category } from "../ledger/index.ts"
import { topsOf } from "./section.ts"

/* Where money went or came from over a period, against another one, by category. */

/** A part of what's recorded, signed as the money moved: below zero is money out. */
export interface Moved {
  readonly amount: Cents
  readonly category?: CategoryId | undefined
}

/** What a row adds up. */
export type RowOf =
  | { readonly kind: "category"; readonly category: CategoryId; /** Only what's filed on it directly, beside the ones inside it. */ readonly isGeneral: boolean; readonly covers: ReadonlySet<CategoryId> }
  | { readonly kind: "notFiled" }
  | { readonly kind: "payee"; readonly key: string }

export interface PeriodRow {
  readonly id: string
  readonly name: string
  readonly of: RowOf
  /** The way the row's side goes: spent, or received. Below zero, more came back than went. */
  readonly amount: Cents
  /** In the period it's set against, if any. */
  readonly before: Cents | undefined
  /** What's inside it, the largest first. */
  readonly inside: ReadonlyArray<PeriodRow>
}

export type Side = "in" | "out"

/** Which side a part is on. What's under income is money in, whichever way it goes; what isn't filed goes by its sign. */
export const sideOf = (categories: ReadonlyArray<Category>) => {
  const { isIncome } = topsOf(categories)
  return ({ amount, category }: Moved): Side => ((category === undefined ? amount > 0 : isIncome(category)) ? "in" : "out")
}

const toward = (side: Side, amount: Cents): Cents => (side === "in" ? amount : Money.negate(amount))

export const largestFirst = (a: PeriodRow, b: PeriodRow): number =>
  Number(a.of.kind === "notFiled") - Number(b.of.kind === "notFiled") || b.amount - a.amount || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0)

const byCategory = (parts: ReadonlyArray<Moved>, side: Side): ReadonlyMap<CategoryId | undefined, Cents> =>
  new Map([...Map.groupBy(parts, (p) => p.category)].map(([c, some]) => [c, toward(side, Money.sum(some.map((p) => p.amount)))]))

/** A side of a period by top category, with what's inside each. What nets out to nothing still shows, and what isn't filed comes last. */
export const rowsByCategory = (categories: ReadonlyArray<Category>, side: Side, now: ReadonlyArray<Moved>, before: ReadonlyArray<Moved> | undefined): ReadonlyArray<PeriodRow> => {
  const on = sideOf(categories), mine = (parts: ReadonlyArray<Moved>) => byCategory(parts.filter((p) => p.amount !== 0 && on(p) === side), side)
  const its = mine(now), past = before && mine(before), known = new Set(categories.map((c) => c.id)), inside = Map.groupBy(categories, (c) => (c.kind === "inside" ? c.parent : undefined))
  const own = (id: CategoryId | undefined) => ({ amount: its.get(id) ?? Money.zero, before: past && (past.get(id) ?? Money.zero) }), has = (id: CategoryId | undefined): boolean => its.has(id) || past?.has(id) === true
  const rowOf = ({ id, name }: Category): ReadonlyArray<PeriodRow> => {
    const children = (inside.get(id) ?? []).flatMap(rowOf), mine = own(id)
    if (!has(id) && children.length === 0) return []
    const general: ReadonlyArray<PeriodRow> = has(id) && children.length > 0
      ? [{ id: `${id} general`, name: `${name}, general`, of: { kind: "category", category: id, isGeneral: true, covers: new Set([id]) }, ...mine, inside: [] }] : []
    return [{
      id, name, of: { kind: "category", category: id, isGeneral: false, covers: new Set([id, ...children.flatMap((c) => (c.of.kind === "category" ? [...c.of.covers] : []))]) },
      amount: Money.sum([mine.amount, ...children.map((c) => c.amount)]), before: mine.before === undefined ? undefined : Money.sum([mine.before, ...children.map((c) => c.before ?? Money.zero)]),
      inside: [...children, ...general].toSorted(largestFirst)
    }]
  }
  return [
    // One whose parent is gone shows at the top, so nothing that counts is lost.
    ...categories.filter((c) => c.kind === "top" || !known.has(c.parent)).flatMap(rowOf),
    ...(has(undefined) ? [{ id: "not filed", name: "Not filed yet", of: { kind: "notFiled" as const }, ...own(undefined), inside: [] }] : [])
  ].toSorted(largestFirst)
}

/** What a row's amount does against the other period's. */
export type Change = { readonly kind: "more" | "less"; readonly by: Cents } | { readonly kind: "same" } | { readonly kind: "new" }

/** Closer than a dollar is the same. */
const sameWithin = 100
export const changeFrom = (amount: Cents, before: Cents): Change => {
  const by = Money.subtract(amount, before)
  return before === 0 && amount !== 0 ? { kind: "new" } : Math.abs(by) < sameWithin ? { kind: "same" } : by > 0 ? { kind: "more", by } : { kind: "less", by: Money.negate(by) }
}
