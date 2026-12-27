import { Schema } from "effect"
import type { Account } from "../ledger/index.ts"
import { AccountId, Cents, Day, Days, Money, type Owner, PartId, ScheduledItemId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

/* The plan: the answers the forecast needs for the years after work, and the days it runs on. */

/** A workplace pension that pays a set amount, or any other income in retirement. */
export const PlanIncome = Schema.Struct({
  id: PartId,
  name: Schema.String,
  /** A year, in today's dollars. */
  annual: Cents,
  fromAge: Schema.Finite,
  indexed: Schema.Boolean,
  taxable: Schema.Boolean,
  /** The last year of age it's paid in. Missing: for life. */
  toAge: opt(Schema.Finite),
  /** Missing: a pension when it's taxed. */
  pension: opt(Schema.Boolean),
  /** How much of inflation it rises by. Missing: all of it when it's indexed. */
  indexShare: opt(Schema.Finite),
  /** Where the amount comes from, such as "Pension statement, Dec 31, 2025". */
  source: opt(Schema.String)
})
export type PlanIncome = typeof PlanIncome.Type

export const HomeSale = Schema.Struct({
  homeAccountID: AccountId,
  age: Schema.Finite,
  sellingCosts: Schema.Finite,
  rentMonthly: Cents,
  stops: Schema.Array(ScheduledItemId),
  intoAccountID: opt(AccountId),
  /** It wins from the age. */
  date: opt(Day)
})
export type HomeSale = typeof HomeSale.Type

/** Figures of the government, and rules of thumb, where someone changed them. */
export const Assumptions = Schema.Struct({
  cppMaxAt65: Cents,
  oasFull: Cents,
  oasClawbackFrom: Cents,
  goalShare: Schema.Finite,
  careerStartAge: Schema.Finite,
  careerPayShare: Schema.Finite,
  conservativeChange: Schema.Finite,
  optimisticChange: Schema.Finite
})
export type Assumptions = typeof Assumptions.Type
/** For 2026, in dollars a year. */
export const builtIn: Assumptions = {
  cppMaxAt65: Money.cents(1_809_180), oasFull: Money.cents(915_000), oasClawbackFrom: Money.cents(9_532_300),
  goalShare: 0.7, careerStartAge: 22, careerPayShare: 0.85, conservativeChange: -0.015, optimisticChange: 0.01
}

export const Partner = Schema.Struct({
  name: Schema.String,
  birth: Day,
  /** Missing: none. It's never estimated. */
  cppAt65: opt(Cents),
  cppStartAge: Schema.Finite,
  oasStartAge: Schema.Finite,
  yearsInCanada: Schema.Finite,
  pensions: Schema.Array(PlanIncome)
})
export type Partner = typeof Partner.Type

export const RetirementPlan = Schema.Struct({
  birth: Day,
  retireAge: Schema.Finite,
  lifeExpectancy: Schema.Finite,
  cppStartAge: Schema.Finite,
  oasStartAge: Schema.Finite,
  yearsInCanada: Schema.Finite,
  pensions: Schema.Array(PlanIncome),
  inflation: Schema.Finite,
  retirementReturn: Schema.Finite,
  goal: opt(Cents),
  cppAt65: opt(Cents),
  cppMonthlyAt60: opt(Cents),
  cppMonthlyAt70: opt(Cents),
  accounts: opt(Schema.Array(AccountId)),
  retireDate: opt(Day),
  homeSale: opt(HomeSale),
  moves: opt(
    Schema.Struct({
      cushion: Cents,
      day: Schema.Int,
      accountID: opt(AccountId),
      extraInto: opt(AccountId),
      order: opt(Schema.Array(AccountId)),
      scheduled: opt(Schema.Boolean)
    })
  ),
  oneForecast: opt(Schema.Boolean),
  partner: opt(Partner),
  splitPension: opt(Schema.Boolean),
  assumptions: opt(Assumptions)
})
export type RetirementPlan = typeof RetirementPlan.Type


export const rulesOf = ({ assumptions }: RetirementPlan): Assumptions => assumptions ?? builtIn
/** They're only kept while they differ from the built-in ones, which follow the years. */
export const withRules = ({ assumptions, ...plan }: RetirementPlan, change: Partial<Assumptions>): RetirementPlan => {
  const rules = { ...builtIn, ...assumptions, ...change }
  return (Object.keys(builtIn) as ReadonlyArray<keyof Assumptions>).every((key) => rules[key] === builtIn[key]) ? plan : { ...plan, assumptions: rules }
}
/** Paid to someone for a pension, as the tax return has it: it earns the pension amount, and can be split with a partner. */
export const isPension = ({ pension, taxable }: PlanIncome): boolean => taxable && pension !== false
export const indexationOf = ({ indexShare, indexed }: PlanIncome): number => indexShare ?? (indexed ? 1 : 0)

// ── Ages and the days they come on ──────────────────────────────────────────────────────────────────────────────────

/** The day someone turns an age. Born on February 29, it's the 28th in other years. */
export const birthday = (birth: Day, age: number): Day => Days.addMonths(birth, Math.round(age * 12))
export const ageOn = (birth: Day, day: Day): number => {
  const born = Days.civil(birth), now = Days.civil(day)
  return now.year - born.year - (day < birthday(birth, now.year - born.year) ? 1 : 0)
}
/** The last year of age the plan runs through: the one planned to, or today's when that's later. */
export const lastAge = ({ birth, lifeExpectancy }: RetirementPlan, today: Day): number => Math.max(lifeExpectancy, ageOn(birth, today))
/** Everything the plan does stops here. This day and the ones after it don't count. */
export const endDay = (plan: RetirementPlan, today: Day): Day => birthday(plan.birth, lastAge(plan, today) + 1)
/** The first day without work: the one after the last job, or the birthday at that age. */
export const retireDay = ({ birth, retireAge, retireDate }: RetirementPlan): Day => retireDate ?? birthday(birth, retireAge)
export const saleDay = ({ birth }: RetirementPlan, { age, date }: HomeSale): Day => date ?? birthday(birth, age)

// ── Whose something is ──────────────────────────────────────────────────────────────────────────────────────────────

/** One of the two people whose tax returns there are. */
export type Person = "you" | "partner"

/** Whose return an income goes on, and how much of it. Without a partner everything is yours. */
export const returnsOf = ({ partner }: RetirementPlan, owner: Owner | undefined): ReadonlyArray<{ readonly who: Person; readonly share: number }> =>
  partner === undefined || owner === undefined || owner === "you" ? [{ who: "you", share: 1 }]
    : owner === "partner" ? [{ who: "partner", share: 1 }] : [{ who: "you", share: 0.5 }, { who: "partner", share: 0.5 }]
/** A registered account is one person's: a joint one counts as yours. */
export const holderOf = ({ partner }: RetirementPlan, owner: Owner | undefined): Person => (partner !== undefined && owner === "partner" ? "partner" : "you")
/** Whose return what comes out of an account is on, and how much of it. */
export const returnsOfAccount = (plan: RetirementPlan, { owner, registration }: Pick<Account, "owner" | "registration">): ReturnType<typeof returnsOf> =>
  registration === undefined ? returnsOf(plan, owner) : [{ who: holderOf(plan, owner), share: 1 }]
export const birthOf = (plan: RetirementPlan, who: Person): Day => (who === "partner" && plan.partner ? plan.partner.birth : plan.birth)
/** "Sam's CPP". */
export const partnersOwn = ({ partner }: RetirementPlan, what: string): string => `${partner?.name.trim() || "Your partner"}'s ${what}`
