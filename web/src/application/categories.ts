import { Result } from "effect"
import { type CategoryPlan, monthKey, monthOf, planOf, type SetBy, standingPlan } from "../contexts/budgeting/index.ts"
import { budgetFacts, categoryUse, type Household, type HouseholdCommand, usesOf, whyCategoryStays } from "../contexts/household/index.ts"
import {
  type Category, categoryColours, categoryPath, inTreeOrder, type KindOfMoney, kindOfMoney, lineage, neighbourOf, problemWithMerging, problemWithMoving, problemWithNewCategory
} from "../contexts/ledger/index.ts"
import { type CategoryId, type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { planFor } from "./budget/planning.ts"
import { type Dealing, type Dealt, doing, type Fresh, type NotDealt, refuse } from "./dealing.ts"

/* The names spending and income are sorted under, as Settings has them. */

const ledger = (command: Extract<HouseholdCommand, { domain: "ledger" }>["command"]): HouseholdCommand => ({ domain: "ledger", command })
const nameOf = (h: Household, id: CategoryId): string => h.ledger.categories.find((c) => c.id === id)?.name ?? "that category"
const counted = (n: number, what: string): string => `${n} ${what}${n === 1 ? "" : "s"}`
const listed = new Intl.ListFormat("en", { type: "conjunction" })

export const kindsOfMoney: ReadonlyArray<{ readonly id: KindOfMoney; readonly name: string }> = [
  { id: "spending", name: "Spending" }, { id: "irregular", name: "Irregular: once or twice a year" }, { id: "income", name: "Income" }
]
const colourNames: Readonly<Record<(typeof categoryColours)[number], string>> = {
  "Income": "Green", "Mortgage": "Slate blue", "Loans": "Grey", "Home": "Purple", "Irregular": "Brown", "Utilities": "Blue", "Food": "Gold", "Gifts & donations": "Pink",
  "Health": "Indigo", "Subscriptions": "Teal", "Fees": "Taupe"
}
export const colourChoices = categoryColours.map((id) => ({ id, name: colourNames[id] }))
/** The colour a key stands for, whatever its capitals. */
export const colourOf = (key: string): (typeof categoryColours)[number] => categoryColours.find((c) => c.toLowerCase() === key.toLowerCase()) ?? "Fees"

// ── The tree ────────────────────────────────────────────────────────────────────────────────────────────────────────

export interface CategoryRow {
  readonly category: Category
  readonly level: number
  readonly tags: ReadonlyArray<string>
  readonly transactions: number
  /** Of it and everything inside it. What bills, the mortgage or pay plan isn't in it. Undefined for income, or for nothing. */
  readonly monthly: Cents | undefined
}

/** What it's planned at a month as things are now. A plan that starts later isn't it yet. */
const monthlyNow = (h: Household, category: CategoryId, today: Day): Cents => standingPlan(planOf(h.budget, category), monthKey(today))

export const categoryRows = (h: Household, withArchived: boolean, today: Day): ReadonlyArray<CategoryRow> => {
  const { categories } = h.ledger, up = lineage(categories), { setBy } = budgetFacts(h)
  const own = new Map(categories.map((c) => [c.id, setBy.has(c.id) ? Money.zero : monthlyNow(h, c.id, today)])), all = new Map<CategoryId, number>()
  for (const [id, amount] of own) for (const c of up(id)) all.set(c.id, (all.get(c.id) ?? 0) + amount)
  return inTreeOrder(categories, { withArchived }).map(({ category, level }) => {
    const top = up(category.id).at(-1), money = top?.kind === "top" ? kindOfMoney(top) : "spending", monthly = Money.cents(all.get(category.id) ?? 0)
    return {
      category, level, transactions: categoryUse(h, category.id).transactions, monthly: money === "income" || monthly <= 0 ? undefined : monthly,
      tags: [...(level === 1 && money === "income" ? ["Income"] : level === 1 && money === "irregular" ? ["Irregular"] : []), ...(category.archived ? ["Archived"] : [])]
    }
  })
}
export const howManyArchived = (h: Household): number => h.ledger.categories.filter((c) => c.archived).length

// ── One of them ─────────────────────────────────────────────────────────────────────────────────────────────────────

/** Its monthly plan as a field, or what plans it instead. */
export type MonthlyPlan =
  | { readonly kind: "typed"; readonly label: string; readonly amount: Cents; readonly hint: string }
  | { readonly kind: "planned"; readonly says: string }

export interface CategoryView {
  readonly category: Category
  readonly level: number
  readonly money: KindOfMoney
  readonly plan: MonthlyPlan | undefined
  readonly usedBy: string
  /** Why it can't be deleted. */
  readonly stays: string | undefined
  /** Other groups and categories it can go inside, the one it's in included. */
  readonly canGoIn: ReadonlyArray<{ readonly id: CategoryId; readonly name: string }>
  readonly canMergeInto: ReadonlyArray<{ readonly id: CategoryId; readonly name: string }>
  readonly canHoldMore: boolean
  readonly canGoUp: boolean
  readonly canGoDown: boolean
}

const plannedBy = (by: SetBy, { role }: Category): string =>
  by === "pay" ? "Planned from what comes off each month's pays: the pay statement once it's in, otherwise the pay calculator."
    : by === "bills" ? "Planned from the bills filed under it (the bill once it's in, otherwise the estimate), so it follows your bills."
    : role === "extraMortgage" ? "Planned from the extra payments set on the Mortgage screen."
    : "Planned from each month's mortgage payment, split into interest, principal and property tax on the Mortgage screen's schedule."

const planOfOne = (h: Household, c: Category, money: KindOfMoney, hasInside: boolean, today: Day): MonthlyPlan | undefined => {
  const by = budgetFacts(h).setBy.get(c.id), monthly = monthlyNow(h, c.id, today)
  return money === "income" ? undefined : by ? { kind: "planned", says: plannedBy(by, c) } : {
    kind: "typed", amount: monthly, label: hasInside ? `Monthly budget for ${c.name} itself` : "Monthly budget",
    hint: hasInside ? `For spending filed under ${c.name} directly. The budgets of the categories inside it are added to this.`
      : [...(money === "irregular" ? [`${Money.formatMoney(Money.cents(monthly * 12), { decimals: false })} a year.`] : []), `From ${Days.monthName(today)} on; months before keep their plans.`].join(" ")
  }
}

/** The jobs the app gives a category, as someone would say them. */
const filesHere = ({ role }: Category): string =>
  role === undefined ? "" : ` The app also files ${role === "interest" ? "estimated interest" : role === "mortgage" ? "mortgage payments" : role === "extraMortgage" ? "extra mortgage payments"
    : ["mortgageInterest", "mortgagePrincipal", "propertyTax"].includes(role) ? "a part of your mortgage payments" : "a part of your pay"} here.`

const usedBy = (h: Household, c: Category): string => {
  const { items, rules, scheduled, transactions } = categoryUse(h, c.id)
  const parts = [[transactions, "transaction"], [scheduled, "scheduled item"], [rules, "payee rule"], [items, "catalogue item"]] as const
  const some = parts.flatMap(([n, what]) => (n > 0 ? [counted(n, what)] : []))
  return `${some.length === 0 ? "Nothing is filed under this yet." : `Used by ${listed.format(some)}.`}${filesHere(c)}`
}

export const categoryView = (h: Household, id: CategoryId, today: Day): CategoryView | undefined => {
  const { categories } = h.ledger, category = categories.find((c) => c.id === id), up = lineage(categories)(id), top = up.at(-1), path = categoryPath(categories)
  if (!category) return undefined
  const inUse = inTreeOrder(categories, { withArchived: false }).map(({ category: c }) => ({ id: c.id, name: path(c.id) })), isIn = category.kind === "inside" ? category.parent : undefined
  const money = top?.kind === "top" ? kindOfMoney(top) : "spending"
  return {
    category, level: up.length, money, plan: planOfOne(h, category, money, categories.some((c) => c.kind === "inside" && c.parent === id), today), usedBy: usedBy(h, category), stays: whyCategoryStays(h, id),
    canGoIn: [
      ...(isIn !== undefined && !inUse.some((c) => c.id === isIn) ? [{ id: isIn, name: path(isIn) }] : []),
      ...inUse.filter((c) => c.id === isIn || problemWithMoving(categories, id, c.id) === undefined)
    ],
    canMergeInto: inUse.filter((c) => problemWithMerging(categories, id, c.id) === undefined).toSorted((a, b) => a.name.localeCompare(b.name)),
    canHoldMore: up.length < 3 && !category.archived, canGoUp: neighbourOf(categories, id, -1) !== undefined, canGoDown: neighbourOf(categories, id, 1) !== undefined
  }
}

// ── Changing it ─────────────────────────────────────────────────────────────────────────────────────────────────────

const mayStart = (h: Household, parent: CategoryId | undefined): string => {
  const names = ["New category", ...Array.from({ length: h.ledger.categories.length + 1 }, (_, i) => `New category ${i + 2}`)]
  return names.find((name) => problemWithNewCategory(h.ledger.categories, { name, parent }) === undefined) ?? names[0]!
}

/** One to be given a name: a group of its own, or inside another. */
export const startCategory = (h: Household, parent: CategoryId | undefined, { id }: Pick<Fresh, "id">): Result.Result<Dealt & { readonly category: CategoryId }, NotDealt> => {
  const category = id() as CategoryId, name = mayStart(h, parent)
  return Result.map(doing(h, ledger({ kind: "addCategory", category: { id: category, name, parent } }), parent === undefined ? `Added ${name}.` : `Added ${name} inside ${nameOf(h, parent)}.`),
    (dealt) => ({ ...dealt, category }))
}

export const renameCategory = (h: Household, category: CategoryId, name: string): Dealing =>
  doing(h, ledger({ kind: "renameCategory", category, name }), `Renamed ${nameOf(h, category)} to ${name.trim()}.`)
export const putInside = (h: Household, category: CategoryId, parent: CategoryId | undefined): Dealing =>
  doing(h, ledger({ kind: "moveCategory", category, parent }), parent === undefined ? `${nameOf(h, category)} is a group of its own now.` : `Moved ${nameOf(h, category)} inside ${nameOf(h, parent)}.`)
export const sayKindOfMoney = (h: Household, category: CategoryId, money: KindOfMoney): Dealing =>
  doing(h, ledger({ kind: "describeGroup", category, details: { money } }),
    `${nameOf(h, category)}, with everything inside it, is ${money === "income" ? "income" : money === "irregular" ? "for what comes once or twice a year" : "everyday spending"} now.`)
export const giveColour = (h: Household, category: CategoryId, colorKey: string): Dealing =>
  doing(h, ledger({ kind: "describeGroup", category, details: { colorKey } }), `Changed the colour of ${nameOf(h, category)}.`)
export const nudgeCategory = (h: Household, category: CategoryId, by: -1 | 1): Dealing => doing(h, ledger({ kind: "nudgeCategory", category, by }), `Moved ${nameOf(h, category)} ${by < 0 ? "up" : "down"}.`)

/** From this month on: what the months before planned stays. */
export const planMonthly = (h: Household, category: CategoryId, amount: Cents, today: Day, fresh: Fresh): Dealing =>
  planFor(h, { category, amount, month: monthOf(today), onlyThisMonth: false }, today, fresh)

export const archiveCategory = (h: Household, category: CategoryId, isArchived: boolean): Dealing => doing(h, ledger({ kind: "archiveCategory", category, isArchived }),
  isArchived ? `Archived ${nameOf(h, category)}. It's hidden from menus and the budget; past transactions keep it.` : `${nameOf(h, category)} is back in menus and the budget.`)

const hasPlan = ({ history, monthly, only }: CategoryPlan): boolean => [monthly, ...Object.values(history ?? {}), ...Object.values(only ?? {})].some((amount) => amount !== 0)

/** What bills, the mortgage or pay plan has no plan that's typed. One that goes together with it stops counting, and that can't be seen anywhere else. */
const planLost = (h: Household, category: CategoryId, into: CategoryId) => (after: Household): string => {
  const { setBy } = budgetFacts(h), by = budgetFacts(after).setBy.get(into), typed = [category, into].filter((id) => !setBy.has(id)).map((id) => planOf(h.budget, id)).filter(hasPlan)
  if (by === undefined || typed.length === 0) return ""
  const amount = Money.sum(typed.map((p) => p.monthly))
  return ` ${nameOf(after, into)} is planned from ${by === "bills" ? "its bills" : by === "pay" ? "your pay" : "your mortgage"}, so the plan you typed${amount > 0 ? ` (${Money.formatMoney(amount, { decimals: false })} a month)` : ""} doesn't count any more, in past months either.`
}

export const mergeCategory = (h: Household, category: CategoryId, into: CategoryId): Dealing => {
  const n = usesOf(categoryUse(h, category)), lost = planLost(h, category, into)
  return doing(h, ledger({ kind: "mergeCategory", category, into }), (after) => `Merged ${nameOf(h, category)} into ${categoryPath(h.ledger.categories)(into)}${n > 0 ? `: ${counted(n, "item")} moved` : ""}.${lost(after)}`)
}

export const deleteCategory = (h: Household, category: CategoryId): Dealing => {
  const why = whyCategoryStays(h, category)
  return why !== undefined ? refuse(why) : doing(h, ledger({ kind: "removeCategory", category }), `Deleted ${nameOf(h, category)}.`)
}
