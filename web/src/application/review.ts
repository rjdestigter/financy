import { Result } from "effect"
import { change, type Household, type HouseholdCommand } from "../contexts/household/index.ts"
import {
  bankWords, filedBy, filedByLearned, filesPayees, isSameSuggestion, learned, nameRule, namingRule, type PayeeRule, ruleFits, ruleLike, shortestText, type SuggestedName, suggestedName, type Taught
} from "../contexts/importing/index.ts"
import { categoryPath, filedAs, isFiledByRule, isImported, register, type RegisterRow, type ReviewChoice, type Told, toReview, waits } from "../contexts/ledger/index.ts"
import type { CategoryId, PartId, RowId } from "../shared-kernel/index.ts"
import { type Dealt, type Fresh, NotDealt } from "./dealing.ts"
import { fold } from "./find.ts"

/*
 * Clearing what an import left to look at, and the rules that file the next one. A choice changes what money is filed under and nothing
 * else: no amount, day, account or balance.
 */

type Doing = Result.Result<Dealt, NotDealt>
const refuse = (message: string): Doing => Result.fail(new NotDealt({ message }))
const ledger = (command: Extract<HouseholdCommand, { domain: "ledger" }>["command"]): HouseholdCommand => ({ domain: "ledger", command })
const rules = (command: Extract<HouseholdCommand, { domain: "importing" }>["command"]): HouseholdCommand => ({ domain: "importing", command })
const together = (commands: ReadonlyArray<HouseholdCommand>): HouseholdCommand => (commands.length === 1 ? commands[0]! : { domain: "together", commands })
/** Said once it's certain that it can be done. */
const doing = (h: Household, command: HouseholdCommand, says: string): Doing =>
  Result.match(change(h, command), { onFailure: ({ message }) => refuse(message), onSuccess: () => Result.succeed({ command, says }) })

const categoryName = (h: Household, id: string | undefined): string | undefined => h.ledger.categories.find((c) => c.id === id)?.name

// ── The list ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** How many are shown at once. The next ones come up as these are cleared. */
export const shownAtOnce = 25

export interface ToReview {
  readonly left: number
  readonly shown: ReadonlyArray<RegisterRow>
  readonly byRules: number
  /** "New from your imports. 4 need a category. 2 were filed by your rules: check they're right." Undefined when all is done. */
  readonly says: string | undefined
}

export const reviewList = (h: Household): ToReview => {
  const all = toReview(h.ledger), byRules = all.filter(isFiledByRule).length, need = all.length - byRules
  const parts = [
    ...(need > 0 ? [`${need} ${need === 1 ? "needs" : "need"} a category.`] : []),
    ...(byRules > 0 ? [`${byRules} ${byRules === 1 ? "was" : "were"} filed by your rules: check ${byRules === 1 ? "it's" : "they're"} right.`] : [])
  ]
  return { left: all.length, shown: all.slice(0, shownAtOnce), byRules, says: parts.length === 0 ? undefined : `New from your imports. ${parts.join(" ")}` }
}

/** Where the keyboard is in the list, and what's picked. */
export interface Cursor {
  readonly on: RowId | undefined
  readonly picked: ReadonlySet<RowId>
}

/**
 * Where it goes once a choice took rows off: picked ones that are still there stay picked. Otherwise the next one down that's still there,
 * else the first that came up, else the nearest above, with only it picked.
 */
export const settled = ({ on, picked }: Cursor, before: ReadonlyArray<RowId>, now: ReadonlyArray<RowId>): Cursor => {
  const kept = now.filter((r) => picked.has(r))
  if (kept[0]) return { on: on !== undefined && now.includes(on) ? on : kept[0], picked: new Set(kept) }
  const at = on === undefined ? -1 : before.indexOf(on), still = (r: RowId) => now.includes(r)
  const landed = at < 0 ? undefined : before.slice(at).find(still) ?? now.find((r) => !before.includes(r)) ?? before.slice(0, at).findLast(still)
  const to = landed ?? now[0]
  return { on: to, picked: new Set(to === undefined ? [] : [to]) }
}

/** Somewhere to file something: a category, or a move between the household's own accounts. */
export interface Place {
  readonly id: string
  readonly name: string
  readonly choice: ReviewChoice
}

const transfer: Place = { id: "transfer", name: "Transfer between my accounts", choice: { kind: "transfer" } }
/** Everywhere money can be filed, by the names of the categories with the ones they're inside. */
export const placesToFile = (h: Household): ReadonlyArray<Place> => {
  const path = categoryPath(h.ledger.categories)
  return [transfer, ...h.ledger.categories.filter((c) => !c.archived)
    .map((c): Place => ({ id: c.id, name: path(c.id), choice: { kind: "category", category: c.id } })).toSorted((a, b) => a.name.localeCompare(b.name))]
}

