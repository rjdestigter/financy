import { type CategoryId, type Cents, type Day, Money } from "../../shared-kernel/index.ts"
import { type BudgetMonth, type BudgetNode, flattened, hasOwnActivity } from "./month-budget.ts"
import { lastDayOf } from "./month.ts"
import type { Section, SetBy } from "./section.ts"

/** A day-to-day plan and the spending it covers: a category, and the ones inside it with no plan of their own. */
export interface PlanRow {
  readonly node: BudgetNode
  readonly planned: Cents
  readonly spent: Cents
  readonly scheduled: Cents
  readonly left: Cents
  /** The category itself first, then those that share its plan. */
  readonly categories: ReadonlyArray<CategoryId>
  /** It's in the budget. Without a plan, and none above it to share, it isn't. */
  readonly isPlanned: boolean
}

interface Shared {
  readonly holder: BudgetNode
  readonly nodes: ReadonlyArray<BudgetNode>
}

/** Down from a category: which plan each day-to-day one is under. A fixed or set-aside one in between breaks the chain. */
const plansIn = (n: BudgetNode, holder?: Array<BudgetNode>): ReadonlyArray<Shared> => {
  if (n.section !== "dayToDay") return n.inside.flatMap((c) => plansIn(c))
  if (holder && n.planned === 0 && !n.isPlanned) {
    holder.push(n)
    return n.inside.flatMap((c) => plansIn(c, holder))
  }
  const mine = [n], below = n.inside.flatMap((c) => plansIn(c, mine))
  return [{ holder: n, nodes: mine }, ...below]
}

/** Every day-to-day row, in the order of the categories, with those that aren't in the budget. */
export const planRows = ({ tops }: Pick<BudgetMonth, "tops">): ReadonlyArray<PlanRow> =>
  tops.flatMap((n) => plansIn(n)).flatMap(({ holder, nodes }) => {
    const spent = Money.sum(nodes.map((n) => n.spent)), scheduled = Money.sum(nodes.map((n) => n.scheduled)), { isPlanned, planned } = holder
    // A heading with nothing of its own, and nothing sharing it, isn't a plan.
    return !isPlanned && spent === 0 && scheduled === 0 && holder.inside.length > 0 && nodes.length === 1 ? []
      : [{ node: holder, planned, spent, scheduled, left: Money.cents(planned - spent - scheduled), categories: nodes.map((n) => n.category.id), isPlanned }]
  })

/** Day-to-day categories with no plan and none to share. What's spent there still comes off what's left. */
export const notInBudget = (b: BudgetMonth): ReadonlyArray<BudgetNode> => {
  const nodes = new Map(b.nodes.map((n) => [n.category.id, n]))
  return planRows(b).filter((r) => !r.isPlanned).flatMap((r) => r.categories.map((c) => nodes.get(c)!)).filter((n) => n.inside.length === 0 || hasOwnActivity(n))
}

/** Where a category is in a month. None is anywhere else. */
export type Place =
  | { readonly kind: "ownRow" }
  | { readonly kind: "shares"; readonly holder: string }
  | { readonly kind: "notInBudget" }
  | { readonly kind: "elsewhere"; readonly section: Exclude<Section, "dayToDay">; readonly setBy: SetBy | undefined }

export const placeOf = (b: BudgetMonth, category: CategoryId): Place => {
  const node = b.nodes.find((n) => n.category.id === category)
  if (node && node.section !== "dayToDay") return { kind: "elsewhere", section: node.section, setBy: node.setBy }
  const row = planRows(b).find((r) => r.isPlanned && r.categories.includes(category))
  return !row ? { kind: "notInBudget" } : row.node.category.id === category ? { kind: "ownRow" } : { kind: "shares", holder: row.node.category.name }
}

/**
 * The categories inside a day-to-day row that show in another section, nearest first. One inside those isn't named again, nor one inside a
 * category with a row of its own.
 */
export const elsewhereIn = ({ node }: PlanRow): ReadonlyArray<BudgetNode> => {
  const below = (n: BudgetNode): ReadonlyArray<BudgetNode> => n.inside.flatMap((c) =>
    c.section !== "dayToDay" ? (c.category.archived && !flattened(c).some(hasOwnActivity) ? [] : [c]) : c.isPlanned ? [] : below(c))
  return below(node)
}

/** What covering moves would be ignored by a plan the bills, the pay or the mortgage set. */
export const takesCovering = ({ isPlanned, node }: PlanRow): boolean => node.setBy === undefined && isPlanned

/** Where money to cover a row can come from: the other plans with something left, most first. None once the month is over. */
export const coverSources = (b: BudgetMonth, row: PlanRow, today: Day): ReadonlyArray<PlanRow> =>
  today > lastDayOf(b.month) || !takesCovering(row) ? []
    : planRows(b).filter((r) => r.node.category.id !== row.node.category.id && takesCovering(r) && r.left > 0).toSorted((x, y) => y.left - x.left)

/** What the row is over by, or what the source has when that's less. Next month covers the whole. */
export const coverAmount = (row: PlanRow, from: PlanRow | "nextMonth"): Cents => {
  const over = Math.max(-row.left, 0)
  return Money.cents(from === "nextMonth" ? over : Math.min(over, Math.max(from.left, 0)))
}
