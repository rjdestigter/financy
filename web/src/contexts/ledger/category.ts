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

/** The category in use that text names: by its path, "Food › Groceries" or "Food > Groceries", or by its name when only one has it. */
export const categoryCalled = (categories: ReadonlyArray<Category>) => {
  const active = categories.filter((c) => !c.archived), path = categoryPath(categories)
  return (text: string): CategoryId | undefined => {
    const said = text.split(/[›>]/).map((part) => part.trim().toLowerCase()).filter((part) => part !== "").join(" › ")
    if (said === "") return undefined
    const named = active.filter((c) => c.name.trim().toLowerCase() === said)
    return active.find((c) => path(c.id).toLowerCase() === said)?.id ?? (named.length === 1 ? named[0]!.id : undefined)
  }
}
