import type { HouseholdCommand } from "../contexts/household/index.ts"
import type { Category, CategoryRole } from "../contexts/ledger/index.ts"
import { type CategoryId, nameKey } from "../shared-kernel/index.ts"

/* The categories that something needs before it can be filed, such as the parts of a pay or of a mortgage's payment. */

/** One with this name that has no job yet. */
export const hasNoRole = (c: Category, name: string): boolean => c.role === undefined && nameKey(c.name) === nameKey(name)

/** Makes the category for a role inside a group, when there's none. One that has the name already gets the job. */
export const withRole = (categories: ReadonlyArray<Category>, group: CategoryId, role: CategoryRole, name: string, id: () => string): ReadonlyArray<HouseholdCommand> => {
  const there = categories.find((c) => c.kind === "inside" && c.parent === group && hasNoRole(c, name))
  return categories.some((c) => c.role === role) ? [] : [{
    domain: "ledger", command: there ? { kind: "giveRole", category: there.id, role } : { kind: "addCategory", category: { id: id() as CategoryId, name, parent: group, role } }
  }]
}
