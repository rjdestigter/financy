import { Result } from "effect"
import {
  type BudgetingCommand, type BudgetMonth, type CloseTo, coverAmount, coverSources, cushionOf, firstOpenMonth, hasPlanFrom, historyBefore, isClosed, lastThreeAverage, monthKey, monthOf, nextMonth,
  type Pot, type PlanRow, plannedIn, planOf, potsIn, type Section, sectionName, type Suggestion, suggestionsFor, cushionFor, upToTen
} from "../../contexts/budgeting/index.ts"
import { budgetFacts, change, type Household, type HouseholdCommand } from "../../contexts/household/index.ts"
import { canSpendFrom, findAccount, problemWithNewCategory } from "../../contexts/ledger/index.ts"
import type { ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type AccountId, type CategoryId, type Cents, type Day, Days, Money, type PartId } from "../../shared-kernel/index.ts"
import { type Dealt, type Fresh, NotDealt, refuse } from "../dealing.ts"
import { householdForecast, outlook } from "../household-forecast.ts"
import { budgetFor } from "./budget.ts"
import { partsOf, pastSpending } from "./counting.ts"
import { type Cut, planningLess } from "./fits.ts"
import { estimatedAMonth, estimatedIn } from "./forecast-lines.ts"

/*
 * What someone can do to a budget: plan, build one, clear it, cover what went over, close a month. Each comes to a command for the
 * household, and words for the person.
 */

type Doing = Result.Result<Dealt, NotDealt>

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })
const named = (h: Household, id: CategoryId): string => h.ledger.categories.find((c) => c.id === id)?.name ?? "that category"
const budgeting = (command: BudgetingCommand): HouseholdCommand => ({ domain: "budgeting", command })
const writing = ({ id }: Pick<Fresh, "id">, many: number) => ({ action: id() as PartId, ids: Array.from({ length: many }, () => id() as PartId) })

/** The change, or why the household refuses it. */
const tried = (h: Household, command: HouseholdCommand, says: string | ((after: Household) => string)): Doing =>
  Result.mapBoth(change(h, command), {
    onFailure: ({ message }) => new NotDealt({ message }), onSuccess: (after): Dealt => ({ command, says: typeof says === "string" ? says : says(after) })
  })

/** What to say when a change makes the forecast follow the budget: "" when it did already, or still doesn't. */
const nowFollows = (h: Household, today: Day) => (after: Household): string => {
  if (outlook(h, today).dayToDay) return ""
  const now = householdForecast(after, today, { through: Days.addMonths(today, 1) }).dayToDay
  if (!now || now.planned <= 0) return ""
  return now.notPlanned > 0 ? ` Cash flow now follows your budget. Your plans cover ${whole(now.planned)} of your ${whole(now.estimate)}-a-month estimate, so the other ${whole(now.notPlanned)} is still counted.`
    : now.estimate > 0 ? ` Cash flow now spends your budget's plan instead of your ${whole(now.estimate)}-a-month spending estimate.` : " Cash flow now spends your budget's plan."
}

// ── Plans ───────────────────────────────────────────────────────────────────────────────────────────────────────────

export interface PlanTyped {
  readonly category: CategoryId
  readonly amount: Cents
  readonly month: Day
  readonly onlyThisMonth: boolean
}

const settingPlan = ({ amount, category, month, onlyThisMonth }: PlanTyped, fresh: Pick<Fresh, "id">): HouseholdCommand =>
  budgeting({ kind: "setPlan", category, amount, month, onlyThisMonth, ...writing(fresh, 1) })

export const planFor = (h: Household, typed: PlanTyped, today: Day, fresh: Fresh): Doing => {
  const month = Days.monthName(typed.month), follows = nowFollows(h, today)
  return tried(h, settingPlan(typed, fresh), (after) =>
    `Planned ${whole(typed.amount)} for ${named(h, typed.category)} ${typed.onlyThisMonth ? `for ${month}` : `a month from ${month}`}.${follows(after)}`)
}

/** The household's command for a plan that's still being typed, to see what it does. */
export const planAsTyped = (typed: PlanTyped): HouseholdCommand => settingPlan(typed, { id: () => "typed" })

