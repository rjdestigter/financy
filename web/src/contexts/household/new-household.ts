import type { CategoryId } from "../../shared-kernel/index.ts"
import type { Province } from "../calendar/index.ts"
import type { Category, CategoryRole, Subcategory, TopCategory } from "../ledger/index.ts"
import { fileVersion, type Household } from "./household.ts"

/* What a household is before anything is known of it: the usual categories, and nothing else. */

type Usual = readonly [name: string, inside?: ReadonlyArray<string>, more?: Partial<Pick<TopCategory, "isIncome" | "isIrregular">>]

const usual: ReadonlyArray<Usual> = [
  ["Mortgage", ["Interest", "Principal", "Property tax"]], ["Home", ["Rent"]], ["Food", ["Groceries", "Takeout"]], ["Utilities"], ["Transportation"], ["Health", ["Health & wellness"]],
  ["Subscriptions"], ["Gifts & donations"], ["Fees", ["Bank fees"]], ["Irregular", ["Travel", "Car"], { isIrregular: true }], ["Income", ["Salary", "Other income"], { isIncome: true }]
]
/** The jobs the app gives them, by "Top" or "Top/Inside". */
const roles: Readonly<Record<string, CategoryRole>> = {
  Mortgage: "mortgage", "Mortgage/Interest": "mortgageInterest", "Mortgage/Principal": "mortgagePrincipal", "Mortgage/Property tax": "propertyTax", "Income/Salary": "salary"
}
const roleOf = (key: string): { readonly role?: CategoryRole } => (roles[key] ? { role: roles[key] } : {})

const usualCategories = (newId: () => CategoryId): ReadonlyArray<Category> => usual.flatMap(([name, inside = [], more]) => {
  const top: TopCategory = { kind: "top", id: newId(), name, isIncome: false, isIrregular: false, ...more, colorKey: name, ...roleOf(name) }
  return [top, ...inside.map((sub): Subcategory => ({ kind: "inside", id: newId(), name: sub, parent: top.id, ...roleOf(`${name}/${sub}`) }))]
})

export const newHousehold = (province: Province, newId: () => string): Household => ({
  version: fileVersion, ledger: { accounts: [], categories: usualCategories(() => newId() as CategoryId), entries: [] }, scheduling: { items: [] }, billing: [], budget: { plans: [] },
  importing: { links: [], payeeRules: [], history: [] }, purchases: {}, payroll: {}, investments: { links: [] }, assistance: {},
  daysOff: { province, holidayOverrides: {}, extraDaysOff: [] }, preferences: { lookAheadDays: 45, projectionMonths: 12 }
})
