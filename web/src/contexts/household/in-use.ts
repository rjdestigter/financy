import type { AccountId, CategoryId } from "../../shared-kernel/index.ts"
import { billsInto } from "../billing/index.ts"
import { movesMoneyOf } from "../budgeting/index.ts"
import { filedUnder, problemWithRemoving, register } from "../ledger/index.ts"
import { sellsFrom } from "../retirement/index.ts"
import type { Household } from "./household.ts"

/* What the parts of a household use a category or an account for. One that's used can't be deleted. */

/** How many of each have something under a category. A transaction or a scheduled item counts once, whatever of it is there. */
export interface CategoryUse {
  readonly transactions: number
  readonly scheduled: number
  readonly rules: number
  readonly items: number
}
export const categoryUse = (h: Household, id: CategoryId): CategoryUse => {
  const bills = new Set(h.billing.flatMap((b) => (billsInto(b, id) ? [b.item] : [])))
  return {
    transactions: filedUnder(h.ledger, id), scheduled: h.scheduling.items.filter((i) => i.category === id || bills.has(i.id)).length,
    rules: h.importing.payeeRules.filter((r) => r.categoryID === id).length, items: (h.purchases.catalogue ?? []).filter((i) => i.categoryID === id).length
  }
}
export const usesOf = ({ items, rules, scheduled, transactions }: CategoryUse): number => transactions + scheduled + rules + items

/** Why a category can't be deleted. Undefined when it can. */
export const whyCategoryStays = (h: Household, id: CategoryId): string | undefined =>
  problemWithRemoving(h.ledger.categories, id) ??
  (usesOf(categoryUse(h, id)) > 0 ? "Something is filed under it: merge or archive it instead."
    : movesMoneyOf(h.budget, id) ? "Money was moved to or from it on the Budget: merge or archive it instead." : undefined)

/** Why an account can't be deleted. Undefined when it can. */
export const whyAccountStays = (h: Household, id: AccountId): string | undefined => {
  const isScheduled = h.scheduling.items.some(({ flow }) => (flow.kind === "transfer" ? flow.from === id || flow.to === id : flow.account === id))
  const paid = h.ledger.accounts.find((a) => a.paidFrom === id)
  return isScheduled || register(h.ledger).some((r) => r.account === id) ? "This account has transactions or scheduled items."
    : h.mortgage && [h.mortgage.accountID, h.mortgage.payFromAccountID].includes(id) ? "Your mortgage uses this account."
    : paid ? `${paid.name} is paid from this account.`
    : h.retirement && sellsFrom(h.retirement, id) ? "Your retirement plan sells what's in this account." : undefined
}
