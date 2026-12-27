import { lastDayOf, monthOf } from "../../contexts/budgeting/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { register, type RegisterRow } from "../../contexts/ledger/index.ts"
import { type CategoryId, type Cents, type Day, Money } from "../../shared-kernel/index.ts"
import { recordedIn } from "./counting.ts"

/** Spending in a month that isn't filed. */
export interface Unfiled {
  readonly row: RegisterRow
  /** Of it all, or of the lines that aren't. */
  readonly amount: Cents
  /** What its payee went under the last time. None when some of it is filed: filing the whole would move that too. */
  readonly guess: CategoryId | undefined
}

/** The newest first. */
export const unfiledIn = (h: Household, day: Day): ReadonlyArray<Unfiled> => {
  const month = monthOf(day), open = Map.groupBy(recordedIn(h)(month).parts.filter((p) => p.category === undefined && p.out > 0), (p) => p.payment)
  if (open.size === 0) return []
  const plain = (payee: string): string => payee.trim().toLowerCase(), used = new Set(h.ledger.categories.filter((c) => !c.archived).map((c) => c.id)), rows = register(h.ledger)
  const last = new Map<string, { readonly day: Day; readonly category: CategoryId }>()
  for (const { category, day, isMove, payee } of rows) {
    if (isMove || category === undefined || !used.has(category)) continue
    const known = last.get(plain(payee))
    if (!known || known.day <= day) last.set(plain(payee), { day, category })
  }
  return rows.filter((r) => r.day >= month && r.day <= lastDayOf(month) && open.has(r.row) && !r.isMove)
    .map((row): Unfiled => ({ row, amount: Money.sum(open.get(row.row)!.map((p) => p.out)), guess: row.parts.some((p) => p.category !== undefined) ? undefined : last.get(plain(row.payee))?.category }))
    .toSorted((a, b) => b.row.day - a.row.day)
}
