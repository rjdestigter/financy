import type { Household } from "../contexts/household/index.ts"
import { register, type RegisterRow } from "../contexts/ledger/index.ts"
import { type CategoryId, type Cents, type Day, Days, type RowId } from "../shared-kernel/index.ts"
import { fold } from "./find.ts"

/** What's known of something that's being filed. */
export interface Filed {
  readonly payee: string
  readonly amount: Cents
  /** Where it is now, which isn't offered again. */
  readonly category?: CategoryId | undefined
  readonly row?: RowId | undefined
}

const ofPayee = 3, inAll = 4, lately = 90

/** By how often, and then the latest. */
const mostUsed = (rows: ReadonlyArray<RegisterRow>): ReadonlyArray<CategoryId> => {
  const used = rows.toSorted((a, b) => Days.daysBetween(b.day, a.day)).flatMap((r) => [...new Set(r.parts.flatMap((p) => p.category ?? []))]), latest = new Map(used.map((c, i) => [c, i]))
  return [...Map.groupBy(used, (c) => c)].toSorted(([a, x], [b, y]) => y.length - x.length || latest.get(b)! - latest.get(a)!).map(([c]) => c)
}

/** Where it would most likely go: where its payee went before, then where money in or out went lately. None of them is picked. */
export const usualCategories = (h: Household, { amount, category, payee, row }: Filed, today: Day): ReadonlyArray<CategoryId> => {
  const name = fold(payee.trim()), rows = register(h.ledger).filter((r) => r.row !== row && !r.isMove && r.amount < 0 === amount < 0), since = Days.addDays(today, -lately)
  const open = new Set(h.ledger.categories.flatMap((c) => (c.archived || c.id === category ? [] : [c.id]))), known = (ids: ReadonlyArray<CategoryId>) => ids.filter((c) => open.has(c))
  const its = name === "" ? [] : known(mostUsed(rows.filter((r) => fold(r.payee.trim()) === name))).slice(0, ofPayee)
  return [...new Set([...its, ...known(mostUsed(rows.filter((r) => r.day >= since)))])].slice(0, inAll)
}
