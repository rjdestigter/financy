import { type AccountId, type Day, Days, type RowId } from "../../shared-kernel/index.ts"
import type { Transaction5 } from "./file.ts"

/** How far apart the two sides of an imported move can clear, in days. */
export const clearingWindow = 3

/** The leaving side first. */
export type Move = readonly [from: Transaction5, to: Transaction5]

const canBeASide = (t: Transaction5): boolean => t.isTransfer && !t.lines?.length && t.amount !== 0

const areTwoSides = (a: Transaction5, b: Transaction5): boolean =>
  a.accountID !== b.accountID && a.amount + b.amount === 0

const leavingFirst = (a: Transaction5, b: Transaction5): Move => (a.amount < 0 ? [a, b] : [b, a])

/**
 * The transfers whose two sides are both in the file. A version 5 file has a transaction for each side and only links the
 * typed-in ones, so imported sides are joined by amount and day, and only when each is the other's one possible match. A
 * guess that could be wrong isn't made: those sides stay apart, in transit, and no balance depends on it.
 */
export const findMoves = (transactions: ReadonlyArray<Transaction5>, accounts: ReadonlySet<AccountId>): ReadonlyArray<Move> => {
  const sides = transactions.filter((t) => canBeASide(t) && accounts.has(t.accountID))
  const byId = new Map(sides.map((t) => [t.id, t]))

  const linked = sides.flatMap((t): ReadonlyArray<Move> => {
    const other = t.pairID && byId.get(t.pairID)
    return other && other.pairID === t.id && t.amount < 0 && areTwoSides(t, other) ? [leavingFirst(t, other)] : []
  })

  const taken = new Set<RowId>(linked.flat().map((t) => t.id))
  const loose = sides.filter((t) => t.pairID === undefined && !taken.has(t.id))
  const byAmountAndDay = Map.groupBy(loose, (t) => `${t.amount}@${t.date}`)
  const candidates = (t: Transaction5): ReadonlyArray<Transaction5> =>
    Array.from({ length: 2 * clearingWindow + 1 }, (_, i): Day => Days.addDays(t.date, i - clearingWindow))
      .flatMap((day) => byAmountAndDay.get(`${-t.amount}@${day}`) ?? [])
      .filter((o) => areTwoSides(t, o))

  const matched = loose.filter((t) => t.amount < 0).flatMap((t): ReadonlyArray<Move> => {
    const [only, ...others] = candidates(t)
    return only && others.length === 0 && candidates(only).length === 1 ? [leavingFirst(t, only)] : []
  })
  return [...linked, ...matched]
}
