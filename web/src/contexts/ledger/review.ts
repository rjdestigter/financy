import { type CategoryId, type EntryId, remembered, type RowId } from "../../shared-kernel/index.ts"
import { refiled } from "./as-the-bank-has.ts"
import { accountPostings, type RecordedEntry } from "./entry.ts"
import type { Ledger } from "./ledger.ts"
import { register, type RegisterRow, registerRows } from "./register.ts"

/* To review: what an import couldn't file, then what a payee rule filed and nobody has looked at. */

/** What's said of a row that waits. */
export type ReviewChoice =
  | { readonly kind: "category"; readonly category: CategoryId }
  /** One side of a move between the household's own accounts. */
  | { readonly kind: "transfer" }
  /** Without a category, or as the rule filed it. */
  | { readonly kind: "leaveAsIs" }

/** Filed by a payee rule and not looked at yet. */
export const isFiledByRule = ({ posting }: Pick<RegisterRow, "posting">): boolean => posting.awaitingReview === true && posting.needsReview !== true
export const waits = ({ posting }: Pick<RegisterRow, "posting">): boolean => posting.needsReview === true || posting.awaitingReview === true

/** What waits: the ones without a category first, then what rules filed. The newest of each first, and one day's in the order they came in. */
export const toReview = remembered((ledger: Ledger): ReadonlyArray<RegisterRow> =>
  register(ledger).filter(waits).toSorted((a, b) => Number(isFiledByRule(a)) - Number(isFiledByRule(b)) || b.day - a.day))

const hasLines = (r: RegisterRow): boolean => r.parts.some((p) => p.line)

/**
 * Whether a choice can be made for a row. What a rule filed that has lines isn't given one category, which would hide theirs, nor is
 * one whose other side is known, which is a move whatever's said.
 */
export const takesChoice = (r: RegisterRow, choice: ReviewChoice, entry: RecordedEntry): boolean =>
  waits(r) && (choice.kind === "leaveAsIs" || (!(isFiledByRule(r) && hasLines(r)) && accountPostings(entry).length === 1))

const looked = (entry: RecordedEntry, row: RowId): RecordedEntry => ({
  ...entry, postings: entry.postings.map((p) => {
    if (p.to !== "account" || p.row !== row) return p
    const { awaitingReview: _, needsReview: __, ...posting } = p
    return posting
  })
})

/** The entry of a bank's row that's a move now, or isn't one any more. Then nobody has said what it was for, so it waits for that. */
export const saidToMove = (entry: RecordedEntry, row: RowId, isMove: boolean): RecordedEntry => {
  const now = looked(refiled(entry, row, { category: undefined, isMove }), row)
  return isMove ? now : { ...now, postings: now.postings.map((p) => (p.to === "account" && p.row === row ? { ...p, needsReview: true } : p)) }
}

/** The entries that change when these rows are looked at, as chosen. Rows that don't wait are left alone. */
export const reviewed = (ledger: Ledger, rows: ReadonlySet<RowId>, choice: ReviewChoice): ReadonlyArray<RecordedEntry> => {
  const changed = new Map<EntryId, RecordedEntry>(), entries = new Map(ledger.entries.flatMap((e) => (e.kind === "recorded" ? [[e.id, e] as const] : [])))
  for (const { entry: id, row } of toReview(ledger).filter((r) => rows.has(r.row))) {
    const entry = changed.get(id) ?? entries.get(id)!, r = registerRows(entry).find((x) => x.row === row)!
    if (!takesChoice(r, choice, entry)) continue
    changed.set(id, looked(choice.kind === "leaveAsIs" ? entry
      : refiled(entry, row, choice.kind === "transfer" ? { category: undefined, isMove: true } : { category: choice.category, isMove: false }), row))
  }
  return [...changed.values()]
}