/** The ones with every word typed somewhere in their name, whatever the case and accents. */
export const placesNamed = (places: ReadonlyArray<Place>, typed: string): ReadonlyArray<Place> => {
  const words = fold(typed).split(/\s+/).filter((w) => w !== "")
  return places.filter(({ name }) => words.every((w) => fold(name).includes(w)))
}

// ── Rules at work ───────────────────────────────────────────────────────────────────────────────────────────────────

const choiceOf = ({ categoryID, isTransfer }: PayeeRule): ReviewChoice => (isTransfer || categoryID === undefined ? { kind: "transfer" } : { kind: "category", category: categoryID })
const filing = (found: ReadonlyMap<PayeeRule, ReadonlyArray<RowId>>): ReadonlyArray<HouseholdCommand> =>
  [...found].map(([rule, rows]) => ledger({ kind: "reviewRows", rows, choice: choiceOf(rule) }))

const learnedWords = (n: number, filed: number, payee: string | undefined): string => {
  if (n === 0) return ""
  const from = n > 1 ? ` ${n} of these payees will go there on their own from now on.` : ` ${payee ?? "One of these payees"} will go there on its own from now on.`
  return `${from}${filed > 0 ? ` ${filed} more waiting went there too.` : ""}`
}

/** A change that filed imported rows, with the rules that come of it. `rows` are the ones that teach, with the bank's words for them. */
const learning = (h: Household, command: HouseholdCommand, rows: ReadonlyMap<RowId, string | undefined>, { id }: Fresh, payee?: string): { readonly command: HouseholdCommand; readonly says: string } => {
  const after = Result.getOrElse(change(h, command), () => h), { payeeRules } = after.importing
  const taught = register(after.ledger).flatMap((row): ReadonlyArray<Taught> =>
    rows.has(row.row) && row.category !== undefined ? [{ row, category: row.category, words: rows.get(row.row) }] : [])
  const found = learned(payeeRules, taught, id), count = found.made.length + found.changed.length
  if (count === 0) return { command, says: "" }
  const teaching = [
    ...found.changed.map((rule) => rules({ kind: "changeRule", rule })), ...found.made.map((rule) => rules({ kind: "addRule", rule, at: "last" }))
  ]
  const known = Result.getOrElse(change(after, together(teaching)), () => after), others = filedByLearned(known.importing.payeeRules, found, register(known.ledger))
  const filed = filing(others)
  return { command: together([command, ...teaching, ...filed]), says: learnedWords(count, [...others.values()].flat().length, payee) }
}

/** Takes rows off the list as chosen. A category picked for one that had none makes a rule for its payee, while `learns` is on. */
export const reviewRows = (h: Household, rows: ReadonlySet<RowId>, choice: ReviewChoice, fresh: Fresh, { learns }: { readonly learns: boolean }): Doing => {
  const command = ledger({ kind: "reviewRows", rows: [...rows], choice })
  const waiting = toReview(h.ledger).filter((r) => rows.has(r.row)), after = change(h, command)
  if (Result.isFailure(after)) return refuse(after.failure.message)
  const left = new Set(toReview(after.success.ledger).map((r) => r.row)), taken = waiting.filter((r) => !left.has(r.row)), [first] = taken
  if (!first) {
    return refuse(waiting.length === 0 ? "That isn't waiting to be looked at any more."
      : `${waiting.length === 1 ? `${waiting[0]!.payee || "It"} is` : "Those are"} in lines with their own categories, or between two of your accounts. Open ${waiting.length === 1 ? "it" : "one"} to change that.`)
  }
  const isOne = taken.length === 1, payee = isOne ? first.payee || "1 transaction" : undefined, what = payee ?? `${taken.length} transactions`
  const passedOver = waiting.length > taken.length ? ` ${waiting.length - taken.length} already filed in lines or between your accounts ${waiting.length - taken.length === 1 ? "is" : "are"} still here.` : ""
  if (choice.kind === "transfer") return Result.succeed({ command, says: `Filed ${what} as ${isOne ? "a transfer" : "transfers"} between your accounts.${passedOver}` })
  if (choice.kind === "leaveAsIs") {
    const byRules = taken.filter(isFiledByRule).length
    return Result.succeed({
      command,
      says: byRules === taken.length ? `Kept ${what} as your rules filed ${isOne ? "it" : "them"}.`
        : byRules > 0 ? `Took ${what} off the list to review. The ones your rules filed keep their category.`
        : `Left ${what} without a category. ${isOne ? "It's" : "They're"} off the list to review.`
    })
  }
  // One a rule filed has a rule: a second would only fight it.
  const teaches = new Map(taken.filter((r) => learns && !isFiledByRule(r)).map((r) => [r.row, bankWords(h.importing.payeeRules, r)]))
  const { command: all, says } = learning(h, command, teaches, fresh, payee)
  return Result.succeed({ command: all, says: `Filed ${what} as ${categoryName(h, choice.category) ?? "that category"}.${says}${passedOver}` })
}

