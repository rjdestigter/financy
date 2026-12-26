import { type Cents, type Day, Days, Money, type Owner } from "../../shared-kernel/index.ts"
import type { Account } from "../ledger/index.ts"
import {
  ageOn, birthOf, holderOf, type Person, pricesOn, retireDay, type RetirementPlan, returnsOf, returnsOfAccount, type ReturnYear, rulesOf, type TaxRules, yearsTax
} from "../retirement/index.ts"
import type { ForecastItem } from "./item.ts"
import { isTaxed, type Taken } from "./money-out.ts"

/* What each year's income comes to on each person's return, for the tax settled in April and for GIS the year after. */

interface PersonsIncome {
  /** From the plan and out of savings: its tax is still to be settled. */
  readonly taxable: Cents
  /** The part of it that's a pension's. */
  readonly pension: Cents
  readonly oas: Cents
  /** Income that nothing's taken off. */
  readonly other: Cents
  /** From a job, before anything's taken off. Its own tax comes off each pay. */
  readonly pay: Cents
}
export interface YearIncome extends Readonly<Record<Person, PersonsIncome>> {
  /** Tax kept from withdrawals. */
  readonly withheld: Cents
  /** There's something in it to settle in April. */
  readonly isSettled: boolean
}
export type Incomes = ReadonlyMap<number, YearIncome>

const none: PersonsIncome = { taxable: Money.zero, pension: Money.zero, oas: Money.zero, other: Money.zero, pay: Money.zero }
const emptyYear: YearIncome = { you: none, partner: none, withheld: Money.zero, isSettled: false }

/** Something that counts toward a year. */
export interface Counted {
  readonly year: number
  readonly on: ReadonlyArray<{ readonly who: Person; readonly amounts: Partial<PersonsIncome> }>
  readonly withheld?: Cents
  readonly isSettled: boolean
}

const plus = (a: PersonsIncome, b: Partial<PersonsIncome>): PersonsIncome => ({
  taxable: Money.add(a.taxable, b.taxable ?? Money.zero),
  pension: Money.add(a.pension, b.pension ?? Money.zero),
  oas: Money.add(a.oas, b.oas ?? Money.zero),
  other: Money.add(a.other, b.other ?? Money.zero),
  pay: Money.add(a.pay, b.pay ?? Money.zero)
})
const counting = (year: YearIncome, { isSettled, on, withheld = Money.zero }: Counted): YearIncome => on.reduce<YearIncome>(
  (so, { amounts, who }) => ({ ...so, [who]: plus(so[who], amounts) }),
  { ...year, withheld: Money.add(year.withheld, withheld), isSettled: year.isSettled || isSettled })

export const withCounted = (incomes: Incomes, counted: Counted): Incomes =>
  new Map(incomes).set(counted.year, counting(incomes.get(counted.year) ?? emptyYear, counted))
export const incomesOf = (all: ReadonlyArray<Counted>): Incomes =>
  new Map([...Map.groupBy(all, (c) => c.year)].map(([year, its]) => [year, its.reduce(counting, emptyYear)]))

const partOf = (amount: Cents, share: number): Cents => (share === 1 ? amount : Money.rounded(amount * share))

/** What an income stands for on a return. */
export interface WorkIncome {
  /** A job's pay, or what arrives with its tax off already. The rest is taxed in full once you've retired. */
  readonly kind: "pay" | "other"
  readonly amount: Cents
  readonly owner?: Owner | undefined
  /** Only what arrives is known: pay with no job behind it. */
  readonly isTaxedAlready?: boolean | undefined
}
/** From the year you retire other income is billed in April, also with nothing else in it. */
export const ofWork = (plan: RetirementPlan, { amount, kind, owner }: WorkIncome, day: Day): Counted => {
  const { year } = Days.civil(day)
  return {
    year, isSettled: kind === "other" && Days.day(year, 12, 31) >= retireDay(plan),
    on: returnsOf(plan, owner).map(({ share, who }) => ({ who, amounts: { [kind]: partOf(amount, share) } }))
  }
}

