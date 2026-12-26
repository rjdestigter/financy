import { oasPaidBack } from "./government-pensions.ts"

/* A year's tax for one person or two, in dollars. Each has a return of their own, and pension income can go on the other's. */

/** One person's year. */
export interface ReturnYear {
  /** Everything that's taxed, with pay. */
  readonly income: number
  /** The part that's a pension's: it earns the pension amount, and up to half can go on the other's return. */
  readonly pension: number
  readonly oas: number
  /** Pay whose tax came off already. It only sets the bracket that the rest falls in. */
  readonly settled: number
  /** On December 31. */
  readonly age: number
}

export interface TaxRules {
  readonly taxOn: (of: { readonly income: number; readonly pension: number; readonly age: number }) => number
  readonly oasPaidBackFrom: number
  readonly canSplit: boolean
}

export interface YearsTax {
  readonly tax: number
  /** Pension income that went from the first to the second. Below zero: the other way. */
  readonly moved: number
}

const owedBy = ({ age, income, oas, pension, settled }: ReturnYear, { oasPaidBackFrom, taxOn }: TaxRules): number =>
  taxOn({ income, pension, age }) + oasPaidBack(income, oas, oasPaidBackFrom) - (settled > 0 ? taxOn({ income: settled, pension: 0, age }) : 0)

const steps = (from: number, to: number): ReadonlyArray<number> => Array.from({ length: to - from + 1 }, (_, i) => from + i)

/** What the year's income owes beyond what came off pay, with as much of a pension moved as lowers that together. */
export const yearsTax = (people: ReadonlyArray<ReturnYear>, rules: TaxRules): YearsTax => {
  const apart: YearsTax = { tax: people.reduce((sum, p) => sum + owedBy(p, rules), 0), moved: 0 }, [one, other] = people
  if (!rules.canSplit || !one || !other || (one.pension <= 0 && other.pension <= 0)) return apart
  const moving = (by: number): YearsTax => ({
    moved: by,
    tax: owedBy({ ...one, income: one.income - by, pension: one.pension - by }, rules) + owedBy({ ...other, income: other.income + by, pension: other.pension + by }, rules)
  })
  const least = -other.pension / 2, most = one.pension / 2, step = (most - least) / 100
  const better = (so: YearsTax, by: number): YearsTax => {
    const now = moving(by)
    return now.tax < so.tax - 0.005 ? now : so
  }
  // The tax goes in straight pieces, so a look at each hundredth and a closer one around the best finds the least.
  const near = steps(0, 100).reduce((so, k) => better(so, least + step * k), apart)
  return steps(-20, 20).reduce((so, k) => better(so, Math.min(most, Math.max(least, near.moved + step * k / 20))), near)
}
