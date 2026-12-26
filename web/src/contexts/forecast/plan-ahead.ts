import { type AccountId, type CategoryId, type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { Province } from "../calendar/index.ts"
import type { Account } from "../ledger/index.ts"
import type { PayoffSchedule } from "../mortgage/index.ts"
import { type Benefits, type HomeSale, isPension, partnersOwn, pricesOn, type RetirementPlan, saleDay, type TaxRules } from "../retirement/index.ts"
import type { ForecastItem, OfThePlan } from "./item.ts"
import type { WorkIncome } from "./years-income.ts"

/* The retirement plan, as the forecast needs it, and what it brings on days that are known beforehand. */

export interface PlanAhead {
  /** With the day you retire filled in. */
  readonly plan: RetirementPlan
  /** Yours, then your partner's. */
  readonly benefits: ReadonlyArray<Benefits>
  /** Where income lands and spending comes from. Without one the plan pays nothing in. */
  readonly everyday?: Account | undefined
  /** Where what's above the comfortable amount goes, if that's chosen. */
  readonly extraInto?: Account | undefined
  /** Where the money from selling the home goes. */
  readonly proceedsInto?: Account | undefined
  readonly taxOn: TaxRules["taxOn"]
  readonly province: Province
  /** What a scheduled income stands for on a return. Undefined for what isn't income, such as money for savings. */
  readonly workIncome: (item: ForecastItem) => WorkIncome | undefined
  readonly otherIncome?: CategoryId | undefined
  readonly rent?: CategoryId | undefined
}

/** Something of the plan's on a day. */
export const planItem = (
  key: string, source: OfThePlan, day: Day, its: Pick<ForecastItem, "account" | "amount" | "detail" | "name"> & { readonly to?: AccountId; readonly category?: CategoryId | undefined }
): ForecastItem => ({ ...its, id: `plan|${key}|${Days.toIso(day)}`, day, nominal: day, source, isEstimate: true, isTransfer: its.to !== undefined, isLate: false })

const cameFrom = "from your retirement plan"

/** The first of each month, from the month a day is in. */
const months = (from: Day, through: Day): ReadonlyArray<{ readonly year: number; readonly month: number }> => {
  const { month, year } = Days.civil(from), last = Days.civil(through)
  return Array.from({ length: Math.max(0, (last.year - year) * 12 + last.month - month + 1) }, (_, i) => ({
    year: year + Math.floor((month - 1 + i) / 12), month: (month - 1 + i) % 12 + 1
  }))
}

/** CPP and OAS on the 27th, and pensions on the 25th, by age that day. */
export const planIncomes = ({ benefits, everyday, otherIncome, plan }: PlanAhead, today: Day, through: Day): ReadonlyArray<ForecastItem> => {
  if (!everyday) return []
  const paid = benefits.flatMap(({ cpp, oas, pensions, who }) => [
    { key: `cpp|${who}`, source: { kind: "cpp", who }, name: "CPP", detail: `Canada Pension Plan, ${cameFrom}`, on: 27, yearly: cpp },
    { key: `oas|${who}`, source: { kind: "oas", who }, name: "OAS", detail: `Old Age Security, ${cameFrom}`, on: 27, yearly: oas },
    ...pensions.map(({ income, on: yearly }) => ({
      key: `income|${income.id}|${who}`, name: income.name, detail: `Pension, ${cameFrom}`, on: 25, yearly,
      source: { kind: "planIncome", income: income.id, who, isTaxable: income.taxable, isPension: isPension(income) }
    } as const))
  ] as const)
  return months(today, through).flatMap(({ month, year }) => paid.flatMap(({ detail, key, name, on, source, yearly }) => {
    const day = Days.clampedDay(year, month, on), amount = day < today || day > through ? 0 : yearly(day)
    return amount <= 0 ? [] : [planItem(key, source, day, {
      name: source.who === "partner" ? partnersOwn(plan, name) : name, detail, account: everyday.id, category: otherIncome,
      // To the cent once it's a payment.
      amount: Money.rounded(amount * 100 / 12 * pricesOn(plan, today, day))
    })]
  }))
}

/** The home's sale, when it's still to come. */
export interface SaleAhead {
  readonly day: Day
  readonly sale: HomeSale
  readonly home: Account
  readonly stops: ReadonlySet<ScheduledItemId>
  readonly rent: Cents
}
export const saleAhead = ({ plan }: PlanAhead, accounts: ReadonlyMap<AccountId, Account>, today: Day): SaleAhead | undefined => {
  const sale = plan.homeSale, home = sale && accounts.get(sale.homeAccountID)
  if (!sale || !home) return undefined
  const day = saleDay(plan, sale)
  return day <= today ? undefined : { day, sale, home, stops: new Set(sale.stops), rent: sale.rentMonthly }
}

/** Rent from the first of the month after the home's sold. */
export const rentAfter = ({ day: sold, rent }: SaleAhead, { everyday, plan, rent: category }: PlanAhead, today: Day, through: Day): ReadonlyArray<ForecastItem> => {
  if (!everyday || rent <= 0) return []
  return months(sold, through).slice(1).map(({ month, year }) => {
    const day = Days.day(year, month, 1)
    return planItem("rent", { kind: "rent" }, day, {
      name: "Rent", detail: `After selling your home, ${cameFrom}`, account: everyday.id, category,
      amount: Money.negate(Money.rounded(rent * pricesOn(plan, today, day)))
    })
  })
}

/** What selling at a price brings in, after its costs and what's left on the mortgage. */
export const proceedsOf = ({ day, sale }: SaleAhead, price: Cents, payoff: PayoffSchedule | undefined, balance: Cents): { readonly costs: Cents; readonly owed: Cents; readonly proceeds: Cents } => {
  const costs = Money.rounded(price * sale.sellingCosts)
  const isOwed = payoff !== undefined && (payoff.payoffDay === undefined || payoff.payoffDay > day)
  const owed = isOwed ? payoff.rows.findLast((r) => r.day <= day)?.balance ?? balance : Money.zero
  return { costs, owed, proceeds: Money.cents(Math.max(0, price - costs - owed)) }
}