/** Everything a rule filed is right. */
export const keepFiledByRules = (h: Household, fresh: Fresh): Doing =>
  reviewRows(h, new Set(toReview(h.ledger).filter(isFiledByRule).map((r) => r.row)), { kind: "leaveAsIs" }, fresh, { learns: false })

const count = (n: number): string => `${n} transaction${n === 1 ? "" : "s"}`

/**
 * Those that only name what this rule fits. The first that fits gives the name, so this one would take it away if it came before
 * them, and as they file nothing they don't take anything from it.
 */
const namingWhatFits = (rules: ReadonlyArray<PayeeRule>, rule: PayeeRule, rows: ReadonlyArray<RegisterRow>): ReadonlyArray<PartId> => {
  const first = rows.flatMap((r) => {
    const words = isImported(r.posting) ? bankWords(rules, r) : undefined
    const names = words !== undefined && ruleFits(rule, words, r.account) ? rules.find((x) => ruleFits(x, words, r.account)) : undefined
    return names?.renameTo !== undefined && !filesPayees(names) ? [names.id] : []
  })
  return [...new Set(first)]
}

/** A rule for payees like this one, by what the bank calls it, and everything waiting that it fits. It comes before the others that file. */
export const fileAllLike = (h: Household, row: RegisterRow, to: Pick<PayeeRule, "categoryID" | "isTransfer">, { id }: Fresh): Doing => {
  const { payeeRules } = h.importing, words = isImported(row.posting) ? bankWords(payeeRules, row) : row.payee
  if (words === undefined) return refuse(`Nothing here says what the bank calls “${row.payee}”, so a rule can't go by it. File it on its own.`)
  const rule = ruleLike(words, id() as PartId, to)
  if (!rule) return refuse(`“${row.payee}” is too short to go by. File it on its own.`)
  const rows = register(h.ledger), found = filedBy([rule], [rule, ...payeeRules], rows)
  return doing(
    h, together([rules({ kind: "addRule", rule, at: "first", behind: namingWhatFits(payeeRules, rule, rows) }), ...filing(found)]),
    `Filed ${count(found.get(rule)?.length ?? 0)} containing “${rule.contains[0]}”. Future imports follow the same rule; you can change it under Rules.`
  )
}

/** Files what waits by the rules as they are now. */
export const reapplyRules = (h: Household): Doing => {
  const all = h.importing.payeeRules, found = filedBy(all, all, register(h.ledger)), n = [...found.values()].flat().length
  return n === 0 ? refuse("No uncategorized transactions match your rules.") : doing(h, together(filing(found)), `Filed ${count(n)} by your rules.`)
}

// ── Changing rules ──────────────────────────────────────────────────────────────────────────────────────────────────

/** An empty one, to be filled in. It fits nothing until it has words. */
export const newRule = (h: Household, { id }: Fresh): Doing =>
  doing(h, rules({ kind: "addRule", at: "last", rule: { id: id() as PartId, contains: [], isTransfer: false } }), "Added a rule.")
export const changeRule = (h: Household, rule: PayeeRule): Doing => {
  // One that came with short words keeps them: only what's typed now is held to it.
  const had = new Set(h.importing.payeeRules.find((r) => r.id === rule.id)?.contains), short = rule.contains.find((t) => !had.has(t) && t.trim().length < shortestText)
  return short === undefined ? doing(h, rules({ kind: "changeRule", rule }), `Changed the rule for ${ruleWords(rule)}.`)
    : refuse(`“${short}” would fit payees you didn't mean. Use ${shortestText} letters or more.`)
}
export const removeRule = (h: Household, rule: PayeeRule): Doing => doing(h, rules({ kind: "removeRule", rule: rule.id }), `Removed the rule for ${ruleWords(rule)}. What it filed stays filed.`)
const ruleWords = ({ contains }: PayeeRule): string => (contains.length === 0 ? "nothing yet" : `“${contains.join("”, “")}”`)

// ── Filing elsewhere ────────────────────────────────────────────────────────────────────────────────────────────────