const goneFrom = (categories: ReadonlyArray<CategoryId>, month: Day): HouseholdCommand =>
  budgeting({ kind: "replacePlans", month, plans: categories.map((category) => ({ category, amount: Money.zero })) })

export const removeFromBudget = (h: Household, category: CategoryId, month: Day): Doing =>
  tried(h, goneFrom([category], month), `Took ${named(h, category)} out of the budget from ${Days.monthName(month)} on.`)

export const showUnder = (h: Household, category: CategoryId, section: Section | undefined): Doing =>
  tried(h, budgeting({ kind: "placeCategory", category, section }), section === undefined ? `${named(h, category)} is back where Financy puts it.` : `Moved ${named(h, category)} to ${sectionName(section)}.`)

/** For a category with no plan: what the last three months came to on average, as someone would plan it. */
export const suggestedPlan = (h: Household, category: CategoryId, month: Day, today: Day): Cents =>
  upToTen(lastThreeAverage(historyBefore(pastSpending(h), [category], month, today)) ?? Money.zero)

export const planLess = (h: Household, month: Day, cuts: ReadonlyArray<Cut>): Doing => {
  const shown = cuts.slice(0, 3).map((c) => `${c.name} ${whole(c.amount)}`).join(", ")
  return cuts.length === 0 ? refuse("There's nothing left in the plans to take from.")
    : tried(h, planningLess(h, month, cuts), `Planned ${whole(Money.sum(cuts.map((c) => c.amount)))} less for ${Days.monthName(month)}: ${shown}${cuts.length > 3 ? " and others" : ""}.`)
}

/** A category with a plan of its own, when it's more than nothing. */
export const addCategory = (h: Household, { month, name, parent, plan }: { readonly name: string; readonly parent: CategoryId | undefined; readonly plan: Cents; readonly month: Day }, today: Day, fresh: Fresh): Doing => {
  if (plan < 0) return refuse("A plan can't be less than $0.")
  const problem = problemWithNewCategory(h.ledger.categories, { name, parent }), id = fresh.id() as CategoryId
  if (problem !== undefined) return refuse(problem)
  const add: HouseholdCommand = { domain: "ledger", command: { kind: "addCategory", category: { id, name, parent } } }, follows = nowFollows(h, today)
  return tried(h, plan === 0 ? add : { domain: "together", commands: [add, settingPlan({ category: id, amount: plan, month, onlyThisMonth: false }, fresh)] },
    (after) => `Added ${name.trim()}${plan === 0 ? "" : `, planned at ${whole(plan)} a month from ${Days.monthName(month)}`}.${follows(after)}`)
}

// ── All of them at once ─────────────────────────────────────────────────────────────────────────────────────────────

/** Day-to-day categories with a plan from a month on, those that are archived too. */
export const dayToDayPlans = (h: Household, month: Day, today: Day): ReadonlyArray<CategoryId> => {
  const b = budgetFor(h, today)(month), shown = new Set(b.nodes.map((n) => n.category.id))
  return h.ledger.categories.filter((c) => (shown.has(c.id) ? b.nodes.some((n) => n.category.id === c.id && n.section === "dayToDay") : c.archived === true && planOf(h.budget, c.id).placement === "dayToDay") && hasPlanFrom(h.budget, c.id, month)).map((c) => c.id)
}

export interface Clearing {
  readonly dealt: Dealt
  /** What Cash flow does from then on, to read first. */
  readonly after: string
}

export const clearBudget = (h: Household, from: Day, today: Day): Result.Result<Clearing, NotDealt> => {
  const month = monthOf(from), gone = dayToDayPlans(h, month, today), command = goneFrom(gone, month)
  if (gone.length === 0) return refuse("There's nothing planned for day to day.")
  return Result.map(tried(h, command, (now) => {
    const spends = householdForecast(now, today, { through: Days.addMonths(today, 1) }).dayToDay, estimate = estimatedAMonth(now, today)
    return spends ? `What covering and closing moved into this month's plans stays on them, so Cash flow and the Calendar keep following your budget for that ${whole(spends.planned)}.`
      : estimate > 0 ? `Cash flow and the Calendar go back to your ${whole(estimate)}-a-month spending estimate on Scheduled.`
      : "There's no day-to-day spending estimate running on Scheduled, so Cash flow and the Calendar will have no day-to-day spending and look better than they should. Build a new budget, or add an estimate on Scheduled."
  }), ({ command, says: after }) => ({
    after, dealt: { command, says: `Cleared ${gone.length} day-to-day ${gone.length === 1 ? "plan" : "plans"} from ${Days.monthName(month)} on. ${after}` }
  }))
}

