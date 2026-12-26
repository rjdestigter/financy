import type { CategoryId, PartId, RowId } from "../../shared-kernel/index.ts"
import { isImported, type RegisterRow } from "../ledger/index.ts"
import { filesPayees, hasSameText, type PayeeRule, plain, ruleFits, shortestText } from "./payee-rule.ts"

/* Filing what waits by the rules, and the rules that come of filing: picking a category for a payee makes one, and so does a new name. */

/**
 * The bank's words for a row. Those from before they were kept are its payee, or the note a rule put them in when it renamed it.
 * Undefined when a note no rule explains leaves that unclear: what someone typed is never taken for them.
 */
export const bankWords = (rules: ReadonlyArray<PayeeRule>, { account, memo, payee, posting }: RegisterRow): string | undefined => {
  const kept = posting.bank?.description
  if (kept !== undefined) return kept.trim()
  const isRenamed = rules.some((r) => r.renameTo === payee && ruleFits(r, memo, account))
  return (isRenamed ? memo : memo === "" ? payee : undefined)?.trim()
}

const isSplit = (r: RegisterRow): boolean => r.parts.some((p) => p.line)
const needsCategory = (r: RegisterRow): boolean => r.posting.needsReview === true

/** What these rules file of what needs a category, each by the first that fits it. */
export const filedBy = (rules: ReadonlyArray<PayeeRule>, all: ReadonlyArray<PayeeRule>, rows: ReadonlyArray<RegisterRow>): ReadonlyMap<PayeeRule, ReadonlyArray<RowId>> => {
  const filing = rules.filter(filesPayees)
  return byRule(rows.filter(needsCategory), (row) => {
    // What the bank said is what counts, since a rule may have renamed the payee since. For "contains" the name it has now will do too.
    const words = isImported(row.posting) ? bankWords(all, row) : row.payee
    return filing.find((r) => (words !== undefined && ruleFits(r, words, row.account)) || (!r.whole && ruleFits(r, row.payee, row.account)))
  })
}

const byRule = (rows: ReadonlyArray<RegisterRow>, ruleFor: (r: RegisterRow) => PayeeRule | undefined): ReadonlyMap<PayeeRule, ReadonlyArray<RowId>> => {
  const found = rows.flatMap((r) => {
    const rule = ruleFor(r)
    return rule ? [{ row: r.row, rule }] : []
  })
  return new Map([...Map.groupBy(found, (f) => f.rule)].map(([rule, of]) => [rule, of.map((f) => f.row)]))
}

/** A row someone picked a category for, with the bank's words where its name was changed at the same time. */
export interface Taught {
  readonly row: RegisterRow
  readonly category: CategoryId
  readonly words: string | undefined
}

export interface Learned {
  /** New ones, to go last, so none comes before one the person made. */
  readonly made: ReadonlyArray<PayeeRule>
  /** Ones that fit already but filed nothing, and now do. */
  readonly changed: ReadonlyArray<PayeeRule>
}

/**
 * The rules that come of it: each for the whole of what the bank said, and nothing longer. A payee another rule files already is left to
 * that one.
 */
export const learned = (rules: ReadonlyArray<PayeeRule>, taught: ReadonlyArray<Taught>, newId: () => string): Learned =>
  taught.reduce<Learned>((so, { category, row, words }) => {
    if (!isImported(row.posting) || row.isMove || isSplit(row) || words === undefined) return so
    const text = plain(words)
    if (text.length < shortestText) return so
    const now = rules.map((r) => so.changed.find((c) => c.id === r.id) ?? r), known = [...now, ...so.made]
    if (known.some((r) => filesPayees(r) && ruleFits(r, words, row.account))) return so
    const same = known.find((r) => hasSameText(r, { contains: [text], whole: true }))
    if (!same) return { ...so, made: [...so.made, { id: newId() as PartId, contains: [text], isTransfer: false, categoryID: category, whole: true }] }
    // One that names this payee does both, and one with nothing chosen yet gets its category. Not when a rule that files has its words in that text, spaced some other way: it would lose them.
    const isTaken = known.some((r) => filesPayees(r) && r.contains.some((t) => text.includes(plain(t))))
    return isTaken ? so : { ...so, changed: [...so.changed, { ...same, categoryID: category }] }
  }, { made: [], changed: [] })

