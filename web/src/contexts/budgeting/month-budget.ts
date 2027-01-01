import { type CategoryId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { Category } from "../ledger/index.ts"
import { isClosed, movedInto, room } from "./book.ts"
import type { Budget } from "./budget.ts"
import type { Counted, CountedPart, SavingsMove } from "./counted.ts"
import { daysIn, monthKey, monthOf, nextMonth } from "./month.ts"
import { basePlan, planOf } from "./plans.ts"
import { type BudgetFacts, type Section, sectionIn, type SetBy, topsOf } from "./section.ts"

/** What a month's budget is worked out from. */
export interface BudgetInput {
  readonly budget: Budget
  readonly facts: BudgetFacts
  readonly today: Day
  readonly recordedIn: (month: Day) => Counted
  readonly scheduledIn: (month: Day) => Counted
  /** What the pay, the mortgage or the bills of a month come to under each category. */
  readonly setIn: (by: SetBy, month: Day) => ReadonlyMap<CategoryId, Cents>
  /** Only the day-to-day plans matter, as they do to a forecast: what others set isn't worked out, but for what a section hangs on. */
  readonly onlyDayToDay?: boolean
  /** What each closed month passes on, kept for as long as what it was worked out from is the same. */
  readonly passedOn?: Map<Day, Cents>
}

/** One category in a month. Its figures are its own, without what's inside it. */
export interface BudgetNode {
  readonly category: Category
  readonly section: Section
  /** What plans it instead of the person. */
  readonly setBy: SetBy | undefined
  readonly spent: Cents
  readonly scheduled: Cents
  readonly planned: Cents
  /** It has a plan this month, one of nothing on purpose too. */
  readonly isPlanned: boolean
  readonly inside: ReadonlyArray<BudgetNode>
}

/** A month's budget: worked out each time, and never saved. */
export interface BudgetMonth {
  readonly month: Day
  /** The top spending categories, with what's inside them. */
  readonly tops: ReadonlyArray<BudgetNode>
  /** All of them, each after the one it's in. */
  readonly nodes: ReadonlyArray<BudgetNode>
  readonly received: Cents
  readonly expected: Cents
  readonly income: Cents
  /** Each fixed category at its plan, or at what it comes to once that's more. */
  readonly fixed: Cents
  readonly fixedPaid: Cents
  readonly saved: ReadonlyArray<SavingsMove & { readonly isDone: boolean }>
  readonly savings: Cents
  /** Put in pots. */
  readonly forLater: Cents
  readonly setAside: Cents
  /** Moved here from other months by covering and closing. */
  readonly carried: Cents
  /** In a closed month, what changed since it closed. It moves on to the next one that's open. */
  readonly sinceClosing: Cents
  readonly yoursToSpend: Cents
  /** Day to day, with what has no category yet. */
  readonly spent: Cents
  readonly scheduled: Cents
  /** Of those, with no category yet. */
  readonly unfiledSpent: Cents
  readonly unfiledScheduled: Cents
  /** Money in with no category yet, which counts nowhere: it may be pay, or a refund. */
  readonly unsortedReceived: Cents
  readonly unsortedExpected: Cents
  /** It doesn't come from the plans: planning more for one thing changes the rows, not this. */
  readonly left: Cents
  /** The day-to-day plans. */
  readonly planned: Cents
  /** Below zero when more is planned than there is. */
  readonly unplanned: Cents
  /** Day-to-day spending on each day of the month. */
  readonly spentByDay: ReadonlyArray<Cents>
}

/** Money in that counts nowhere until it has a category. */
export const unsorted = (b: Pick<BudgetMonth, "unsortedExpected" | "unsortedReceived">): Cents => Money.add(b.unsortedReceived, b.unsortedExpected)
/** Whether a month is over can't be told: what came in, or will, without a category could be enough. */
export const isUnclear = (b: Pick<BudgetMonth, "left" | "unsortedExpected" | "unsortedReceived">): boolean => b.left < 0 && b.left + unsorted(b) >= 0

export const flattened = (n: BudgetNode): ReadonlyArray<BudgetNode> => [n, ...n.inside.flatMap(flattened)]
export const hasOwnActivity = (n: BudgetNode): boolean => n.planned !== 0 || n.spent !== 0 || n.scheduled !== 0

const byCategory = (parts: ReadonlyArray<CountedPart>): ReadonlyMap<CategoryId | undefined, Cents> => {
  const totals = new Map<CategoryId | undefined, Cents>()
  for (const { category, out } of parts) totals.set(category, Money.add(totals.get(category) ?? Money.zero, out))
  return totals
}

const treeOf = (categories: ReadonlyArray<Category>) => {
  const ids = new Set(categories.map((c) => c.id))
  // One whose parent is gone is on its own, so what's under it still counts.
  return Map.groupBy(categories, (c) => (c.kind === "inside" && ids.has(c.parent) ? c.parent : undefined))
}

const nodesOf = ({ budget, facts, onlyDayToDay = false, setIn, today }: BudgetInput) => {
  const inside = treeOf(facts.categories), { isIncome, isIrregular } = topsOf(facts.categories), plans = new Map(budget.plans.map((p) => [p.category, p]))
  const mortgage = facts.categories.find((c) => c.role === "mortgage")
  return (month: Day, spent: ReadonlyMap<CategoryId | undefined, Cents>, scheduled: ReadonlyMap<CategoryId | undefined, Cents>, regular: ReadonlyMap<CategoryId | undefined, Cents>) => {
    const key = monthKey(month), typical = facts.regularIn(month), of = (from: ReadonlyMap<CategoryId | undefined, Cents>, c: Category): Cents => from.get(c.id) ?? Money.zero
    const set = new Map<SetBy, ReadonlyMap<CategoryId, Cents>>()
    const setAt = (by: SetBy, c: Category): Cents => {
      const all = set.get(by) ?? setIn(by, month)
      set.set(by, all)
      return all.get(c.id) ?? Money.zero
    }
    const node = (category: Category): ReadonlyArray<BudgetNode> => {
      const plan = plans.get(category.id) ?? planOf(budget, category.id), setBy = facts.setBy.get(category.id)
      // A mortgage payment nothing can split is planned whole, and is a fixed cost like the ones that can be.
      const whole = category === mortgage && setBy === undefined ? setAt("mortgage", category) : Money.zero
      const section = sectionIn(plan, { isIrregular: isIrregular(category.id), isSet: setBy !== undefined || whole !== 0, regular: of(typical, category) },
        month < monthOf(today) ? month : undefined)
      const own = Money.add(basePlan(plan, key), movedInto(budget, { kind: "plan", category: category.id }, month))
      const planned = onlyDayToDay && section !== "dayToDay" ? Money.zero
        : setBy !== undefined ? setAt(setBy, category)
        // The mortgage's payment is one of the regular ones, once it's scheduled.
        : section === "fixed" ? Money.cents(Math.max(own, of(regular, category), whole)) : whole === 0 ? own : Money.cents(Math.max(own, whole))
      const n: BudgetNode = {
        category, section, setBy, planned, spent: of(spent, category), scheduled: of(scheduled, category),
        isPlanned: planned !== 0 || (setBy === undefined && (basePlan(plan, key) !== 0 || plan.only?.[key] !== undefined)),
        inside: (inside.get(category.id) ?? []).flatMap(node)
      }
      return category.archived && !flattened(n).some(hasOwnActivity) ? [] : [n]
    }
    return (inside.get(undefined) ?? []).filter((c) => !isIncome(c.id)).flatMap(node)
  }
}

const total = <T>(all: ReadonlyArray<T>, of: (x: T) => Cents): Cents => Money.sum(all.map(of))

/** Each month's budget, worked out once for the same input. */
export const budgetsOf = (input: BudgetInput): ((day: Day) => BudgetMonth) => {
  const { budget, facts, passedOn = new Map<Day, Cents>(), recordedIn, scheduledIn, today } = input
  const { isIncome } = topsOf(facts.categories), nodes = nodesOf(input), known = new Map<Day, BudgetMonth>()

  const figures = (month: Day, incoming: Cents): BudgetMonth => {
    const done = recordedIn(month), toCome = scheduledIn(month)
    const isEarned = (p: CountedPart): boolean => p.category !== undefined && isIncome(p.category)
    // Money in with no category says nothing until it's filed.
    const isSpending = (p: CountedPart): boolean => !isEarned(p) && (p.category !== undefined || p.out > 0)
    const spending = done.parts.filter(isSpending), coming = toCome.parts.filter(isSpending)
    const spentOn = byCategory(spending), scheduledFor = byCategory(coming)
    const tops = nodes(month, spentOn, scheduledFor, byCategory([...spending, ...coming].filter((p) => p.isRegular))), all = tops.flatMap(flattened)
    const under = (s: Section) => all.filter((n) => n.section === s), daily = under("dayToDay"), bills = under("fixed")
    const earned = (parts: ReadonlyArray<CountedPart>): Cents => Money.negate(total(parts.filter(isEarned), (p) => p.out))
    const withoutCategory = (parts: ReadonlyArray<CountedPart>): Cents => Money.negate(total(parts.filter((p) => p.category === undefined && p.out < 0 && !p.isOnDebt), (p) => p.out))
    const received = earned(done.parts), expected = earned(toCome.parts), income = Money.add(received, expected)
    const fixed = total(bills, (n) => Money.cents(Math.max(n.planned, n.spent + n.scheduled)))
    const saved = [...done.savings.map((s) => ({ ...s, isDone: true })), ...toCome.savings.map((s) => ({ ...s, isDone: false }))].toSorted((a, b) => a.day - b.day)
    const savings = total(saved, (s) => s.amount), forLater = total(under("setAside"), (n) => n.planned), setAside = Money.add(savings, forLater)
    const unfiledSpent = spentOn.get(undefined) ?? Money.zero, unfiledScheduled = scheduledFor.get(undefined) ?? Money.zero
    const spent = Money.add(unfiledSpent, total(daily, (n) => n.spent)), scheduled = Money.add(unfiledScheduled, total(daily, (n) => n.scheduled))
    const planned = total(daily, (n) => n.planned)
    const came = Money.add(movedInto(budget, room, month), incoming)
    // It had nothing left when it closed, so whatever it has now came since.
    const sinceClosing = isClosed(budget, month) ? Money.cents(income - fixed - setAside + came - spent - scheduled) : Money.zero
    const carried = Money.subtract(came, sinceClosing), yoursToSpend = Money.cents(income - fixed - setAside + carried)
    const isDaily = new Set<CategoryId | undefined>([undefined, ...daily.map((n) => n.category.id)])
    const byDay = Map.groupBy(spending.filter((p) => isDaily.has(p.category)), (p) => p.day)
    return {
      month, tops, nodes: all, received, expected, income, fixed, fixedPaid: total(bills, (n) => n.spent), saved, savings, forLater, setAside, carried, sinceClosing,
      yoursToSpend, spent, scheduled, unfiledSpent, unfiledScheduled, unsortedReceived: withoutCategory(done.parts), unsortedExpected: withoutCategory(toCome.parts), left: Money.cents(yoursToSpend - spent - scheduled), planned, unplanned: Money.subtract(yoursToSpend, planned),
      spentByDay: Array.from({ length: daysIn(month) }, (_, i) => total(byDay.get(Days.addDays(month, i)) ?? [], (p) => p.out))
    }
  }

  /** What the closed months right before one pass on to it, each having had what came to it. */
  const incoming = (month: Day): Cents => {
    const before = nextMonth(month, -1)
    if (!isClosed(budget, before)) return Money.zero
    const since = passedOn.get(before) ?? budgetOf(before).sinceClosing
    // One that isn't over still changes with the forecast.
    if (before < monthOf(today)) passedOn.set(before, since)
    return since
  }
  const budgetOf = (day: Day): BudgetMonth => {
    const month = monthOf(day), found = known.get(month) ?? figures(month, incoming(month))
    known.set(month, found)
    return found
  }
  return budgetOf
}
