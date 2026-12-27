import type { Charge, PlanAhead, WorkIncome } from "../../contexts/forecast/index.ts"
import { type Household, jobsOf, paidByJobs } from "../../contexts/household/index.ts"
import type { Category } from "../../contexts/ledger/index.ts"
import { grossOn, taxWithoutWork, yearTables } from "../../contexts/payroll/index.ts"
import {
  ageOn, benefitsOf, everydayAccountOf, extraAccountOf, proceedsAccountOf, retireDay, type RetirementPlan, savedForRetirement
} from "../../contexts/retirement/index.ts"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { isIncomeIn } from "../budget/payday.ts"
import { depositOf } from "../pay/job-pays.ts"
import { isTakeHomePay } from "../pay/take-home.ts"

/* The household's retirement plan, with what the rest of the household says about it. */

/** The day the last of the jobs ends, when they all have an end. */
export const lastDayOfWork = (h: Household): Day | undefined => {
  const ends = jobsOf(h).flatMap((job) => {
    const deposit = depositOf(h, job)
    return deposit?.isActive ? [deposit.schedule.end] : []
  })
  return ends.length === 0 ? undefined : ends.reduce<Day | undefined>(
    (last, end) => (last === undefined || end.kind !== "on" ? undefined : Days.latest(last, end.day)), -Infinity as Day)
}

/** The plan as everything goes by it, with the day you retire filled in: the one after the last job ends, or the birthday planned for. Nothing stops or starts because of it. */
export const planOf = (h: Household): RetirementPlan | undefined => {
  if (!h.retirement) return undefined
  const { retireDate: _, ...plan } = h.retirement, last = lastDayOfWork(h)
  const day = last === undefined ? retireDay(plan) : Days.addDays(last, 1)
  return { ...plan, ...(last === undefined ? {} : { retireDate: day }), retireAge: ageOn(plan.birth, day) }
}

/** Gross pay a year now, from the main job. */
export const yearlyGross = (h: Household, today: Day): Cents => {
  const { main } = h.payroll
  return main === undefined ? Money.zero : Money.cents(grossOn(main, today) * main.periodsPerYear)
}

/** What was paid, before anything came off it. On a deposit's lines pay is a credit, and pay taken back is under Salary too. */
const grossIn = (charges: ReadonlyArray<Charge>, salary: Category["id"] | undefined): Cents =>
  Money.negate(Money.sum(charges.filter((c) => c.amount < 0 || (c.category !== undefined && c.category === salary)).map((c) => c.amount)))

const workIncomeIn = (h: Household, plan: RetirementPlan): PlanAhead["workIncome"] => {
  const jobs = paidByJobs(h), salary = h.ledger.categories.find((c) => c.role === "salary")?.id, saved = new Set(savedForRetirement(plan, h.ledger.accounts).flatMap((a) => (a.kind === "chequing" ? [] : [a.id])))
  const isTakeHome = isTakeHomePay(h), items = new Map(h.scheduling.items.map((i) => [i.id, { owner: i.owner, isTakeHome: isTakeHome(i) }]))
  return ({ account, amount, charges, isTransfer, source }): WorkIncome | undefined => {
    if (amount <= 0 || isTransfer || source.kind !== "scheduled") return undefined
    const item = items.get(source.item), owner = item?.owner
    // Pay is income wherever it lands, and so is all that comes into chequing. Anything else that comes into savings is money saved.
    return jobs.has(source.item) && charges && charges.length > 0 ? { kind: "pay", amount: grossIn(charges, salary), owner }
      : item?.isTakeHome ? { kind: "pay", amount, owner, isTaxedAlready: true }
      : saved.has(account) ? undefined : { kind: "other", amount, owner }
  }
}

/** What the forecast needs of the plan. Tax goes by this year's tables, in dollars of today. */
export const planAhead = (h: Household, today: Day): PlanAhead | undefined => {
  const plan = planOf(h)
  if (!plan) return undefined
  const { accounts, categories } = h.ledger, { province } = h.daysOff, tables = yearTables(Days.civil(today).year, province)
  const isIncome = isIncomeIn(h), named = (name: string, income: boolean) => categories.find((c) => c.name === name && isIncome(c.id) === income)?.id
  return {
    plan,
    benefits: benefitsOf(plan, { gross: yearlyGross(h, today), mostPensionable: tables.ceiling, lastDayOfWork: lastDayOfWork(h) }, today),
    everyday: everydayAccountOf(plan, accounts),
    extraInto: extraAccountOf(plan, accounts),
    proceedsInto: proceedsAccountOf(plan, accounts),
    province,
    taxOn: (of) => {
      const { federal, provincial } = taxWithoutWork(tables, of)
      return federal + provincial
    },
    workIncome: workIncomeIn(h, plan),
    otherIncome: named("Other income", true),
    rent: named("Rent", false)
  }
}
