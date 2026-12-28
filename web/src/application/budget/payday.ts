import { type BudgetMonth, lastDayOf, monthOf, pace, smallestPay } from "../../contexts/budgeting/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { lineage } from "../../contexts/ledger/index.ts"
import { type CategoryId, type Cents, type Day, Money } from "../../shared-kernel/index.ts"
import { outlook } from "../household-forecast.ts"
import { budgetFor } from "./budget.ts"
import { type BudgetPayment, fixedPayments } from "./rows.ts"

/* What there is to spend until the next pay comes in. */

export interface NextPay {
  readonly day: Day
  /** Everything that comes in under income that day. */
  readonly amount: Cents
}

export const isIncomeIn = ({ ledger: { categories } }: Household) => {
  const up = lineage(categories)
  return (category: CategoryId | undefined): boolean => {
    const top = category === undefined ? undefined : up(category).at(-1)
    return top?.kind === "top" && top.isIncome
  }
}

/** The first pay after today: one that lands today is this payday. */
export const nextPay = (h: Household, today: Day, through?: Day): NextPay | undefined => {
  const isIncome = isIncomeIn(h), { items } = outlook(h, today)
  const first = items.find((i) => i.day > today && (through === undefined || i.day <= through) && i.amount >= smallestPay && !i.isTransfer && isIncome(i.category))
  return first && { day: first.day, amount: Money.sum(items.filter((i) => i.day === first.day && !i.isTransfer && isIncome(i.category)).map((i) => i.amount)) }
}

export interface UntilPayday {
  readonly pay: NextPay
  /** Today's included. */
  readonly days: number
  /** Those days' share of what's left. */
  readonly toSpend: Cents
  readonly perDay: Cents
  /** What still goes out for bills first, the largest first. */
  readonly goingOut: ReadonlyArray<BudgetPayment>
  readonly toSavings: Cents
}

const shareOf = (left: Cents, days: number, daysLeft: number): Cents => Money.cents(Math.trunc(Math.max(left, 0) * days / daysLeft))

/** Only when the next pay is in this month. */
export const untilPayday = (h: Household, today: Day): UntilPayday | undefined => {
  const pay = nextPay(h, today, lastDayOf(today))
  if (!pay) return undefined
  const b: BudgetMonth = budgetFor(h, today)(monthOf(today)), days = Math.max(pay.day - today, 1), toSpend = shareOf(b.left, days, pace(b, today).daysLeft)
  return {
    pay, days, toSpend, perDay: Money.cents(Math.trunc(toSpend / days)),
    goingOut: fixedPayments(h, today, b).filter((p) => !p.isPaid && p.day >= today && p.day < pay.day && p.amount > 0).toSorted((x, y) => y.amount - x.amount || x.day - y.day),
    toSavings: Money.sum(b.saved.filter((s) => !s.isDone && s.day >= today && s.day < pay.day).map((s) => s.amount))
  }
}

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })
const billsNamed = 2
/** "Rent, Hydro and Phone" */
export const listed = (parts: ReadonlyArray<string>): string => (parts.length < 2 ? parts.join("") : `${parts.slice(0, -1).join(", ")} and ${parts.at(-1)}`)

/** "Rent ($1,450) and the $800 to savings go out before then and are already counted." */
export const alreadyCounted = ({ goingOut, toSavings }: Pick<UntilPayday, "toSavings"> & { readonly goingOut: ReadonlyArray<Pick<BudgetPayment, "amount" | "name">> }): string => {
  const parts = [...goingOut.slice(0, billsNamed).map((p) => `${p.name} (${whole(p.amount)})`), ...(toSavings > 0 ? [`the ${whole(toSavings)} to savings`] : [])]
  if (parts.length === 0) return "Nothing fixed goes out before then."
  const isOne = parts.length === 1, all = listed(parts)
  return `${all[0]!.toUpperCase()}${all.slice(1)} ${isOne ? "goes" : "go"} out before then and ${isOne ? "is" : "are"} already counted.`
}
