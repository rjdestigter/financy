import { Result } from "effect"
import { change, type Household } from "../../../contexts/household/index.ts"
import { hasSameText, type PayeeRule, shortestText } from "../../../contexts/importing/index.ts"
import { isFiledByRule, problemWithMoving, problemWithNewCategory, problemWithRenaming, toReview } from "../../../contexts/ledger/index.ts"
import type { CategoryId, PartId } from "../../../shared-kernel/index.ts"
import { type NotDealt, refuse } from "../../dealing.ts"
import { fileUnder, reviewRows, rulingFrom } from "../../review.ts"
import { flag, type Given, needed, oneOf, phrases, text } from "../arguments.ts"
import { accountNamed, categoryNamed, maybe, transactionMeant, whichOne } from "../finding.ts"
import { answers, type Asked, did, mayRead, tool } from "../tool.ts"
import { counted, listed, mediumDate, pathOf, shownMove } from "../words.ts"

/* Where money is filed: one transaction, a payee from now on, and the categories themselves. */

const nameOf = (h: Household, id: CategoryId): string => h.ledger.categories.find((c) => c.id === id)?.name ?? "that category"
const waiting = (h: Household) => toReview(h.ledger).filter((r) => !isFiledByRule(r))

// ── One transaction ─────────────────────────────────────────────────────────────────────────────────────────────────

const filing = { ...whichOne, category: needed(text("e.g. \"Groceries\" or \"Food › Groceries\".")) }
const file = ({ category: name, ...which }: Given<typeof filing>, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, learnsRules } = asked, { row } = yield* transactionMeant(h, which), category = yield* categoryNamed(h, "category", name)
  const reads = mayRead(asked), lines = row.parts.filter((p) => p.line).length, on = `${row.payee || "It"} on ${mediumDate(row.day)}`
  // An id finds it whatever amount came along, so one that's wrong doesn't bring out the right one.
  const isSent = which.amount !== undefined && Math.abs(which.amount) === Math.abs(row.amount)
  const what = `${on} (${shownMove(h, row.amount, row.account, undefined, reads || isSent)})`, there = pathOf(h, category), called = `${row.payee || "it"} (${mediumDate(row.day)})`
  if (row.isMove) return yield* refuse(`${what} is a move between the user's own accounts, which isn't filed under a category. The user can change that in the app.`)
  if (lines > 0) return yield* refuse(`${what} is split into ${counted(lines, "line")}, each with its own category (a receipt, a bill or a pay statement). The user can change the lines in the app.`)
  if (row.category === category) {
    // Saying it's right is the look it waited for.
    return yield* isFiledByRule(row) ? did(
      (yield* reviewRows(h, new Set([row.row]), { kind: "leaveAsIs" }, fresh, { learns: false })).command,
      `${what} stays under ${there}, as a payee rule filed it. It's off the list to review.`, `checked ${called} is right under ${nameOf(h, category)}.`
    ) : answers(`${what} is already under ${there}. Nothing changed.`)
  }
  const { command } = yield* fileUnder(h, row.row, category, fresh, { learns: learnsRules }), after = Result.getOrElse(change(h, command), () => h)
  const known = new Map(h.importing.payeeRules.map((r) => [r.id, r])), rule = after.importing.payeeRules.find((r) => known.get(r.id) !== r), isNew = rule && !known.has(rule.id)
  const others = waiting(h).length - waiting(after).length - (row.posting.needsReview ? 1 : 0), was = row.category
  // The bank's words can say more than the payee's name does.
  const fits = rule && (reads ? `descriptions with “${rule.contains[0]}”` : "this payee's transactions")
  return yield* did(command, [
    `Filed ${what} under ${there}.`, was === undefined ? "It had no category." : `It was under ${pathOf(h, was)}.`,
    !rule ? "Only this transaction changed." : isNew ? `It also added a rule, last in the list: ${fits} are filed there from now on.` : `The rule that was there for it files ${fits} there from now on.`,
    ...(rule && others > 0 ? [`It filed ${others} more waiting for a category.`] : [])
  ].join(" "), `filed ${called} under ${nameOf(h, category)}${!rule ? "" : isNew ? ", and made a rule to file it there from now on" : ", and its rule files it there from now on"}.`)
})

