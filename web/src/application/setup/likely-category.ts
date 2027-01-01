import type { Household } from "../../contexts/household/index.ts"
import type { Category } from "../../contexts/ledger/index.ts"
import type { RegularItem } from "../../contexts/regularity/index.ts"
import type { CategoryId } from "../../shared-kernel/index.ts"

/* What something that repeats is probably for, by its name alone. It's shown to the person, who can pick another. */

export const utility = /hydro|electric|power|energy|natural gas|utilit|water/i

/** Words that only mean one thing in a payee, and the category of a new household they go under. */
const telling: ReadonlyArray<readonly [RegExp, string]> = [[/\b(rent|rental|landlord)\b/i, "Rent"], [/\bmortgage\b/i, "Mortgage"], [utility, "Utilities"]]

/** Money in that says it isn't pay. */
const notPay = /\b(interest|dividends?|distribution|refund|rebate|credit|benefit|allowance|ccb|gst|hst|cra|canada|pension|cpp|oas|rent|rental)\b/i

/** Regular money in is nearly always pay. Anything else has to say so in its name, and is asked when it doesn't. */
export const likelyCategory = (h: Household, { category, flow, name }: Pick<RegularItem, "category" | "flow" | "name">): CategoryId | undefined => {
  if (category !== undefined || flow.kind === "transfer") return category
  const inUse = h.ledger.categories.filter((c) => !c.archived), called = (is: (c: Category) => boolean) => inUse.find(is)?.id
  if (flow.kind === "income") return called((c) => (notPay.test(name) ? c.name === "Other income" : c.role === "salary"))
  const [, wanted] = telling.find(([words]) => words.test(name)) ?? []
  return wanted === undefined ? undefined : called((c) => c.name === wanted)
}
