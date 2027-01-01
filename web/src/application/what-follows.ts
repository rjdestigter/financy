import { Result } from "effect"
import { change, type Household, type HouseholdCommand } from "../contexts/household/index.ts"
import { categoryPath, register, type RegisterRow } from "../contexts/ledger/index.ts"
import type { CategoryId, Day, ScheduledItemId } from "../shared-kernel/index.ts"
import { type Fresh, together } from "./dealing.ts"
import { receiptsAfter } from "./receipts.ts"

/* What a change brings with it by itself: one with the change, and undone with it. */

export interface Follows {
  readonly command: HouseholdCommand
  /** Told after what the change says of itself. */
  readonly says?: string
}

/**
 * Filing what an item was paid with says what the item is for too, when it had no category. Only what's filed just now does: an item
 * someone left without one on purpose keeps that through imports and merged categories. The latest payment decides.
 */
export const itemsFiledWith = (before: Household, after: Household, today: Day): Follows | undefined => {
  // One whose category was taken away just now was meant to have none.
  const had = new Set(before.scheduling.items.flatMap((i) => (i.category === undefined ? [] : [i.id])))
  const open = new Set(after.scheduling.items.flatMap((i) => (i.category === undefined && i.flow.kind !== "transfer" && !had.has(i.id) ? [i.id] : [])))
  if (open.size === 0 || before.ledger === after.ledger) return undefined
  /** What a payment is for, when all of it is for one thing. */
  const whole = ({ parts }: RegisterRow): CategoryId | undefined => (parts.every((p) => p.category === parts[0]?.category) ? parts[0]?.category : undefined)
  const was = new Map(register(before.ledger).map((r) => [r.row, r])), found = new Map<ScheduledItemId, { readonly day: Day; readonly category: CategoryId }>()
  // Filed just now: it was here before, and either went under another or stays where a rule had put it, now that someone looked. Not because a category was merged.
  const inUse = new Set(after.ledger.categories.map((c) => c.id)), isFiledNow = (r: RegisterRow, category: CategoryId): boolean => {
    const then = was.get(r.row)
    return then !== undefined && then.parts.every((p) => p.category === undefined || inUse.has(p.category)) && (whole(then) !== category || (then.posting.needsReview === true && !r.posting.needsReview))
  }
  for (const r of register(after.ledger)) {
    const { day, isMove, posting: { settles } } = r, category = whole(r)
    if (!settles || category === undefined || isMove || !isFiledNow(r, category) || !open.has(settles.item)) continue
    if (day >= (found.get(settles.item)?.day ?? -Infinity)) found.set(settles.item, { day, category })
  }
  if (found.size === 0) return undefined
  const path = categoryPath(after.ledger.categories), filed = after.scheduling.items.flatMap((i) => (found.has(i.id) ? [{ item: i, category: found.get(i.id)!.category }] : [])), [first] = filed
  return {
    command: together(filed.map(({ category, item }): HouseholdCommand => ({ domain: "scheduling", command: { kind: "editItem", item: item.id, edit: { category }, today } }))),
    says: filed.length === 1 ? `${first!.item.name} on Scheduled is under ${path(first!.category)} now too.` : `${filed.length} items on Scheduled have their category now too.`
  }
}

/** Receipts that fit what's here now, and the items that got a category. */
export const whatFollows = (before: Household, after: Household, today: Day, fresh: Fresh): Follows | undefined => {
  const receipts = receiptsAfter(after, fresh)?.command, then = receipts === undefined ? after : Result.getOrElse(change(after, receipts), () => after), items = itemsFiledWith(before, then, today)
  const commands = [receipts, items?.command].filter((c) => c !== undefined)
  return commands.length === 0 ? undefined : { command: together(commands), ...(items?.says === undefined ? {} : { says: items.says }) }
}
