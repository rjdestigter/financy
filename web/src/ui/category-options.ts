import type { Household } from "../contexts/household/index.ts"
import { categoryPath } from "../contexts/ledger/index.ts"
import type { CategoryId } from "../shared-kernel/index.ts"
import type { Option } from "./picker.tsx"

/** The id of "No category". */
export const nowhere = "none"

/** Categories money can be filed under, in the order of their names. The one it has stays, also when it's not used any more. */
export const categoryOptions = (h: Household, has: CategoryId | undefined, none = "No category"): ReadonlyArray<Option<string>> => {
  const path = categoryPath(h.ledger.categories)
  return [
    { id: nowhere, name: none },
    ...h.ledger.categories.filter((c) => !c.archived || c.id === has).map((c) => ({ id: c.id as string, name: path(c.id) }))
      .toSorted((a, b) => a.name.localeCompare(b.name))
  ]
}


export const likely = "Likely", theRest = "All the others"
/**
 * The likely ones under a heading of their own, still to be picked like any other. The one it has goes before them: a list opens at that one,
 * and would have the likely ones out of sight.
 */
export const likelyFirst = (options: ReadonlyArray<Option<string>>, usual: ReadonlyArray<CategoryId>, now?: CategoryId): ReadonlyArray<Option<string>> => {
  const named = (id: string) => options.filter((o) => o.id === id), none = named(nowhere), has = now === undefined ? [] : named(now), top = usual.flatMap(named).filter((o) => !has.includes(o))
  const first = [...none, ...has, ...top]
  return top.length === 0 ? options : [
    ...none, ...has.map((o) => ({ ...o, under: "Now" })), ...top.map((o) => ({ ...o, under: likely })), ...options.filter((o) => !first.includes(o)).map((o) => ({ ...o, under: theRest }))
  ]
}
