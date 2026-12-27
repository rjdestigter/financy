import { type CategoryId, type Cents, type Day, Days, Money, remembered, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { hasTemplate } from "../billing/index.ts"
import { type BudgetFacts, monthOf, type SetBy } from "../budgeting/index.ts"
import { businessCalendar } from "../calendar/index.ts"
import type { CategoryRole } from "../ledger/index.ts"
import { amountOn, goesOn, type ScheduledItem, timesAYear } from "../scheduling/index.ts"
import type { Household } from "./household.ts"

/* What the other parts of a household say of its budget: what plans a category instead of the person, and what's paid from it regularly. */

/** Scheduled transfers from an account for spending into savings or an investment: money set aside. */
export const savingsTransfers = remembered((h: Household): ReadonlyMap<ScheduledItemId, ScheduledItem> => {
  const kinds = new Map(h.ledger.accounts.map((a) => [a.id, a.kind]))
  return new Map(h.scheduling.items.flatMap((i) => {
    if (i.flow.kind !== "transfer" || i.flow.to === undefined) return []
    const from = kinds.get(i.flow.from), to = kinds.get(i.flow.to)
    return (from === "chequing" || from === "cash") && (to === "savings" || to === "investment") ? [[i.id, i] as const] : []
  }))
})

/** A payment somebody sends a bill for at least once a month, also when its amount varies. */
export const isRegular = ({ flow, isActive, isEstimate, schedule }: ScheduledItem): boolean =>
  isActive && !isEstimate && flow.kind !== "income" && (timesAYear(schedule) ?? 0) >= 12

const offThePay: ReadonlyArray<CategoryRole> = ["incomeTax", "cpp", "ei", "rrspContribution", "payrollBenefits"]
const ofTheMortgage: ReadonlyArray<CategoryRole> = ["mortgageInterest", "mortgagePrincipal", "propertyTax", "extraMortgage"]

/** What plans each category, the pay before the mortgage and that before the bills. */
const setByOf = (h: Household): ReadonlyMap<CategoryId, SetBy> => {
  const inRoles = (roles: ReadonlyArray<CategoryRole>): ReadonlyArray<CategoryId> => h.ledger.categories.flatMap((c) => (c.role && roles.includes(c.role) ? [c.id] : []))
  const items = new Map(h.scheduling.items.map((i) => [i.id, i]))
  const ofBills = h.billing.flatMap((b) => {
    const item = items.get(b.item)
    return !item?.isActive || item.flow.kind !== "expense" || !hasTemplate(b) ? []
      : (b.template?.lines ?? []).flatMap((l) => l.categoryID ?? item.category ?? [])
  })
  const hasJob = h.payroll.main !== undefined || (h.payroll.others ?? []).length > 0
  return new Map([
    ...ofBills.map((c) => [c, "bills"] as const),
    ...(h.mortgage ? inRoles(ofTheMortgage).map((c) => [c, "mortgage"] as const) : []),
    ...(hasJob ? inRoles(offThePay).map((c) => [c, "pay"] as const) : [])
  ])
}

export const budgetFacts = remembered((h: Household): BudgetFacts => {
  const savings = savingsTransfers(h), calendar = businessCalendar(h.daysOff)
  const paid = h.scheduling.items.flatMap((i) => (isRegular(i) && i.category !== undefined && !savings.has(i.id) ? [{ category: i.category, amount: i.amount, schedule: i.schedule, times: timesAYear(i.schedule) ?? 12 }] : []))
  const known = new Map<Day, ReadonlyMap<CategoryId, Cents>>()
  /** They count before their first payment as well, and no longer once the last is behind. */
  const regularIn = (day: Day): ReadonlyMap<CategoryId, Cents> => {
    const month = monthOf(day), middle = Days.addDays(month, 14)
    const found = known.get(month) ?? paid.filter((p) => goesOn(p.schedule, month, calendar)).reduce((so, { amount, category, times }) =>
      so.set(category, Money.cents((so.get(category) ?? 0) + Math.trunc(amountOn(amount, middle) * times / 12))), new Map<CategoryId, Cents>())
    known.set(month, found)
    return found
  }
  return { categories: h.ledger.categories, setBy: setByOf(h), regularIn }
})