// ── A payee from now on ─────────────────────────────────────────────────────────────────────────────────────────────

const ruling = {
  contains: needed(phrases("Text in the description, e.g. [\"northside market\"]. Any of them matches, ignoring capitals. At least 3 letters each.")),
  category: text("A category path from get_finance_context, e.g. \"Food › Groceries\"."),
  transfer: flag("true instead of `category`: these are moves between the user's own accounts."), account: text("Optional: only on this account, by name.")
}
const filesAs = (h: Household, { categoryID, isTransfer }: PayeeRule): string =>
  isTransfer ? "taken as moves between the user's own accounts" : categoryID === undefined ? "not filing anything yet" : `filed under ${pathOf(h, categoryID)}`
const addRule = ({ account: on, category: name, contains, transfer: isTransfer = false }: Given<typeof ruling>, { fresh, household: h }: Asked) => Result.gen(function*() {
  const words = [...new Set(contains.map((t) => t.toLowerCase()))]
  if (words.length === 0 || words.some((t) => t.length < shortestText)) return yield* refuse(`\`contains\` needs text of at least ${shortestText} letters each, e.g. ["northside market"].`)
  const categoryID = yield* maybe(name, (n) => categoryNamed(h, "category", n)), account = yield* maybe(on, (n) => accountNamed(h, n))
  if (isTransfer === (categoryID !== undefined)) {
    return yield* refuse(isTransfer ? "Give `category` or `transfer`, not both." : "It needs a `category`, or `transfer` true for moves between the user's own accounts.")
  }
  const quoted = `${listed(words.map((w) => `“${w}”`), "or")}${account ? ` on ${account.name}` : ""}`
  const rule: PayeeRule = { id: fresh.id() as PartId, contains: words, isTransfer, ...(categoryID === undefined ? {} : { categoryID }), ...(account ? { accountID: account.id } : {}) }
  const same = h.importing.payeeRules.find((r) => hasSameText(r, rule))
  if (same) return yield* refuse(`A rule for ${quoted} is already there: what it fits is ${filesAs(h, same)}.`)
  const { command, filed } = rulingFrom(h, rule)
  return yield* did(
    command, `Added a rule: descriptions with ${quoted} are ${filesAs(h, rule)}. It goes ahead of the other rules, and imports to come follow it. ${
      filed === 0 ? "Nothing waiting for a category fits it now." : `It filed ${counted(filed, "transaction")} that ${filed === 1 ? "was" : "were"} waiting for a category.`}`,
    `added a rule filing ${quoted} under ${categoryID === undefined ? "transfers" : nameOf(h, categoryID)}${filed > 0 ? ` (${filed} filed)` : ""}.`)
})

// ── The categories ──────────────────────────────────────────────────────────────────────────────────────────────────

const managing = {
  // More than it does, so that what stays with the person at the screen is answered in words of its own.
  action: { ...needed(oneOf(["add", "rename", "move", "merge", "archive", "delete", "remove"])), schema: { type: "string", enum: ["add", "rename", "move"] } },
  category: text("The category acted on, as a path from get_finance_context, e.g. \"Food › Coffee\". For add, the new one's name only."),
  name: text("For rename: the new name."), under: text("For add and move: the category it goes inside, by path. Left out or empty: the top level, a group of its own.")
}
/** Without the › that separates the parts of a path. */
const plainName = (field: string, name: string | undefined, without: string): Result.Result<string, NotDealt> => name === undefined ? refuse(without)
  : /[›>]/.test(name) ? refuse(`\`${field}\` “${name}” has › in it. Give the name only; the group it goes in is \`under\`.`) : Result.succeed(name)
