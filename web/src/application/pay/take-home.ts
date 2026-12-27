import { type Household, paidByJobs } from "../../contexts/household/index.ts"
import { findAccount, isCash } from "../../contexts/ledger/index.ts"
import { isIncomeIn } from "../budget/payday.ts"
import type { ScheduledItem } from "../../contexts/scheduling/index.ts"

/* Pay that's known only as a deposit, with no job behind it. What arrives has its tax off already. */

const payWords: ReadonlySet<string> = new Set(["pay", "payroll", "paycheque", "paycheck", "salary", "wages", "paie", "salaire"])
const saysPay = ({ matchText, name }: ScheduledItem): boolean =>
  [name, ...matchText].join(" ").toLowerCase().split(/\P{L}+/u).some((word) => payWords.has(word))

/**
 * Whether an income is take-home pay: it's filed under Salary, comes weekly, every few weeks or twice a month, or its name says
 * so. Monthly income by another name could as easily be rent, a benefit or interest.
 */
export const isTakeHomePay = (h: Household): ((item: ScheduledItem) => boolean) => {
  const jobs = paidByJobs(h), isIncome = isIncomeIn(h), { categories } = h.ledger
  return (item) => {
    const into = item.flow.kind === "income" && !jobs.has(item.id) ? findAccount(h.ledger, item.flow.account) : undefined
    if (!into || !isCash(into) || into.registration !== undefined) return false
    const category = categories.find((c) => c.id === item.category), { kind } = item.schedule.recurrence
    // The category by that name, until a job has given one the part.
    const isSalary = category?.role === "salary" || (category?.role === undefined && category?.name === "Salary" && isIncome(category.id))
    return isSalary || kind === "weekly" || kind === "twiceMonthly" || saysPay(item)
  }
}