export interface Built {
  readonly suggestions: ReadonlyArray<Suggestion>
  readonly cushion: Cents
  /** The months it's worked out from, oldest first. */
  readonly months: ReadonlyArray<Day>
}

/** A budget from what was already spent. A cushion for surprises isn't among the suggestions. */
export const budgetToBuild = (h: Household, month: Day, today: Day): Built => {
  const b = budgetFor(h, today)(month), past = pastSpending(h), cushion = cushionOf(h.ledger.categories)
  const suggestions = suggestionsFor(b, past, today).filter((s) => s.category.id !== cushion?.id), all = Money.sum(suggestions.map((s) => s.amount))
  const now = cushion ? plannedIn(h.budget, cushion.id, monthOf(month)) : Money.zero
  return { suggestions, cushion: now > 0 ? now : cushionFor(b, all), months: historyBefore(past, [], month, today, 3).map((m) => m.month) }
}

const cushionName = "Cushion"

export const useBudget = (h: Household, plans: ReadonlyArray<Omit<Suggestion, "category"> & { readonly category: CategoryId }>, cushion: Cents, from: Day, today: Day, fresh: Fresh): Doing => {
  const month = monthOf(from), old = cushionOf(h.ledger.categories), makes = old === undefined && cushion > 0, id = old?.id ?? (fresh.id() as CategoryId), follows = nowFollows(h, today)
  const commands: ReadonlyArray<HouseholdCommand> = [
    ...(makes ? [{ domain: "ledger", command: { kind: "addCategory", category: { id, name: cushionName, parent: undefined } } } as const, budgeting({ kind: "placeCategory", category: id, section: "dayToDay" })] : []),
    budgeting({ kind: "replacePlans", month, plans: [...plans, ...(makes || old ? [{ category: id, amount: cushion, covers: [] }] : [])] })
  ]
  return tried(h, { domain: "together", commands }, (after) => `Planned ${whole(Money.sum([...plans.map((p) => p.amount), cushion]))} a month for day to day.${follows(after)}`)
}

// ── Covering, and closing ───────────────────────────────────────────────────────────────────────────────────────────

export interface CoverChoice {
  readonly from: CategoryId | "nextMonth"
  readonly name: string
  /** What it has left. Undefined for next month. */
  readonly left: Cents | undefined
  readonly amount: Cents
}

const sourcesShown = 4

export const coverChoices = (b: BudgetMonth, row: PlanRow, today: Day): ReadonlyArray<CoverChoice> => [
  ...coverSources(b, row, today).slice(0, sourcesShown).map((r): CoverChoice => ({ from: r.node.category.id, name: r.node.category.name, left: r.left, amount: coverAmount(row, r) })),
  { from: "nextMonth", name: `${Days.monthName(nextMonth(b.month))}'s ${row.node.category.name}`, left: undefined, amount: coverAmount(row, "nextMonth") }
]

