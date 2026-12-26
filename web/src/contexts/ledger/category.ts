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