/** Files one under a category from its row on another screen. */
export const fileUnder = (h: Household, row: RowId, category: CategoryId, fresh: Fresh, how: { readonly learns: boolean }): Doing => {
  const it = register(h.ledger).find((r) => r.row === row)
  if (!it) return refuse("That transaction isn't there any more.")
  if (waits(it)) return reviewRows(h, new Set([row]), { kind: "category", category }, fresh, how)
  const command = ledger({ kind: "fileRow", row, payee: it.payee, memo: it.memo, ...filedAs(it.parts, category) })
  const done = learning(h, command, how.learns ? new Map([[row, bankWords(h.importing.payeeRules, it)]]) : new Map(), fresh, it.payee)
  return doing(h, done.command, `Filed ${it.payee || "it"} as ${categoryName(h, category) ?? "that category"}.${done.says}`)
}

export interface Saved extends Dealt {
  /** The name it was given, offered as a rule. */
  readonly suggests: SuggestedName | undefined
}

/** An imported one saved in its sheet, with what can be learned from it: another category makes a rule, and another name offers one. */
export const teaching = (h: Household, { isImported, row }: Told, { command, says }: Dealt, fresh: Fresh, { learns }: { readonly learns: boolean }): Saved => {
  const plainly = { command, says, suggests: undefined }, after = change(h, command)
  const was = register(h.ledger).find((r) => r.row === row)
  if (!isImported || !was || Result.isFailure(after)) return plainly
  const now = register(after.success.ledger).find((r) => r.row === row)
  if (!now) return plainly
  const isFiledAnew = now.category !== was.category || now.isMove !== was.isMove
  // A note changed at the same time leaves it unclear which words were the bank's, unless those were kept.
  const isClear = now.memo === was.memo || was.posting.bank?.description !== undefined
  const words = bankWords(h.importing.payeeRules, was)
  const done = learning(h, command, learns && isFiledAnew && isClear ? new Map([[row, words]]) : new Map(), fresh, now.payee)
  const next = Result.getOrElse(change(h, done.command), () => after.success)
  const suggests = suggestedName(next.importing.payeeRules, register(next.ledger), was)
  return {
    command: done.command, suggests,
    says: suggests ? `Renamed it ${now.payee}.${done.says} To use this name every time, see Suggested rules on Import.`
      : done.says === "" ? says : `Filed ${now.payee} as ${categoryName(next, now.category)}.${done.says}`
  }
}

// ── Suggested rules ─────────────────────────────────────────────────────────────────────────────────────────────────

/** The newest first, one for each set of words. */
export const suggestedWith = (before: ReadonlyArray<SuggestedName>, s: SuggestedName): ReadonlyArray<SuggestedName> =>
  [s, ...before.filter((o) => !isSameSuggestion(o, s))]

export interface Suggestion {
  readonly suggested: SuggestedName
  /** A rule with these words is there already, and gets the name. */
  readonly isOnRule: boolean
  readonly others: ReadonlyArray<RegisterRow>
}

/** The ones that still fit. One that was taken, or whose payee is called something else now, comes back when that's undone. */
export const suggestions = (h: Household, all: ReadonlyArray<SuggestedName>): ReadonlyArray<Suggestion> =>
  all.flatMap((suggested) => {
    const rule = nameRule(h.importing.payeeRules, register(h.ledger), suggested)
    return rule ? [{ suggested, isOnRule: rule.on !== undefined, others: rule.others }] : []
  })

/** Makes the rule, and gives these the name too, with the bank's words as their note where they have none. */
export const takeSuggestion = (h: Household, s: SuggestedName, renaming: ReadonlySet<RowId>, { id }: Fresh): Doing => {
  const { payeeRules } = h.importing, rows = register(h.ledger), rule = nameRule(payeeRules, rows, s)
  if (!rule) return refuse("That doesn't fit any more: the payee or its rule was changed since.")
  const others = rule.others.filter((r) => renaming.has(r.row)), renamed = rows.find((r) => r.row === s.row)!
  const named = [renamed, ...others].map((r) => ({ row: r.row, payee: s.name, memo: r.memo || (r === renamed ? s.words : bankWords(payeeRules, r) ?? s.words) }))
  return doing(h, together([
    rules(rule.on ? { kind: "changeRule", rule: { ...rule.on, renameTo: s.name } } : { kind: "addRule", at: "first", rule: namingRule(s, id() as PartId) }),
    ledger({ kind: "renameRows", rows: named })
  ]), `“${s.words}” will be called ${s.name} on every import${rule.on ? ", by the rule that already files it" : ""}.${
    others.length === 0 ? "" : ` Renamed ${others.length} more transaction${others.length === 1 ? "" : "s"} too.`}`)
}