export const cover = (h: Household, { month }: BudgetMonth, row: PlanRow, { amount, from, name }: CoverChoice, fresh: Fresh): Doing =>
  tried(h, budgeting({ kind: "coverPlan", category: row.node.category.id, amount, month, from, ...writing(fresh, 4) }),
    `Covered ${whole(amount)} of ${row.node.category.name} from ${from === "nextMonth" ? `${Days.monthName(nextMonth(month))}'s plan` : name}.`)

/** What a category has set aside, and what's due out of it. */
export const potsOf = (h: Household, month: Day, today: Day): ReadonlyArray<Pot> => {
  const { items } = outlook(h, today)
  return potsIn({
    budget: h.budget, facts: budgetFacts(h), past: pastSpending(h), today,
    nextDue: (category) => {
      for (const i of items) {
        if (i.hasLeft || i.isTransfer || i.amount >= 0 || i.source.kind === "budget") continue
        const part = Money.sum(partsOf(h, i).filter((p) => p.category === category).map((p) => p.amount))
        if (part < 0) return { day: i.day, amount: Money.negate(part) }
      }
      return undefined
    }
  }, month)
}

export interface CloseChoice {
  readonly to: CloseTo
  readonly name: string
  readonly before: Cents
  readonly after: Cents
  /** What a pot is short of for what's next due out of it. */
  readonly short: PotShort | undefined
}
interface PotShort {
  readonly amount: Cents
  readonly due: Day
}

/** Where a finished month's leftover can go, or below zero what can cover it. */
export const closeChoices = (h: Household, month: Day, left: Cents, today: Day): ReadonlyArray<CloseChoice> => {
  const next = firstOpenMonth(h.budget, monthOf(month)), b = budgetFor(h, today)(next), name = Days.monthName(next)
  const pots = left <= 0 ? [] : potsOf(h, today, today).map(({ balance, category, due }): CloseChoice => (
    { to: { kind: "pot", category: category.id }, name: category.name, before: balance, after: Money.add(balance, left), short: due && due.short > 0 ? { amount: due.short, due: due.day } : undefined }))
  const cushion = b.nodes.find((n) => n.section === "dayToDay" && n.category.name === cushionName)
  return [
    ...pots.filter((p) => p.short), ...pots.filter((p) => !p.short),
    ...(cushion ? [{ to: { kind: "plan", category: cushion.category.id }, name: `${name}'s ${cushionName}`, before: cushion.planned, after: Money.add(cushion.planned, left), short: undefined } as const] : []),
    { to: { kind: "room" }, name: `${name}'s day to day`, before: b.yoursToSpend, after: Money.add(b.yoursToSpend, left), short: undefined }
  ]
}

export const closeMonth = (h: Household, { left, month }: BudgetMonth, { name, to }: Pick<CloseChoice, "name" | "to">, fresh: Fresh): Doing =>
  tried(h, budgeting({ kind: "closeMonth", month, leftover: left, to, destination: name, ...writing(fresh, 3) }),
    `Closed ${Days.monthName(month)}: ${left >= 0 ? `${whole(left)} went to ${name}` : `${name} covers ${whole(Money.negate(left))}`}.`)

/** Last month, when there's something in it to decide. */
export const monthToClose = (h: Household, today: Day): BudgetMonth | undefined => {
  const last = nextMonth(monthOf(today), -1)
  if (isClosed(h.budget, last)) return undefined
  const b = budgetFor(h, today)(last)
  return b.spent > 0 && b.planned > 0 && b.left !== 0 ? b : undefined
}

// ── The forecast's side of it ───────────────────────────────────────────────────────────────────────────────────────

export const canBeSpentFrom = (h: Household) => h.ledger.accounts.filter(canSpendFrom)

export const spendFrom = (h: Household, account: AccountId): Doing => {
  const there = findAccount(h.ledger, account)
  return !there || !canSpendFrom(there) ? refuse("Pick another account to spend from.")
    : tried(h, { domain: "preferences", command: { kind: "setBudgetAccount", account } }, `Day-to-day spending comes out of ${there.name} in the forecast.`)
}

/** Counts a scheduled item beside the budget without asking any more, or asks again. */
export const keepWithBudget = (h: Household, item: ScheduledItem, keeps: boolean, today: Day): Doing =>
  tried(h, { domain: "scheduling", command: { kind: "editItem", item: item.id, today, edit: { keptWithBudget: keeps || undefined } } },
    keeps ? `${item.name} is counted on top of your budget.` : `Financy says so again when ${item.name} is counted on top of your budget.`)

/** The spending estimate that's still spent in a month with this plan: until its plans add up to it. Undefined when none is. */
export const estimateStillSpent = (h: Household, b: BudgetMonth, { amount, category, onlyThisMonth }: Omit<PlanTyped, "month">, today: Day): Cents | undefined => {
  if (b.month < monthOf(today)) return undefined
  const estimate = estimatedIn(h, b.month, today), now = b.nodes.find((n) => n.category.id === category)?.planned ?? Money.zero, after = b.planned - now + amount, key = monthKey(b.month)
  const isOnPurpose = after === 0 && (onlyThisMonth || b.nodes.some((n) => n.section === "dayToDay" && n.category.id !== category && planOf(h.budget, n.category.id).only?.[key] !== undefined))
  return estimate > 0 && after < estimate && !isOnPurpose ? estimate : undefined
}
