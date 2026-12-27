import { type CategoryId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { Category } from "../ledger/index.ts"
import { bookOf, movedInto } from "./book.ts"
import type { Budget } from "./budget.ts"
import type { PastSpending } from "./history.ts"
import { monthOf, monthsBetween, nextMonth } from "./month.ts"
import { planOf, plannedIn } from "./plans.ts"
import { type BudgetFacts, sectionIn, topsOf } from "./section.ts"

/** What's built up in a category that's set aside for. It's a running balance, not an account. */
export interface Pot {
  readonly category: Category
  /** Put in each month. */
  readonly monthly: Cents
  readonly balance: Cents
  readonly spentThisMonth: Cents
  /** What it's for: the next payment out of it. */
  readonly due: PotDue | undefined
}
export interface PotDue {
  readonly day: Day
  readonly amount: Cents
  /** What won't be there by then. Nothing when it's on track. */
  readonly short: Cents
  /** What a month would get there. Undefined when it's on track, or due before another month is put in. */
  readonly needed: Cents | undefined
}

export interface PotsInput {
  readonly budget: Budget
  readonly facts: BudgetFacts
  readonly past: PastSpending
  readonly today: Day
  /** The next payment with a part under a category, and what that part is. */
  readonly nextDue: (category: CategoryId) => { readonly day: Day; readonly amount: Cents } | undefined
}

const dueOf = ({ budget, nextDue }: PotsInput, category: CategoryId, month: Day, balance: Cents): PotDue | undefined => {
  const next = nextDue(category)
  if (!next) return undefined
  const months = Math.max(monthsBetween(month, next.day), 0)
  const toCome = Money.sum(Array.from({ length: months }, (_, i) => plannedIn(budget, category, nextMonth(month, i + 1))))
  const short = Money.cents(Math.max(next.amount - balance - toCome, 0))
  return { ...next, short, needed: short > 0 && months > 0 ? Money.cents(Math.ceil((next.amount - balance) / months)) : undefined }
}

/** Every pot, as of the end of a month. Money isn't in one before its month, so a later month shows today's. */
export const potsIn = (input: PotsInput, shown: Day): ReadonlyArray<Pot> => {
  const { budget, facts, past, today } = input, month = Days.earliest(monthOf(shown), monthOf(today))
  const { isIncome, isIrregular } = topsOf(facts.categories), headings = new Set(facts.categories.flatMap((c) => (c.kind === "inside" && !c.archived ? [c.parent] : [])))
  const mentioned = new Set(bookOf(budget).adjustments.flatMap((a) => (a.target.kind === "room" ? [] : [a.target.category])))
  return facts.categories.flatMap((category): ReadonlyArray<Pot> => {
    const { id } = category, plan = planOf(budget, id)
    if (isIncome(id) || (category.archived && plan.monthly === 0)) return []
    if (sectionIn(plan, { isIrregular: isIrregular(id), isSet: false, regular: Money.zero }) !== "setAside") return []
    const start = plan.potStart === undefined ? (past.firstDay === undefined ? month : monthOf(past.firstDay)) : monthOf(plan.potStart)
    const spentIn = (m: Day): Cents => past.spentIn(m).get(id) ?? Money.zero
    const first = past.firstDay === undefined ? start : Days.earliest(start, monthOf(past.firstDay))
    const isFunded = plan.monthly !== 0 || plan.potOpening !== undefined || mentioned.has(id) || [plan.only, plan.history].some((of) => Object.values(of ?? {}).some((a) => a !== 0))
    const isSpentFrom = Array.from({ length: Math.max(monthsBetween(first, month) + 1, 0) }, (_, i) => nextMonth(first, i)).some((m) => past.spentIn(m).has(id))
    // A heading holds one only once something is in it. Any other always does, so it can be planned.
    if (!isFunded && !isSpentFrom && (headings.has(id) || category.archived)) return []
    const balance = Money.sum([plan.potOpening ?? Money.zero, ...Array.from({ length: Math.max(monthsBetween(start, month) + 1, 0) }, (_, i) => nextMonth(start, i)).map((m) =>
      Money.cents(plannedIn(budget, id, m) + movedInto(budget, { kind: "pot", category: id }, m) - spentIn(m)))])
    return [{ category, monthly: plannedIn(budget, id, month), balance, spentThisMonth: spentIn(month), due: dueOf(input, id, month, balance) }]
  })
}
