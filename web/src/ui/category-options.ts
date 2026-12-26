import type { Household } from "../contexts/household/index.ts"
import { categoryPath } from "../contexts/ledger/index.ts"
import type { CategoryId } from "../shared-kernel/index.ts"

/** The id of "No category". */
export const nowhere = "none"

/** Categories money can be filed under, in the order of their names. The one it has stays, also when it's not used any more. */
export const categoryOptions = (h: Household, has: CategoryId | undefined, none = "No category") => {
  const path = categoryPath(h.ledger.categories)
  return [
    { id: nowhere, name: none },
    ...h.ledger.categories.filter((c) => !c.archived || c.id === has).map((c) => ({ id: c.id as string, name: path(c.id) }))
      .toSorted((a, b) => a.name.localeCompare(b.name))
  ]
}

