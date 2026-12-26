import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { cppByStatement, cppEstimate, type CppEstimate, cppFrom, oasAt } from "./government-pensions.ts"
import { ageOn, birthOf, indexationOf, type Person, type PlanIncome, type RetirementPlan, rulesOf } from "./plan.ts"

/* What someone's CPP, OAS and pensions pay, by the plan. */

/** One person's. Each says what it pays a year on a day, in dollars of today: nothing before it starts. */
export interface Benefits {
  readonly who: Person
  readonly cpp: (day: Day) => number
  readonly oas: (day: Day) => number
  readonly pensions: ReadonlyArray<{ readonly income: PlanIncome; readonly on: (day: Day) => number }>
  /** How CPP was worked out, when no statement says. */
  readonly estimate?: CppEstimate | undefined
}

/** What an estimate of your CPP goes by. */
export interface Earnings {
  /** Gross pay a year now. */
  readonly gross: Cents
  /** The most pay CPP counts in a year, in dollars. */
  readonly mostPensionable: number
  readonly lastDayOfWork?: Day | undefined
}

const dollars = (c: Cents): number => c / 100

/** What a pension pays on a day. The part of inflation it misses is lost from today on, also in the years before it starts. */
const pensionOn = (plan: RetirementPlan, birth: Day, income: PlanIncome, today: Day) => (day: Day): number => {
  const age = ageOn(birth, day)
  return age < income.fromAge || (income.toAge !== undefined && age > income.toAge) ? 0
    : dollars(income.annual) * Days.growth((1 + plan.inflation * indexationOf(income)) / (1 + plan.inflation), today, day)
}

const yourCpp = (plan: RetirementPlan, { gross, lastDayOfWork, mostPensionable }: Earnings): { readonly yearly: number; readonly estimate?: CppEstimate } => {
  const { cppAt65, cppMonthlyAt60, cppMonthlyAt70, cppStartAge: start } = plan
  if (cppAt65 !== undefined) {
    const at65 = dollars(cppAt65)
    return {
      yearly: cppMonthlyAt60 === undefined || cppMonthlyAt70 === undefined ? cppFrom(at65, start)
        : cppByStatement({ at60: dollars(cppMonthlyAt60) * 12, at65, at70: dollars(cppMonthlyAt70) * 12 }, start)
    }
  }
  const rules = rulesOf(plan), estimate = cppEstimate({
    gross: dollars(gross), mostPensionable, most: dollars(rules.cppMaxAt65), careerStart: rules.careerStartAge, careerPayShare: rules.careerPayShare, start,
    stopWorking: lastDayOfWork === undefined ? plan.retireAge : ageOn(plan.birth, lastDayOfWork)
  })
  return { yearly: cppFrom(estimate.at65, start), estimate }
}

/** Yours, then your partner's. A partner's CPP is never estimated: without a figure it's none. */
export const benefitsOf = (plan: RetirementPlan, earnings: Earnings, today: Day): ReadonlyArray<Benefits> => {
  const full = dollars(rulesOf(plan).oasFull), { partner } = plan
  const of = (who: Person, cpp: number, its: Pick<RetirementPlan, "cppStartAge" | "oasStartAge" | "pensions" | "yearsInCanada">): Benefits => {
    const birth = birthOf(plan, who)
    return {
      who,
      cpp: (day) => (ageOn(birth, day) >= its.cppStartAge ? cpp : 0),
      oas: (day) => oasAt(ageOn(birth, day), { full, start: its.oasStartAge, yearsInCanada: its.yearsInCanada }),
      pensions: its.pensions.map((income) => ({ income, on: pensionOn(plan, birth, income, today) }))
    }
  }
  const { estimate, yearly } = yourCpp(plan, earnings)
  return [
    { ...of("you", yearly, plan), estimate },
    ...(partner ? [of("partner", cppFrom(dollars(partner.cppAt65 ?? Money.zero), partner.cppStartAge), partner)] : [])
  ]
}

/** What a dollar of today comes to on a day, as prices go up. */
export const pricesOn = ({ inflation }: Pick<RetirementPlan, "inflation">, today: Day, day: Day): number => Days.growth(1 + inflation, today, day)
/** An amount on a day in dollars of today, to the cent. */
export const inTodaysDollars = (plan: Pick<RetirementPlan, "inflation">, amount: Cents, today: Day, day: Day): Cents => Money.rounded(amount / pricesOn(plan, today, day))
