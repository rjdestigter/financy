import { Match, Result, Schema } from "effect"
import { type CategoryId, type Cents, type Day, Days, Money, type PartId } from "../../shared-kernel/index.ts"
import { type Adjustment, bookOf, firstOpenMonth, isClosed, isSameTarget, makeUps, movedInto, room, withBook } from "./book.ts"
import type { AdjustmentTarget, Budget, CategoryPlan } from "./budget.ts"
import { monthKey, monthOf, nextMonth } from "./month.ts"
import { basePlan, fromTheStart, planOf } from "./plans.ts"
import { type BudgetFacts, type Section, sectionIn, topsOf } from "./section.ts"

/*
 * Changing the budget: a plan set, money moved to cover what went over, a month closed. A plan changes from a month on, and
 * the months before it keep the one they had: what's over doesn't move.
 */

/** Where a closed month's leftover goes, or what covers its overspending. */
export type CloseTo =
  | { readonly kind: "pot"; readonly category: CategoryId }
  /** Into a category's plan in the next month that's open. */
  | { readonly kind: "plan"; readonly category: CategoryId }
  /** Into that month's day-to-day money. */
  | { readonly kind: "room" }

/** Ids for what a change writes in the budget book: the act itself, and each move in it. */
interface Written {
  readonly action: PartId
  readonly ids: ReadonlyArray<PartId>
}

export type BudgetingCommand =
  /** What the month should show, whatever covering moved: from that month on, or for it alone. */
  | { readonly kind: "setPlan"; readonly category: CategoryId; readonly amount: Cents; readonly month: Day; readonly onlyThisMonth: boolean } & Written
  /**
   * New plans in place of every one from a month on, those for one month alone too. A plan covers what's inside it, which then has
   * none of its own and stays day to day.
   */
  | {
    readonly kind: "replacePlans"
    readonly plans: ReadonlyArray<{ readonly category: CategoryId; readonly amount: Cents; readonly covers?: ReadonlyArray<CategoryId> }>
    readonly month: Day
  }
  /** Where a category shows, in every month. Undefined leaves it to the app. */
  | { readonly kind: "placeCategory"; readonly category: CategoryId; readonly section: Section | undefined }
  /** Moves plan money to a category that's over, from another one or from its own plan next month. */
  | { readonly kind: "coverPlan"; readonly category: CategoryId; readonly amount: Cents; readonly month: Day; readonly from: CategoryId | "nextMonth" } & Written
  /** Below zero, `leftover` is what the month went over by. `destination` says where it went, and is kept as it's written. */
  | { readonly kind: "closeMonth"; readonly month: Day; readonly leftover: Cents; readonly to: CloseTo; readonly destination: string } & Written

export class BudgetingRefusal extends Schema.TaggedError<BudgetingRefusal>()("BudgetingRefusal", {
  reason: Schema.Literals(["unknownCategory", "income", "setElsewhere", "closed", "nothingToMove", "noPot"]),
  message: Schema.String
}) {}
type Decided = Result.Result<Budget, BudgetingRefusal>
const refuse = (reason: BudgetingRefusal["reason"], message: string) => Result.fail(new BudgetingRefusal({ reason, message }))

/** Without what's undefined or empty, and without a plan that says nothing. */
const withPlan = (budget: Budget, { category, history, monthly, only, ...more }: CategoryPlan): Budget => {
  const has = (of: Readonly<Record<string, Cents>> | undefined): boolean => of !== undefined && Object.keys(of).length > 0
  const plan: CategoryPlan = { category, monthly, ...(has(history) ? { history: history! } : {}), ...(has(only) ? { only: only! } : {}), ...more }
  const others = budget.plans.filter((p) => p.category !== category), at = budget.plans.findIndex((p) => p.category === category)
  if (monthly === 0 && Object.keys(plan).length === 2) return { ...budget, plans: others }
  return { ...budget, plans: at < 0 ? [...others, plan] : budget.plans.with(at, plan) }
}

const recorded = (budget: Budget, adjustments: ReadonlyArray<Adjustment>): Budget => {
  const book = bookOf(budget)
  return withBook(budget, { ...book, adjustments: [...book.adjustments, ...adjustments] })
}

/**
 * Without the make-ups on a plan from a month on, or in it alone: a new plan makes up for covering afresh. A later month with a plan of
 * its own keeps its make-up.
 */
const withoutMakeUps = (budget: Budget, category: CategoryId, month: Day, onlyThisMonth: boolean): Budget => {
  const book = bookOf(budget), alone = makeUps(book), own = planOf(budget, category).only ?? {}, target: AdjustmentTarget = { kind: "plan", category }
  return withBook(budget, {
    ...book,
    adjustments: book.adjustments.filter((a) =>
      !alone.has(a.id) || !isSameTarget(a.target, target) || !(a.month === month || (!onlyThisMonth && a.month > month && own[monthKey(a.month)] === undefined)))
  })
}

