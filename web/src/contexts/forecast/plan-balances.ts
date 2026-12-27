import { type AccountId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { type Account, isCash } from "../ledger/index.ts"
import { ageOn, birthday, everydayAccountOf, inTodaysDollars, lastAge, pricesOn, type RetirementPlan } from "../retirement/index.ts"
import type { Forecast } from "./forecast.ts"

/* What's in the accounts over the plan, in dollars of today: month by month, and at each age. */

const isPlayed = ({ kind }: Account): boolean => kind === "chequing" || kind === "savings" || kind === "investment"
/** The accounts a plan is played on: the everyday one, then the other bank accounts and investments. */
export const playedAccounts = (plan: RetirementPlan, accounts: ReadonlyArray<Account>): ReadonlyArray<Account> => {
  const everyday = everydayAccountOf(plan, accounts)
  return [...(everyday ? [everyday] : []), ...accounts.filter((a) => isPlayed(a) && a.id !== everyday?.id)]
}

const balanceOn = ({ daily, through, today }: Forecast, account: AccountId, day: Day): Cents => daily.get(account)?.[Days.earliest(day, through) - today] ?? Money.zero

/** Every account's balance as a band, one on the other. */
export interface River {
  /** Your age each month, with a fraction. */
  readonly ages: ReadonlyArray<number>
  readonly bands: ReadonlyArray<{ readonly account: AccountId; readonly amounts: ReadonlyArray<number> }>
  readonly totals: ReadonlyArray<number>
  /** Months the everyday account is below zero. */
  readonly isShort: ReadonlyArray<boolean>
}

/** An age with a fraction, to place a day by. */
export const exactAge = ({ birth }: Pick<RetirementPlan, "birth">, day: Day): number => Days.yearsBetween(birth, day)

/** The birthday after the last age that's drawn. */
export const drawnTo = (plan: RetirementPlan, today: Day): Day => birthday(plan.birth, Math.max(plan.lifeExpectancy, ageOn(plan.birth, today) + 1) + 1)

const monthsUntil = (from: Day, to: Day): number => {
  const a = Days.civil(from), b = Days.civil(to)
  return Math.max(1, (b.year - a.year) * 12 + b.month - a.month)
}

export const riverOf = (f: Forecast, plan: RetirementPlan, accounts: ReadonlyArray<Account>): River => {
  const { through, today } = f, days = Array.from({ length: monthsUntil(today, drawnTo(plan, today)) + 1 }, (_, n) => Days.earliest(Days.addMonths(today, n), through))
  const played = playedAccounts(plan, accounts), real = played.map((a) => days.map((day) => balanceOn(f, a.id, day) / pricesOn(plan, today, day)))
  const bands = played.map((a, i) => ({ account: a.id, amounts: real[i]!.map((x) => Math.max(0, Math.round(x))) }))
  const hasEveryday = everydayAccountOf(plan, accounts) !== undefined
  return {
    ages: days.map((day) => exactAge(plan, day)), bands, totals: days.map((_, i) => bands.reduce((n, b) => n + b.amounts[i]!, 0)),
    // Less than a dollar is rounding.
    isShort: days.map((_, i) => hasEveryday && real[0]![i]! < -100)
  }
}

/** Every account on a birthday. For the age you are now, it's today. */
export interface AtAge { readonly age: number; readonly day: Day; readonly balances: ReadonlyMap<AccountId, Cents> }
export const balancesByAge = (f: Forecast, plan: RetirementPlan, accounts: ReadonlyArray<Account>): ReadonlyArray<AtAge> => {
  const now = ageOn(plan.birth, f.today)
  return Array.from({ length: lastAge(plan, f.today) - now + 1 }, (_, i) => {
    const age = now + i, day = Days.latest(birthday(plan.birth, age), f.today)
    return { age, day, balances: new Map(accounts.map((a) => [a.id, inTodaysDollars(plan, balanceOn(f, a.id, day), f.today, day)])) }
  })
}

/** What everything is worth on a day, less what's owed. */
export interface Worth { readonly day: Day; readonly cash: Cents; readonly invested: Cents; readonly assets: Cents; readonly owed: Cents; readonly net: Cents }

const owes: ReadonlySet<Account["kind"]> = new Set(["creditCard", "loan", "mortgage"])
/** Month by month, for the next years. */
export const worthAhead = (f: Forecast, plan: RetirementPlan, accounts: ReadonlyArray<Account>, years: number): ReadonlyArray<Worth> => {
  const [cash, invested, assets, debts] = [accounts.filter(isCash), accounts.filter((a) => a.kind === "investment"), accounts.filter((a) => a.kind === "asset"), accounts.filter((a) => owes.has(a.kind))]
  return Array.from({ length: years * 12 + 1 }, (_, n) => Days.addMonths(f.today, n)).filter((day) => day <= f.through).map((day): Worth => {
    const sum = (all: ReadonlyArray<Account>): Cents => Money.sum(all.map((a) => inTodaysDollars(plan, balanceOn(f, a.id, day), f.today, day)))
    const parts = { cash: sum(cash), invested: sum(invested), assets: sum(assets), owed: Money.negate(sum(debts)) }
    return { day, ...parts, net: Money.subtract(Money.sum([parts.cash, parts.invested, parts.assets]), parts.owed) }
  })
}
