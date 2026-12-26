import { type AccountId, type Day, Days, type RowId } from "../../shared-kernel/index.ts"
import type { Transaction5 } from "./file.ts"

/** How far apart the two sides of an imported move can clear, in days. */
export const clearingWindow = 3

/** The leaving side first. */
export type Move = readonly [from: Transaction5, to: Transaction5]

const canBeASide = (t: Transaction5): boolean => t.isTransfer && t.amount !== 0

const areTwoSides = (a: Transaction5, b: Transaction5): boolean =>
  a.accountID !== b.accountID && a.amount + b.amount === 0

const leavingFirst = (a: Transaction5, b: Transaction5): Move => (a.amount < 0 ? [a, b] : [b, a])

/**
 * The transfers whose two sides are both in the file. A version 5 file has a transaction for each side and only links the
 * typed-in ones, by giving both the same `pairID`. Imported sides are joined by amount and day, and only when each is the
 * other's one possible match. One that stands for a scheduled transfer (`goesTo`) only matches in the account that goes to,
 * and is matched before the rest. A guess that could be wrong isn't made: those sides stay apart, in transit, and no balance
 * depends on it.
 */
export const findMoves = (
  transactions: ReadonlyArray<Transaction5>,
  accounts: ReadonlySet<AccountId>,
  goesTo: (t: Transaction5) => AccountId | undefined = () => undefined
): ReadonlyArray<Move> => {
  const sides = transactions.filter((t) => canBeASide(t) && accounts.has(t.accountID))
  const pairs = [...Map.groupBy(transactions.filter((t) => t.pairID !== undefined), (t) => t.pairID).values()]
    .filter((pair) => pair.length === 2)
  const paired = new Set<RowId>(pairs.flat().map((t) => t.id))
  const linked = pairs.flatMap(([a, b]): ReadonlyArray<Move> =>
    a && b && sides.includes(a) && sides.includes(b) && areTwoSides(a, b) ? [leavingFirst(a, b)] : [])

  // One whose other side was deleted since can still be a match for an imported one.
  const loose = sides.filter((t) => !paired.has(t.id) && !t.lines?.length)
  const leaving = Map.groupBy(loose.filter((t) => t.amount < 0), goesTo)
  const arriving = loose.filter((t) => t.amount > 0)
  const sent = [...leaving].flatMap(([to, out]) =>
    to === undefined ? [] : onlyMatches(out, arriving.filter((t) => t.accountID === to)))
  const taken = new Set(sent.map(([, to]) => to))
  return [...linked, ...sent, ...onlyMatches(leaving.get(undefined) ?? [], arriving.filter((t) => !taken.has(t)))]
}

/** Those among two lists that can only be each other's side. */
const onlyMatches = (out: ReadonlyArray<Transaction5>, into: ReadonlyArray<Transaction5>): ReadonlyArray<Move> => {
  const sizeAndDay = (amount: number, day: Day): string => `${Math.abs(amount)}@${day}`
  const byDay = (all: ReadonlyArray<Transaction5>) => Map.groupBy(all, (t) => sizeAndDay(t.amount, t.date))
  const [leaving, arriving] = [byDay(out), byDay(into)]
  const candidates = (t: Transaction5, among: typeof leaving): ReadonlyArray<Transaction5> =>
    Array.from({ length: 2 * clearingWindow + 1 }, (_, i) => Days.addDays(t.date, i - clearingWindow))
      .flatMap((day) => among.get(sizeAndDay(t.amount, day)) ?? [])
      .filter((o) => areTwoSides(t, o))
  return out.flatMap((t): ReadonlyArray<Move> => {
    const [only, ...others] = candidates(t, arriving)
    return only && others.length === 0 && candidates(only, leaving).length === 1 ? [[t, only]] : []
  })
}