/** What was planned before a month, by when each plan began, for a new plan that begins in it. */
const historyUpTo = ({ history = {}, monthly, since }: CategoryPlan, key: string, amount: Cents): Readonly<Record<string, Cents>> => ({
  ...Object.fromEntries(Object.entries(history).filter(([began]) => began < key)),
  ...(since !== undefined ? (since < key ? { [since]: monthly } : {}) : monthly !== amount ? { [fromTheStart]: monthly } : {})
})

const factsOf = ({ categories, regularIn, setBy }: BudgetFacts, category: CategoryId, month: Day) => ({
  isIrregular: topsOf(categories).isIrregular(category), isSet: setBy.has(category), regular: regularIn(month).get(category) ?? Money.zero
})

/**
 * Lowering a day-to-day plan until a class in it is most of it would make it a fixed cost. One that was day to day stays so instead, from
 * that month on, so the months before are as they were. One moved by hand is left alone.
 */
const stayingDayToDay = (was: CategoryPlan, now: CategoryPlan, month: Day, facts: BudgetFacts): CategoryPlan => {
  const key = monthKey(month)
  if (was.placement !== undefined) return was.placementSince !== undefined && key < was.placementSince ? { ...now, placementSince: key } : now
  const about = factsOf(facts, was.category, month)
  return sectionIn(was, about) === "dayToDay" && sectionIn(now, about) !== "dayToDay" ? { ...now, placement: "dayToDay", placementSince: key } : now
}

const without = (of: Readonly<Record<string, Cents>> | undefined, isGone: (key: string) => boolean): Readonly<Record<string, Cents>> =>
  Object.fromEntries(Object.entries(of ?? {}).filter(([key]) => !isGone(key)))

/** From a month on. A later month planned alone keeps its plan, unless `everyMonth`. */
const planFrom = (budget: Budget, category: CategoryId, amount: Cents, month: Day, facts: BudgetFacts, everyMonth = false): Budget => {
  const cleared = withoutMakeUps(budget, category, month, false), was = planOf(cleared, category), key = monthKey(month)
  const { since: _, ...rest } = was, history = historyUpTo(was, key, amount)
  const now: CategoryPlan = {
    ...rest, monthly: amount, history, ...(Object.keys(history).length > 0 ? { since: key } : {}),
    only: without(was.only, (k) => (everyMonth ? k >= key : k === key))
  }
  return withPlan(cleared, stayingDayToDay(was, now, month, facts))
}

const planOnly = (budget: Budget, category: CategoryId, amount: Cents, month: Day): Budget => {
  const was = planOf(budget, category)
  return withPlan(budget, { ...was, only: { ...was.only, [monthKey(month)]: amount } })
}

const floor = (amount: Cents): Cents => (amount < 0 ? Money.zero : amount)

const setPlan = (budget: Budget, { action, amount: typed, category, ids, month: day, onlyThisMonth }: Extract<BudgetingCommand, { kind: "setPlan" }>, facts: BudgetFacts): Budget => {
  const month = monthOf(day), amount = floor(typed), cleared = withoutMakeUps(budget, category, month, onlyThisMonth)
  const moved = movedInto(cleared, { kind: "plan", category }, month), base = floor(Money.subtract(amount, moved))
  if (onlyThisMonth) return planOnly(cleared, category, base, month)
  // Every month follows the amount itself. This one also has what covering moved, which the book makes up for.
  const planned = planFrom(cleared, category, amount, month, facts)
  return base === amount ? planned : recorded(planned, [{ id: ids[0]!, action, month, target: { kind: "plan", category }, amount: Money.subtract(base, amount) }])
}

const replacePlans = (budget: Budget, { month: day, plans }: Extract<BudgetingCommand, { kind: "replacePlans" }>, facts: BudgetFacts): Budget => {
  const month = monthOf(day), key = monthKey(month)
  /** It shares a plan above it from this month on, or from when it began to if that's earlier: what's behind stays where it was. */
  const shared = (budget: Budget, category: CategoryId): Budget => {
    const plan = planOf(planFromNothing(budget, category), category), { placementSince, ...rest } = plan
    const was = planOf(budget, category), since = was.placement === "dayToDay" ? was.placementSince : key
    return withPlan(planFromNothing(budget, category), { ...rest, placement: "dayToDay", ...(since === undefined ? {} : { placementSince: since < key ? since : key }) })
  }
  const planFromNothing = (budget: Budget, category: CategoryId): Budget => planFrom(budget, category, Money.zero, month, facts, true)
  return plans.reduce((so, { amount, category, covers = [] }) =>
    covers.filter((c) => c !== category).reduce(shared, planFrom(so, category, floor(amount), month, facts, true)), budget)
}