const manage = ({ action, category, name, under }: Given<typeof managing>, { fresh, household: h }: Asked) => Result.gen(function*() {
  if (action === "merge") return yield* refuse("Merging stays in Settings › Categories.")
  if (action === "archive" || action === "delete" || action === "remove") return yield* refuse("Archiving and deleting stay in Settings › Categories.")
  const { categories } = h.ledger, parent = action === "rename" ? undefined : yield* maybe(under, (n) => categoryNamed(h, "under", n))
  const where = parent === undefined ? "at the top level" : `under ${pathOf(h, parent)}`, right = (problem: string | undefined) => (problem === undefined ? Result.void : refuse(problem))
  if (action === "add") {
    const id = fresh.id() as CategoryId, called = yield* plainName("category", category, "`category` needs the new category's name.")
    yield* right(problemWithNewCategory(categories, { name: called, parent }))
    const path = parent === undefined ? called : `${pathOf(h, parent)} › ${called}`
    return yield* did({ domain: "ledger", command: { kind: "addCategory", category: { id, name: called, parent } } }, `Added the category ${path} ${where}. It has no plan yet; the Budget sets one.`, `added the category ${path}.`)
  }
  if (category === undefined) return yield* refuse("`category` needs the category to change, as a path from get_finance_context.")
  const id = yield* categoryNamed(h, "category", category), was = pathOf(h, id), it = categories.find((c) => c.id === id)!, stays = "What's filed under it stays with it."
  if (action === "rename") {
    const called = yield* plainName("name", name, "`name` needs the new name.")
    if (called === it.name) return yield* refuse(`${was} is already called that.`)
    yield* right(problemWithRenaming(categories, id, called))
    const now = [...was.split(" › ").slice(0, -1), called].join(" › ")
    return yield* did({ domain: "ledger", command: { kind: "renameCategory", category: id, name: called } }, `Renamed ${was} to ${now}. ${stays}`, `renamed ${was} to ${now}.`)
  }
  if ((it.kind === "inside" ? it.parent : undefined) === parent) return yield* refuse(`${was} is already ${where}.`)
  yield* right(problemWithMoving(categories, id, parent))
  const now = parent === undefined ? it.name : `${pathOf(h, parent)} › ${it.name}`, inside = categories.filter((c) => c.id !== id && pathOf(h, c.id).startsWith(`${was} › `)).length
  return yield* did({ domain: "ledger", command: { kind: "moveCategory", category: id, parent } },
    `Moved ${was} to ${now}${inside === 0 ? "" : `, with the ${counted(inside, "category", "categories")} inside it`}. ${stays}`, `moved ${was} to ${now}.`)
})

export const filingWhatWasSpent = {
  categorize_transaction: tool("Files a transaction that's already in the app under a category. Pick it out with `id` (from get_calendar, status recorded), or with `payee`, `date` and, if there's more than one that day, `amount`. `category` is a name or path from get_finance_context. A transaction split into lines (a receipt, a bill, a pay statement) or a move between accounts is left alone. Unless the user turned it off on Import, an imported one's payee also gets a rule, so the next import files it the same way, and others waiting for a category with exactly the same description are filed with it; the answer says when, and how many.", filing, file),
  add_payee_rule: tool("Adds a rule that files transactions by their description from now on, like Import's \"File all like this\": it goes ahead of the other rules, files at once everything waiting for a category that it fits, and files imports to come. Give `category`, or `transfer` true for a move between the user's own accounts. Refused when a rule with the same text and account is there.", ruling, addRule),
  manage_category: tool("Adds a category, renames one, or moves one (with everything inside it) into another or to the top level, as Settings › Categories does. What's filed under a category, its plans and its rules stay with it. Up to 3 levels, like Utilities › Electricity › Usage, and no two categories in a group share a name. Merging, archiving and deleting stay in Settings › Categories.", managing, manage)
}
