import { Schema } from "effect"
import { CategoryId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

/** A job the app gives a category, whatever it's renamed to. */
export const CategoryRole = Schema.Literals([
  "mortgage", "extraMortgage", "interest", "mortgageInterest", "mortgagePrincipal", "propertyTax",
  "salary", "incomeTax", "cpp", "ei", "rrspContribution", "payrollBenefits"
])
export type CategoryRole = typeof CategoryRole.Type

/** A top-level category sets the tone for everything inside it: colour, income, irregular. */
export const TopCategory = Schema.Struct({
  kind: Schema.Literal("top"),
  id: CategoryId,
  name: Schema.String,
  isIncome: Schema.Boolean,
  isIrregular: Schema.Boolean,
  colorKey: Schema.String,
  archived: opt(Schema.Boolean),
  role: opt(CategoryRole)
})
export type TopCategory = typeof TopCategory.Type

export const Subcategory = Schema.Struct({
  kind: Schema.Literal("inside"),
  id: CategoryId,
  name: Schema.String,
  parent: CategoryId,
  archived: opt(Schema.Boolean),
  role: opt(CategoryRole)
})
export type Subcategory = typeof Subcategory.Type

/** Where money came from or went: in a double-entry ledger, an income or expense account. */
export const Category = Schema.Union([TopCategory, Subcategory])
export type Category = typeof Category.Type

/** From a category up to its top level, itself first. Stops at a missing parent or a loop. */
export const lineage = (categories: ReadonlyArray<Category>) => {
  const byId = new Map(categories.map((c) => [c.id, c]))
  return (id: CategoryId): ReadonlyArray<Category> => {
    const out: Array<Category> = []
    let next = byId.get(id)
    while (next && !out.includes(next)) {
      out.push(next)
      next = next.kind === "inside" ? byId.get(next.parent) : undefined
    }
    return out
  }
}

/** "Utilities › Electricity › Usage", or "" for a category that isn't there. */
export const categoryPath = (categories: ReadonlyArray<Category>) => {
  const up = lineage(categories)
  return (id: CategoryId): string => up(id).map((c) => c.name).toReversed().join(" › ")
}

/**
 * The category that text names: by its path, "Food › Groceries" or "Food > Groceries", or by its name when only one has it. One in use comes before
 * an archived one, which is only looked for when asked.
 */
export const categoryCalled = (categories: ReadonlyArray<Category>, { orArchived = false }: { readonly orArchived?: boolean } = {}) => {
  const path = categoryPath(categories), inUse = categories.filter((c) => !c.archived), pools = orArchived ? [inUse, categories.filter((c) => c.archived)] : [inUse]
  return (text: string): CategoryId | undefined => {
    const said = text.split(/[›>]/).map((part) => part.trim().toLowerCase()).filter((part) => part !== "").join(" › ")
    if (said === "") return undefined
    for (const pool of pools) {
      const at = pool.filter((c) => path(c.id).toLowerCase() === said), named = at.length > 0 ? at : pool.filter((c) => c.name.trim().toLowerCase() === said)
      if (named.length > 0) return named.length === 1 ? named[0]!.id : undefined
    }
    return undefined
  }
}

// ── A new one ───────────────────────────────────────────────────────────────────────────────────────────────────────

/** Utilities › Electricity › Usage. */
const mostLevels = 3

export interface NewCategory {
  readonly id: CategoryId
  readonly name: string
  /** What it goes in. Undefined for a group of its own. */
  readonly parent: CategoryId | undefined
  /** The job the app gives it. */
  readonly role?: CategoryRole
}

const insideOf = (categories: ReadonlyArray<Category>, parent: CategoryId): ReadonlyArray<Category> => {
  const up = lineage(categories)
  return categories.filter((c) => c.id !== parent && up(c.id).some((above) => above.id === parent))
}

/** Why a category can't be added by that name there. Undefined when it can. */
export const problemWithNewCategory = (categories: ReadonlyArray<Category>, { name, parent }: Pick<NewCategory, "name" | "parent">): string | undefined => {
  const plain = (text: string): string => text.trim().toLowerCase(), typed = plain(name), isSame = (c: Category): boolean => plain(c.name) === typed
  const bringBack = (c: Category): string => (c.archived ? " It's archived: bring it back in Settings › Categories." : "")
  if (typed === "") return "Give it a name."
  if (parent === undefined) {
    const there = categories.find((c) => c.kind === "top" && isSame(c))
    return there && `There's already a group called ${there.name}.${bringBack(there)}`
  }
  const group = categories.find((c) => c.id === parent)
  if (!group) return "That group isn't there any more."
  if (lineage(categories)(parent).length >= mostLevels) return `${group.name} can't hold any more levels.`
  if (isSame(group)) return "That's the name of the group itself."
  const there = insideOf(categories, parent).find(isSame)
  return there && `${group.name} already has ${there.name}.${bringBack(there)}`
}

const colours = ["Income", "Mortgage", "Loans", "Home", "Irregular", "Utilities", "Food", "Gifts & donations", "Health", "Subscriptions", "Fees"]

// ── Another name, another place ─────────────────────────────────────────────────────────────────────────────────────

/** As they are, but with this one's name out of the way, so a check of names doesn't find itself. */
const nameless = (categories: ReadonlyArray<Category>, id: CategoryId): ReadonlyArray<Category> => categories.map((c) => (c.id === id ? { ...c, name: "" } : c))
const parentOf = (c: Category): CategoryId | undefined => (c.kind === "inside" ? c.parent : undefined)
const notThere = "That category isn't there any more."

/** Why a category can't be called that where it is. Undefined when it can. */
export const problemWithRenaming = (categories: ReadonlyArray<Category>, id: CategoryId, name: string): string | undefined => {
  const it = categories.find((c) => c.id === id)
  return it ? problemWithNewCategory(nameless(categories, id), { name, parent: parentOf(it) }) : notThere
}

/** Why a category, with everything inside it, can't go there: `parent` undefined is a group of its own. Undefined when it can. */
export const problemWithMoving = (categories: ReadonlyArray<Category>, id: CategoryId, parent: CategoryId | undefined): string | undefined => {
  const it = categories.find((c) => c.id === id), up = lineage(categories), inside = insideOf(categories, id)
  if (!it) return notThere
  if (parent === id || inside.some((c) => c.id === parent)) return `${it.name} can't go inside itself.`
  const levels = Math.max(...[it, ...inside].map((c) => up(c.id).length)) - up(id).length + 1
  if (parent !== undefined && up(parent).length + levels > mostLevels) return `That would make more than ${mostLevels} levels, like Utilities › Electricity › Usage.`
  return problemWithNewCategory(nameless(categories, id), { name: it.name, parent })
}

/** The categories with one in another place, after the last that's there, and everything inside it along. A group of its own stays the colour and the kind of money it was. */
export const withCategoryMoved = (categories: ReadonlyArray<Category>, id: CategoryId, parent: CategoryId | undefined): ReadonlyArray<Category> => {
  const it = categories.find((c) => c.id === id)!, along = new Set([id, ...insideOf(categories, id).map((c) => c.id)]), top = lineage(categories)(id).at(-1)
  const same = { id, name: it.name, ...(it.archived === undefined ? {} : { archived: it.archived }), ...(it.role === undefined ? {} : { role: it.role }) }
  const moved: Category = parent !== undefined ? { kind: "inside", ...same, parent }
    : top?.kind === "top" ? { kind: "top", ...same, isIncome: top.isIncome, isIrregular: top.isIrregular, colorKey: top.colorKey } : it
  const rest = categories.filter((c) => !along.has(c.id)), group = new Set(parent === undefined ? [] : [parent, ...insideOf(rest, parent).map((c) => c.id)])
  const at = parent === undefined ? rest.length : rest.findLastIndex((c) => group.has(c.id)) + 1
  return rest.toSpliced(at, 0, ...categories.flatMap((c) => (c.id === id ? [moved] : along.has(c.id) ? [c] : [])))
}

/** The categories with one more: after the last of its group, or at the end, in a colour no other group has yet. */
export const withCategory = (categories: ReadonlyArray<Category>, { id, name, parent, role }: NewCategory): ReadonlyArray<Category> => {
  const doing = role === undefined ? {} : { role }
  if (parent !== undefined) {
    const group = new Set([parent, ...insideOf(categories, parent).map((c) => c.id)])
    return categories.toSpliced(categories.findLastIndex((c) => group.has(c.id)) + 1, 0, { kind: "inside", id, name: name.trim(), parent, ...doing })
  }
  const used = new Set(categories.flatMap((c) => (c.kind === "top" ? [c.colorKey] : [])))
  return [...categories, { kind: "top", id, name: name.trim(), isIncome: false, isIrregular: false, colorKey: colours.find((c) => !used.has(c)) ?? colours.at(-1)!, ...doing }]
}
