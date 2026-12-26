import type { AccountId, Cents, Day } from "../../shared-kernel/index.ts"

/** How far a statement's row can be from an entry typed in, in days, to stand for it. */
export const typedInWithin = 7

interface Dated {
  readonly account: AccountId
  readonly day: Day
  readonly amount: Cents
}
export interface TypedEntry extends Dated {
  /** Its payee, and what its scheduled item is known by. */
  readonly names: ReadonlyArray<string>
}

/**
 * Which typed-in entry each row stands for: the same account and amount, a week apart at most. Paired across the whole file,
 * the nearest first and then a row that names it, so that an earlier row of the same amount can't take the one another row is
 * for. Two as near go by their days, so the file's order doesn't matter. By their places in the two lists.
 */
export const typedInPairs = (rows: ReadonlyArray<Dated & { readonly words: string }>, typed: ReadonlyArray<TypedEntry>): ReadonlyMap<number, number> => {
  const alike = (x: Dated): string => `${x.account}|${x.amount}`
  const entries = Map.groupBy(typed.map((t, entry) => ({ ...t, entry })), alike)
  const names = (words: string, some: ReadonlyArray<string>) => some.some((n) => n !== "" && words.toLowerCase().includes(n.toLowerCase()))
  const could = rows.flatMap((r, row) =>
    (entries.get(alike(r)) ?? []).flatMap((e) => {
      const apart = Math.abs(e.day - r.day)
      return apart > typedInWithin ? [] : [{ row, entry: e.entry, apart, days: r.day + e.day, unnamed: names(r.words, e.names) ? 0 : 1 }]
    })).toSorted((a, b) => a.apart - b.apart || a.unnamed - b.unnamed || a.days - b.days || a.row - b.row || a.entry - b.entry)
  const pairs = new Map<number, number>(), taken = new Set<number>()
  for (const { entry, row } of could) {
    if (pairs.has(row) || taken.has(entry)) continue
    pairs.set(row, entry)
    taken.add(entry)
  }
  return pairs
}