/**
 * What else a learned rule files: what waits with exactly its words, when no rule before it files them. One in lines waits to be looked at,
 * so nothing is filed that would surprise.
 */
export const filedByLearned = (rules: ReadonlyArray<PayeeRule>, { changed, made }: Learned, rows: ReadonlyArray<RegisterRow>): ReadonlyMap<PayeeRule, ReadonlyArray<RowId>> => {
  const isNew = new Set([...changed, ...made].map((r) => r.id))
  return byRule(rows.filter((r) => needsCategory(r) && !isSplit(r)), (row) => {
    const words = bankWords(rules, row)
    const first = words === undefined ? undefined : rules.find((r) => filesPayees(r) && ruleFits(r, words, row.account))
    return first && isNew.has(first.id) ? first : undefined
  })
}

// ── A rule for a name ───────────────────────────────────────────────────────────────────────────────────────────────

/** Offered once someone gives an imported payee another name: these words are called that from now on. */
export interface SuggestedName {
  /** As the statement had them. */
  readonly words: string
  readonly name: string
  /** The one that was renamed. */
  readonly row: RowId
}

const wholeOf = ({ words }: SuggestedName) => ({ contains: [plain(words)], whole: true })
/** One for each set of words: naming them again replaces it. */
export const isSameSuggestion = (a: SuggestedName, b: SuggestedName): boolean => plain(a.words) === plain(b.words)

export interface NameRule {
  /** The one with the same words, which gets the name. Undefined where a new one is made. */
  readonly on: PayeeRule | undefined
  /** The others with these words and another name, the latest first. */
  readonly others: ReadonlyArray<RegisterRow>
}

/** What the suggestion would do. Undefined once it doesn't fit: the payee is called something else, or a rule names those words. */
export const nameRule = (rules: ReadonlyArray<PayeeRule>, rows: ReadonlyArray<RegisterRow>, s: SuggestedName): NameRule | undefined => {
  const renamed = rows.find((r) => r.row === s.row)
  if (renamed?.payee !== s.name) return undefined
  const first = rules.find((r) => ruleFits(r, s.words, renamed.account)), same = rules.filter((r) => hasSameText(r, wholeOf(s)))
  if (first?.renameTo !== undefined || same.length > 1 || (same[0] && same[0] !== first)) return undefined
  const [on] = same
  const others = rows.filter((r) => {
    if (r.row === s.row || !isImported(r.posting) || r.payee === s.name) return false
    const words = bankWords(rules, r)
    if (words === undefined || plain(words) !== plain(s.words)) return false
    return on === undefined || rules.find((x) => ruleFits(x, words, r.account)) === on
  })
  return { on, others: others.toSorted((a, b) => b.day - a.day) }
}

/** The suggestion that comes of a new name, if it's worth one. */
export const suggestedName = (rules: ReadonlyArray<PayeeRule>, rows: ReadonlyArray<RegisterRow>, was: RegisterRow): SuggestedName | undefined => {
  const now = rows.find((r) => r.row === was.row), words = bankWords(rules, was)
  if (!isImported(was.posting) || !now || now.payee === was.payee || words === undefined || words.length < shortestText) return undefined
  if (now.payee.toLowerCase() === words.toLowerCase()) return undefined
  const s: SuggestedName = { words, name: now.payee, row: was.row }
  return nameRule(rules, rows, s) && s
}

export const namingRule = (s: SuggestedName, id: PartId): PayeeRule => ({ id, isTransfer: false, renameTo: s.name, ...wholeOf(s) })