const placeCategory = (budget: Budget, { category, section }: Extract<BudgetingCommand, { kind: "placeCategory" }>): Budget => {
  const { placement: _, placementSince: __, ...plan } = planOf(budget, category)
  return withPlan(budget, { ...plan, ...(section === undefined ? {} : { placement: section }) })
}

type Move = Pick<Adjustment, "month" | "target" | "amount">
const written = ({ action, ids }: Written, moves: ReadonlyArray<Move>): ReadonlyArray<Adjustment> => moves.map((m, i) => ({ id: ids[i]!, action, ...m }))

const coverPlan = (budget: Budget, c: Extract<BudgetingCommand, { kind: "coverPlan" }>): Decided => {
  const { amount, category, from } = c, month = monthOf(c.month), less = Money.negate(amount), target: AdjustmentTarget = { kind: "plan", category }
  if (amount <= 0 || from === category) return refuse("nothingToMove", "There's nothing to move.")
  if (isClosed(budget, month)) return refuse("closed", "That month is closed.")
  const next = nextMonth(month)
  return Result.succeed(recorded(budget, written(c, from === "nextMonth"
    ? [{ month, target, amount }, { month, target: room, amount }, { month: next, target, amount: less }, { month: next, target: room, amount: less }]
    : [{ month, target, amount }, { month, target: { kind: "plan", category: from }, amount: less }])))
}

const closeMonth = (budget: Budget, c: Extract<BudgetingCommand, { kind: "closeMonth" }>): Decided => {
  const { destination, leftover: amount, to } = c, month = monthOf(c.month)
  if (isClosed(budget, month)) return refuse("closed", "That month is closed already.")
  if (to.kind === "pot" && amount < 0) return refuse("noPot", "A pot can't cover what a month went over by.")
  const next = firstOpenMonth(budget, month), start = to.kind === "pot" ? planOf(budget, to.category).potStart : undefined
  const moves: ReadonlyArray<Move> = amount === 0 ? [] : [
    { month, target: room, amount: Money.negate(amount) },
    // A pot that began later holds nothing from before that.
    ...(to.kind === "pot" ? [{ month: start === undefined ? month : Days.latest(month, monthOf(start)), target: to, amount }] : [{ month: next, target: room, amount }]),
    ...(to.kind === "plan" ? [{ month: next, target: to, amount }] : [])
  ]
  const after = recorded(budget, written(c, moves)), book = bookOf(after)
  return Result.succeed(withBook(after, { ...book, closed: [...book.closed, { month, leftover: amount, destination }] }))
}

/** What a plan can't be set on, or money can't be moved to or from: one that isn't there, income, and what something else plans. */
const problemWith = (category: CategoryId, { categories, setBy }: BudgetFacts, takesPlan: boolean) => {
  const found = categories.find((c) => c.id === category)
  if (!found) return refuse("unknownCategory", "That category isn't there any more.")
  if (topsOf(categories).isIncome(category)) return refuse("income", `${found.name} is money coming in, so it isn't budgeted.`)
  const by = setBy.get(category)
  return takesPlan && by !== undefined ? refuse("setElsewhere", `${found.name} is set by ${by === "bills" ? "its bills" : by === "pay" ? "your pay" : "your mortgage"}.`) : undefined
}

export const handleBudgeting = (budget: Budget, command: BudgetingCommand, facts: BudgetFacts): Decided =>
  Match.value(command).pipe(Match.discriminatorsExhaustive("kind")({
    setPlan: (c): Decided => problemWith(c.category, facts, true) ?? (isClosed(budget, c.month) ? refuse("closed", "That month is closed.") : Result.succeed(setPlan(budget, c, facts))),
    replacePlans: (c) => c.plans.map((p) => problemWith(p.category, facts, p.amount > 0)).find((p) => p !== undefined) ?? Result.succeed(replacePlans(budget, c, facts)),
    placeCategory: (c) => problemWith(c.category, facts, false) ?? Result.succeed(placeCategory(budget, c)),
    coverPlan: (c) => problemWith(c.category, facts, true) ?? (c.from === "nextMonth" ? undefined : problemWith(c.from, facts, true)) ?? coverPlan(budget, c),
    closeMonth: (c) => (c.to.kind === "room" ? undefined : problemWith(c.to.category, facts, false)) ?? closeMonth(budget, c)
  }))

/** Whether a category has a plan of its own in a month or after it. A month planned at nothing on its own counts: that was on purpose. */
export const hasPlanFrom = (budget: Budget, category: CategoryId, month: Day): boolean => {
  const plan = planOf(budget, category), key = monthKey(month), { history = {}, monthly, only = {}, since } = plan
  if (monthly !== 0 || Object.keys(only).some((k) => k >= key)) return true
  return since !== undefined && since > key && (basePlan(plan, key) !== 0 || Object.entries(history).some(([k, amount]) => k > key && k < since && amount !== 0))
}
