import { type Category, lineage } from "../contexts/ledger/index.ts"
import type { CategoryId } from "../shared-kernel/index.ts"

/** The colour key of what something was for: its top category's. Missing for a transfer, "" when nothing says. */
export const colourKey = (categories: ReadonlyArray<Category>) => {
  const up = lineage(categories)
  return (category: CategoryId | undefined, isMove: boolean): string | undefined => {
    const top = category === undefined ? undefined : up(category).at(-1)
    return top?.kind === "top" ? top.colorKey : isMove ? undefined : ""
  }
}