/** CPP, OAS and the plan's pensions. GIS and what a province adds aren't taxed, and nothing else of the plan's is income. */
export const ofPlanItem = ({ amount, day, source }: ForecastItem): ReadonlyArray<Counted> => {
  const { year } = Days.civil(day)
  switch (source.kind) {
    case "cpp": return [{ year, isSettled: true, on: [{ who: source.who, amounts: { taxable: amount } }] }]
    case "oas": return [{ year, isSettled: true, on: [{ who: source.who, amounts: { taxable: amount, oas: amount } }] }]
    case "planIncome": return !source.isTaxable ? []
      : [{ year, isSettled: true, on: [{ who: source.who, amounts: { taxable: amount, ...(source.isPension ? { pension: amount } : {}) } }] }]
    default: return []
  }
}

/** An RRSP as it would be once it's a RRIF. */
const paysPension = ({ registration }: Account): boolean => registration === "rrsp" || registration === "rrif" || registration === "lif"
/** Whether what comes out of an account counts as a pension: from 65, for its owner. */
export const isPensionFrom = (plan: RetirementPlan, account: Account, day: Day): boolean =>
  paysPension(account) && ageOn(birthOf(plan, holderOf(plan, account.owner)), day) >= 65

/** How much of a withdrawal is income: all of a taxed account's, and for the growth in them, a quarter of what leaves investments outside a plan. */
export const incomeShare = (account: Account): number =>
  isTaxed(account) ? 1 : account.registration === undefined && account.kind === "investment" ? 0.25 : 0

export const ofWithdrawal = (plan: RetirementPlan, { gross, held, isWithdrawal }: Taken, from: Account, day: Day): Counted | undefined => {
  const share = incomeShare(from)
  if (!isWithdrawal || gross <= 0 || share === 0) return undefined
  const income = Money.cents(Math.trunc(gross * share)), isPension = isPensionFrom(plan, from, day)
  return {
    year: Days.civil(day).year, withheld: held, isSettled: true,
    on: returnsOfAccount(plan, from).map(({ share, who }) => {
      const taxable = partOf(income, share)
      return { who, amounts: { taxable, ...(isPension ? { pension: taxable } : {}) } }
    })
  }
}

// ── What a year's income decides ────────────────────────────────────────────────────────────────────────────────────

/** Dollars of today in a cent of a year, by its middle. */
const middleOf = (plan: RetirementPlan, today: Day, year: number): number => pricesOn(plan, today, Days.day(year, 7, 1))

/** One person's income for GIS, in dollars of today: everything taxed but OAS, and pay by itself. */
export interface TestIncome {
  readonly net: number
  readonly pay: number
}
export const testIncome = (incomes: Incomes, year: number, plan: RetirementPlan, today: Day): Readonly<Record<Person, TestIncome>> => {
  const prices = middleOf(plan, today, year), its = incomes.get(year) ?? emptyYear
  const of = ({ oas, other, pay, taxable }: PersonsIncome): TestIncome => ({ net: (taxable + other + pay - oas) / 100 / prices, pay: pay / 100 / prices })
  return { you: of(its.you), partner: of(its.partner) }
}

/**
 * What's owed in April for a year, or given back when it's below zero: what the rest adds on top of the pay, less what was kept
 * from withdrawals. Pay's own tax came off it already. In a year before you retire the same goes for other income, which the
 * forecast takes as it's entered: taking something out of an RRSP doesn't bring a bill for that.
 */
export const owedFor = (year: number, incomes: Incomes, plan: RetirementPlan, taxOn: TaxRules["taxOn"], today: Day): Cents => {
  const its = incomes.get(year)
  if (!its?.isSettled) return Money.zero
  const prices = middleOf(plan, today, year), end = Days.day(year, 12, 31), inDollars = (c: Cents): number => c / 100 / prices
  const people = (plan.partner ? ["you", "partner"] as const : ["you"] as const).map((who): ReturnYear => {
    const { oas, other, pay, pension, taxable } = its[who], settled = inDollars(pay) + (end < retireDay(plan) ? inDollars(other) : 0)
    return { income: inDollars(taxable) + inDollars(other) + inDollars(pay), pension: inDollars(pension), oas: inDollars(oas), settled, age: ageOn(birthOf(plan, who), end) }
  })
  const { tax } = yearsTax(people, { taxOn, oasPaidBackFrom: rulesOf(plan).oasClawbackFrom / 100, canSplit: plan.splitPension !== false })
  return Money.subtract(Money.rounded(tax * 100 * prices), its.withheld)
}
