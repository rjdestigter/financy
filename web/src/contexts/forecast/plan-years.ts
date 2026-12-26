import { type AccountId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { type Account, isCash } from "../ledger/index.ts"
import {
  ageOn, birthday, birthOf, inTodaysDollars, lastAge, type Person, returnsOf, returnsOfAccount, type ReturnYear, rulesOf, savedForRetirement, topUpAccounts, yearsTax
} from "../retirement/index.ts"
import type { Forecast } from "./forecast.ts"
import type { ForecastItem } from "./item.ts"
import { isTaxed, wayOut } from "./money-out.ts"
import type { PlanAhead } from "./plan-ahead.ts"
import { incomeShare, isPensionFrom } from "./years-income.ts"

/* The plan's years, read from the forecast: what comes in, what goes out, and what's left. All in dollars of today. */

/** What a year's items come to. */
interface Totals {
  /** Pay and other scheduled income, before anything comes off. */
  readonly work: Cents
  readonly cpp: Cents
  readonly oas: Cents
  readonly pensions: Cents
  /** GIS and what a province adds. */
  readonly supplements: Cents
  /** Out of savings, before tax. */
  readonly savings: Cents
  /** Into savings, from everyday money. */
  readonly putAway: Cents
  /** What goes out to live on: expenses, payments on the mortgage and loans, and rent. */
  readonly spending: Cents
  readonly rent: Cents
}

/** One year of age. */
export interface PlanYear extends Totals {
  readonly age: number
  /** The calendar year of that birthday. */
  readonly year: number
  /** What's saved as the year starts, and what's in the everyday accounts, less what's owed on cards. */
  readonly saved: Cents
  readonly everyday: Cents
  readonly tax: Cents
  /** What came out of each account, before tax. */
  readonly taken: ReadonlyMap<AccountId, Cents>
}

type OnReturn = Partial<Pick<ReturnYear, "income" | "oas" | "pension" | "settled">>
/** What one item adds to its year. `returns` are in cents, with decimals. */
interface Adds {
  readonly totals: Partial<Totals>
  readonly taken?: readonly [AccountId, Cents]
  readonly returns?: ReadonlyArray<readonly [Person, OnReturn]>
}
const nothing: Adds = { totals: {} }

/** The accounts a plan's figures are about. */
interface Its {
  readonly ahead: PlanAhead
  readonly today: Day
  readonly accounts: ReadonlyMap<AccountId, Account>
  /** Everything that isn't everyday money: what's saved for retirement, and what the everyday account can be topped up from. */
  readonly saved: ReadonlySet<AccountId>
  /** Tax kept back, by the item it was kept from. */
  readonly heldFrom: ReadonlyMap<string, Cents>
}

const onReturns = (returns: ReturnType<typeof returnsOf>, amount: number, as: (part: number) => OnReturn): NonNullable<Adds["returns"]> =>
  returns.map(({ share, who }) => [who, as(amount * share)])

/** What left an account of savings, with the tax kept from it. */
const withdrawal = (its: Its, item: ForecastItem, from: Account, isSpent: boolean): Adds => {
  const { plan } = its.ahead, gross = inTodaysDollars(plan, Money.subtract(its.heldFrom.get(item.id) ?? Money.zero, item.amount), its.today, item.day)
  const isPension = isPensionFrom(plan, from, item.day)
  return {
    totals: isSpent ? { savings: gross } : {}, ...(isSpent ? { taken: [from.id, gross] as const } : {}),
    returns: onReturns(returnsOfAccount(plan, from), gross, (part) => ({ income: part * incomeShare(from), ...(isPension ? { pension: part } : {}) }))
  }
}

/** What a transfer or a payment of your own takes out of savings. Into other savings, only the tax on it counts. */
const ownWithdrawal = (its: Its, item: ForecastItem): Adds => {
  const from = its.accounts.get(item.account), to = item.to === undefined ? undefined : its.accounts.get(item.to)
  if (item.amount >= 0 || !from || !its.saved.has(from.id) || wayOut(from, to) !== "withdrawal") return nothing
  const staysSaved = to !== undefined && its.saved.has(to.id)
  return staysSaved && !isTaxed(from) ? nothing : withdrawal(its, item, from, !staysSaved)
}

const spending = (real: Cents): Adds => ({ totals: { spending: Money.negate(real) } })

const scheduled = (its: Its, item: ForecastItem, real: Cents): ReadonlyArray<Adds> => {
  const { accounts, ahead, saved, today } = its, from = accounts.get(item.account), to = item.to === undefined ? undefined : accounts.get(item.to)
  const work = ahead.workIncome(item), isPutAway = item.isTransfer && item.amount < 0 && from !== undefined && isCash(from) && !saved.has(from.id) && to !== undefined && saved.has(to.id)
  const gross = work && inTodaysDollars(ahead.plan, work.amount, today, item.day)
  return [
    ownWithdrawal(its, item),
    isPutAway ? { totals: { putAway: Money.negate(real) } } : nothing,
    item.amount < 0 && (!item.isTransfer || to?.kind === "loan") ? spending(real) : nothing,
    work && gross !== undefined
      ? { totals: { work: gross }, returns: onReturns(returnsOf(its.ahead.plan, work.owner), gross, (part) => (work.isTaxedAlready ? { income: part, settled: part } : { income: part })) } : nothing
  ]
}

/** What an item adds, by what it is. */
const addsOf = (its: Its, item: ForecastItem): ReadonlyArray<Adds> => {
  const { source } = item, real = inTodaysDollars(its.ahead.plan, item.amount, its.today, item.day)
  switch (source.kind) {
    case "cpp": return [{ totals: { cpp: real }, returns: [[source.who, { income: real }]] }]
    case "oas": return [{ totals: { oas: real }, returns: [[source.who, { income: real, oas: real }]] }]
    case "planIncome": return [{ totals: { pensions: real }, returns: source.isTaxable ? [[source.who, { income: real, ...(source.isPension ? { pension: real } : {}) }]] : [] }]
    case "gis": case "supplement": return [{ totals: { supplements: real } }]
    case "rent": return [{ totals: { rent: Money.negate(real), spending: Money.negate(real) } }]
    case "minimum": {
      const from = its.accounts.get(item.account)
      return from ? [withdrawal(its, item, from, true)] : []
    }
    case "scheduled": return scheduled(its, item, real)
    case "mortgagePayment": case "mortgageExtra": case "budget": return [ownWithdrawal(its, item), spending(real)]
    case "cardPayment": return [ownWithdrawal(its, item)]
    default: return []
  }
}

const keys = ["work", "cpp", "oas", "pensions", "supplements", "savings", "putAway", "spending", "rent"] as const satisfies ReadonlyArray<keyof Totals>
const sumOf = <K extends string>(names: ReadonlyArray<K>, all: ReadonlyArray<Partial<Record<K, number>>>): Record<K, number> =>
  Object.fromEntries(names.map((k) => [k, all.reduce((sum, x) => sum + (x[k] ?? 0), 0)])) as Record<K, number>

const takenIn = (adds: ReadonlyArray<Adds>): ReadonlyMap<AccountId, Cents> =>
  new Map([...Map.groupBy(adds.flatMap((a) => (a.taken ? [a.taken] : [])), ([id]) => id)].map(([id, all]) => [id, Money.sum(all.map(([, c]) => c))]))

/** Over a year money can both go where extra goes and come out of it, in a lumpy month either way. Only the difference counts. */
const withoutRoundTrips = (totals: Totals, taken: ReadonlyMap<AccountId, Cents>, extra: AccountId | undefined): Pick<PlanYear, "putAway" | "savings" | "taken"> => {
  const { putAway, savings } = totals, out = extra === undefined ? undefined : taken.get(extra), both = Money.cents(Math.min(out ?? 0, putAway))
  return extra === undefined || out === undefined || both <= 0 ? { putAway, savings, taken }
    : { putAway: Money.subtract(putAway, both), savings: Money.subtract(savings, both), taken: new Map(taken).set(extra, Money.subtract(out, both)) }
}

/** Every year of age from today's through the last one planned to. The forecast has to run to the plan's end. */
export const planYears = (f: Forecast, ahead: PlanAhead, accounts: ReadonlyArray<Account>): ReadonlyArray<PlanYear> => {
  const { plan } = ahead, { today } = f, age = ageOn(plan.birth, today)
  const saved = new Set([...savedForRetirement(plan, accounts), ...topUpAccounts(plan, accounts)].map((a) => a.id))
  const its: Its = {
    ahead, today, saved, accounts: new Map(accounts.map((a) => [a.id, a])),
    heldFrom: new Map(f.items.flatMap((i) => (i.source.kind === "taxHeldBack" ? [[i.source.from, Money.negate(i.amount)] as const] : [])))
  }
  const byAge = Map.groupBy(f.items, (i) => ageOn(plan.birth, i.day))
  const everyday = accounts.filter((a) => (isCash(a) || a.kind === "creditCard") && !saved.has(a.id))
  const balance = (id: AccountId, day: Day): Cents => f.daily.get(id)?.[Math.min(day, f.through) - today] ?? Money.zero
  return Array.from({ length: lastAge(plan, today) - age + 1 }, (_, i): PlanYear => {
    const years = age + i, starts = i === 0 ? today : birthday(plan.birth, years), { year } = Days.civil(birthday(plan.birth, years))
    const adds = (byAge.get(years) ?? []).flatMap((item) => addsOf(its, item)), totals = sumOf(keys, adds.map((a) => a.totals)) as Totals
    const onReturn = Map.groupBy(adds.flatMap((a) => a.returns ?? []), ([who]) => who), end = Days.day(year, 12, 31)
    const people = (plan.partner ? ["you", "partner"] as const : ["you"] as const).map((who): ReturnYear => {
      const { income, oas, pension, settled } = sumOf(["income", "pension", "oas", "settled"], (onReturn.get(who) ?? []).map(([, x]) => x))
      return { income: income / 100, pension: pension / 100, oas: oas / 100, settled: settled / 100, age: who === "you" ? years : ageOn(birthOf(plan, who), end) }
    })
    const { tax } = yearsTax(people, { taxOn: ahead.taxOn, oasPaidBackFrom: rulesOf(plan).oasClawbackFrom / 100, canSplit: plan.splitPension !== false })
    const inToday = (amount: number): Cents => inTodaysDollars(plan, Money.cents(amount), today, starts)
    return {
      ...totals, age: years, year, tax: Money.rounded(Math.max(0, tax) * 100),
      ...withoutRoundTrips(totals, takenIn(adds), ahead.extraInto?.id),
      saved: inToday([...saved].reduce((sum, id) => sum + Math.max(0, balance(id, starts)), 0)),
      everyday: inToday(everyday.reduce((sum, a) => sum + balance(a.id, starts), 0))
    }
  })
}
