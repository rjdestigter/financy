import { type BudgetMonth, planRows, type Section } from "../../contexts/budgeting/index.ts"
import { type Household, type HouseholdCommand, schedulingFacts } from "../../contexts/household/index.ts"
import { isRunning, type ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type CategoryId, type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { outlook } from "../household-forecast.ts"
import { budgetFor } from "./budget.ts"
import { partsOf } from "./counting.ts"
import { aMonthOf, canBePlanned } from "./following.ts"

/*
 * Repeating expenses that look like day-to-day spending and still count beside the budget's plans, so perhaps twice. Scheduled says
 * why, and offers to let the budget plan them.
 */

export interface CountedOnTop {
  readonly notAnEstimate: boolean
  /** An estimate under a category that isn't day to day. */
  readonly filedUnder: { readonly name: string; readonly section: Section | undefined } | undefined
  /** It's only on top for what's more than the plan it's filed under. */
  readonly over: { readonly name: string; readonly planned: Cents } | undefined
  readonly startsOn: Day | undefined
}

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })

/** "Counted on top of your budget: filed under Phone, a bill, and not marked as an estimate" */
export const onTopWords = ({ filedUnder, notAnEstimate, over, startsOn }: CountedOnTop, today: Day): string => {
  const reasons = [
    ...(filedUnder ? [`filed under ${filedUnder.name}, ${filedUnder.section === "fixed" ? "a bill" : filedUnder.section === "setAside" ? "set aside" : "not day to day"}`] : []),
    ...(notAnEstimate ? ["not marked as an estimate"] : []),
    ...(over ? [`more than the ${whole(over.planned)} plan for ${over.name}`] : []),
    ...(startsOn === undefined ? [] : [`starts ${Days.monthDay(startsOn)}${Days.civil(startsOn).year === Days.civil(today).year ? "" : `, ${Days.civil(startsOn).year}`}`])
  ]
  return `Counted on top of your budget: ${reasons.join(", and ")}`
}

/** Every one there is, by its item. None while the forecast doesn't follow the budget. */
export const countedOnTop = (h: Household, today: Day): ReadonlyMap<ScheduledItemId, CountedOnTop> => {
  const f = outlook(h, today), { calendar } = schedulingFacts(h)
  if (!f.dayToDay) return new Map()
  const { replaced } = f.dayToDay, b: BudgetMonth = budgetFor(h, today)(today), nodes = new Map(b.nodes.map((n) => [n.category.id, n])), plans = planRows(b).filter((r) => r.planned > 0)
  const isDaily = (category: CategoryId | undefined): boolean => category === undefined || nodes.get(category)?.section === "dayToDay"
  const ahead = Map.groupBy(f.items.filter((i) => i.source.kind === "scheduled"), (i) => (i.source.kind === "scheduled" ? i.source.item : undefined))
  const whyOf = (item: ScheduledItem): CountedOnTop | undefined => {
    const { category, id, isEstimate, keptWithBudget, schedule } = item, its = ahead.get(id) ?? [], isToStart = schedule.start > today
    // One that's over, with a last payment moved past today, has nothing left to plan.
    if (!canBePlanned(item) || keptWithBudget || replaced.has(id) || its.length === 0 || !(isRunning(item, today, calendar) || isToStart)) return undefined
    const isUnderPlans = isDaily(category)
    if (!isEstimate && !isUnderPlans) return undefined
    // A bill with no category of its own, whose lines all have one that isn't day to day, is a bill to the budget.
    if (!isEstimate && category === undefined && its.every((i) => partsOf(h, i).every((p) => p.category !== undefined && !isDaily(p.category)))) return undefined
    const plan = category === undefined ? undefined : plans.find((r) => r.categories.includes(category))
    // Under a plan it's spent out of that first.
    if (plan && aMonthOf(h, item, today) <= plan.planned) return undefined
    return {
      notAnEstimate: !isEstimate, over: plan && { name: plan.node.category.name, planned: plan.planned }, startsOn: isToStart ? schedule.start : undefined,
      filedUnder: isUnderPlans ? undefined : { name: h.ledger.categories.find((c) => c.id === category)?.name ?? "", section: nodes.get(category!)?.section }
    }
  }
  return new Map(h.scheduling.items.flatMap((i) => {
    const why = whyOf(i)
    return why ? [[i.id, why] as const] : []
  }))
}

/** The categories the budget could plan it under. */
export const dayToDayCategories = (h: Household, today: Day): ReadonlyArray<CategoryId> =>
  budgetFor(h, today)(today).nodes.filter((n) => n.section === "dayToDay" && !n.category.archived).map((n) => n.category.id)

/** Makes the budget stand in for it: marked as an estimate, started, and filed, whichever the reasons need. */
export const letTheBudgetPlan = (h: Household, item: ScheduledItem, why: CountedOnTop, category: CategoryId | undefined, today: Day): { readonly command: HouseholdCommand; readonly says: string } => {
  const refiled = why.filedUnder ? h.ledger.categories.find((c) => c.id === category) : undefined, start = why.startsOn
  const edit: HouseholdCommand = { domain: "scheduling", command: { kind: "editItem", item: item.id, today, edit: { ...(why.notAnEstimate ? { isEstimate: true } : {}), ...(refiled ? { category: refiled.id } : {}) } } }
  const done = [
    ...(why.notAnEstimate ? ["it's marked as a spending estimate"] : []), ...(refiled ? [`it's filed under ${refiled.name}`] : []),
    ...(start === undefined ? [] : [`it starts today instead of ${Days.mediumDate(start)}`])
  ]
  return {
    command: start === undefined ? edit : { domain: "together", commands: [edit, { domain: "scheduling", command: { kind: "changeDates", item: item.id, schedule: { ...item.schedule, start: today }, today } }] },
    says: `Your budget plans ${item.name} now: ${new Intl.ListFormat("en").format(done)}. Cash flow spends your day-to-day plans instead of it.`
  }
}
