import { Equal } from "effect"
import type { Household } from "./household.ts"

/**
 * The way back from one change. It puts back the whole household, so it's only offered while the household is still as the
 * change left it: once anything else has changed, going back would lose that too.
 */
export interface Undo {
  readonly before: Household
  readonly after: Household
}

export const undoOf = (before: Household, after: Household): Undo => ({ before, after })

/** Whether going back takes back this change and nothing else. */
export const isSafe = (undo: Undo, now: Household): boolean => now === undo.after || Equal.equals(now, undo.after)
