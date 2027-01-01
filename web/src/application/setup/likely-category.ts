import type { Household } from "../../contexts/household/index.ts"
import type { Category } from "../../contexts/ledger/index.ts"
import type { RegularItem } from "../../contexts/regularity/index.ts"
import { timesAYear } from "../../contexts/scheduling/index.ts"
import type { CategoryId } from "../../shared-kernel/index.ts"

/* What something that repeats is probably for, by its name alone. It's shown to the person, who can pick another. */

export const utility = /\b(hydro|electric(ity|al)?|power|energy|natural gas|utilit(y|ies)|water)\b/i

/** Words that only mean one thing in a payee, and the category of a new household they go under. */
const telling: ReadonlyArray<readonly [RegExp, string]> = [[/\brent\b(?![ -]a\b)|\blandlord\b/i, "Rent"], [/\bmortgage\b/i, "Mortgage"], [utility, "Utilities"]]

const pay = /\b(pay|payroll|salary|wages?)\b/i, notPay = /\b(e-?transfer|interest|dividends?|distribution|refund|rebate|benefit|allowance|pension)\b/i

/** Money in is pay when it says so, or comes at least twice a month as little else does. Anything else is other income, and a payment whose name doesn't tell is asked. */
export const likelyCategory = (h: Household, { category, flow, name, schedule }: Pick<RegularItem, "category" | "flow" | "name" | "schedule">): CategoryId | undefined => {
  if (category !== undefined || flow.kind === "transfer") return category
  const inUse = h.ledger.categories.filter((c) => !c.archived), called = (is: (c: Category) => boolean) => inUse.find(is)?.id
  if (flow.kind === "income") {
    const isPay = pay.test(name) || (!notPay.test(name) && (timesAYear(schedule) ?? 0) >= 24)
    return called((c) => (isPay ? c.role === "salary" : c.name === "Other income"))
  }
  const [, wanted] = telling.find(([words]) => words.test(name)) ?? []
  return wanted === undefined ? undefined : called((c) => c.name === wanted)
}
