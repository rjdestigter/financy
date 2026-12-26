import { budgetFor } from "../../src/application/budget/budget.ts"
import { householdForecast } from "../../src/application/household-forecast.ts"
import type { Biller } from "../../src/contexts/billing/index.ts"
import type { Budget, CategoryPlan } from "../../src/contexts/budgeting/index.ts"
import type { Household } from "../../src/contexts/household/index.ts"
import type { Account, Category, Entry, Posting, Subcategory, TopCategory } from "../../src/contexts/ledger/index.ts"
import type { Schedule, ScheduledItem } from "../../src/contexts/scheduling/index.ts"
import { type CategoryId, type Day, Days, type PartId, type ScheduledItemId } from "../../src/shared-kernel/index.ts"
import { $, d, ledger, row } from "./build.ts"
import { demo } from "./fixtures.ts"

/* Made-up households to budget for. */

let next = 0
const id = <T extends string>() => `00000000-0000-4000-7000-${String(++next).padStart(12, "0")}` as T

export const top = (name: string, more: Partial<TopCategory> = {}): TopCategory => ({ kind: "top", id: id<CategoryId>(), name, isIncome: false, isIrregular: false, colorKey: "blue", ...more })
export const inside = (parent: Category, name: string, more: Partial<Subcategory> = {}): Subcategory => ({ kind: "inside", id: id<CategoryId>(), name, parent: parent.id, ...more })

export const everyWeeks = (weeks: number, anchor: string, more: Partial<Schedule> = {}): Schedule => (
  { recurrence: { kind: "weekly", weeks, anchor: d(anchor) }, shift: "keep", calendar: "bank", start: d("2025-01-01"), end: { kind: "never" }, ...more })

/** What was spent or came in, and what for. */
export const paid = (a: Account, dollars: number, day: string, category?: Category, settles?: { readonly item: ScheduledItemId; readonly nominal?: Day }, payee = "Corner Store"): Entry => {
  const e = row(a, dollars, day, settles)
  return e.kind !== "recorded" ? e : { ...e, payee, postings: e.postings.map((p): Posting => (p.to === "unfiled" && category ? { to: "category", category: category.id, amount: p.amount } : p)) }
}

export const plan = (category: Category, dollars: number, more: Partial<CategoryPlan> = {}): CategoryPlan => ({ category: category.id, monthly: $(dollars), ...more })

/** A bill of so many dollars whenever none has come, and those that did. */
export const billedAt = (item: ScheduledItem, dollars: number, ...came: ReadonlyArray<readonly [day: string, dollars: number]>): Biller => {
  const line = id<PartId>()
  return {
    item: item.id,
    template: { meters: [], lines: [{ id: line, name: "Power", basis: "fixed", perUnit: 0, perDay: 0, fixed: $(dollars), rate: 0, isUsage: true }], days: 30, followsBills: true },
    received: came.map(([day, n]) => ({ id: id<PartId>(), date: d(day), readings: [], lines: [{ id: id(), name: "Power", amount: $(n), billLineID: line }], note: "" }))
  }
}

export interface Made {
  readonly accounts: ReadonlyArray<Account>
  readonly categories: ReadonlyArray<Category>
  readonly items?: ReadonlyArray<ScheduledItem>
  readonly entries?: ReadonlyArray<Entry>
  readonly plans?: ReadonlyArray<CategoryPlan>
  readonly book?: Budget["book"]
  readonly billing?: ReadonlyArray<Biller>
}
export const homeWith = ({ accounts, billing = [], book, categories, entries = [], items = [], plans = [] }: Made): Household => {
  const { mortgage: _, retirement: __, ...h } = demo(), { budgetAccount: ___, ...preferences } = h.preferences
  return {
    ...h, preferences, ledger: { ...ledger(accounts, entries), categories }, scheduling: { items }, payroll: {}, billing,
    budget: { plans, ...(book ? { book } : {}) }, importing: { links: [], payeeRules: [], history: [] }
  }
}

export const monthOfBudget = (h: Household, today: string, month = today) => budgetFor(h, d(today))(d(month))
/** What a forecast spends for the budget: each week's day, and what it's made of in dollars. */
export const budgeted = (h: Household, today: string, months = 3) => {
  const f = householdForecast(h, d(today), { through: Days.addMonths(d(today), months) })
  return f.items.filter((i) => i.source.kind === "budget").map((i) => ({ day: Days.toIso(i.day), amount: -i.amount / 100, detail: i.detail, lines: Object.fromEntries((i.charges ?? []).map((c) => [c.name, c.amount / 100])) }))
}
