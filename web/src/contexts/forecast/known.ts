import { type AccountId, type CategoryId, type Cents, type Day, Money } from "../../shared-kernel/index.ts"
import type { Account, RateScenario } from "../ledger/index.ts"
import type { ScheduledItem } from "../scheduling/index.ts"
import type { ForecastItem } from "./item.ts"
import { isTaxed, type Limits, net, noLimits, type Taken } from "./money-out.ts"
import type { PlanAhead, proceedsOf, SaleAhead } from "./plan-ahead.ts"
import { type AccountYear, limitsOf, withTaken } from "./year-limits.ts"
import { type Incomes, ofWithdrawal, type TestIncome, withCounted } from "./years-income.ts"
import type { Person } from "../retirement/index.ts"

/* What a day of the forecast starts from, and what's known as it goes. */

export type Balances = ReadonlyMap<AccountId, Cents>

/** A transfer whose size is only known on its day, by the days it's due, with the nominal date it's due for. */
export interface OpenTransfer {
  readonly item: ScheduledItem
  readonly from: Account
  readonly to: Account
  readonly due: ReadonlyMap<Day, Day>
}

/** The retirement plan's part of what stays the same. */
export interface Retirement extends PlanAhead {
  /** The one sale, with what it brings at a price. */
  readonly sale?: (Pick<SaleAhead, "day" | "home"> & { readonly at: (price: Cents) => ReturnType<typeof proceedsOf> }) | undefined
  /** Accounts taxed as they're emptied, with the first year a minimum comes out of each, if any does. */
  readonly taxed: ReadonlyArray<{ readonly account: Account; readonly minimumFrom: number | undefined }>
  /** Your own withdrawals, by year and account, and what each item is counted on for, by its id. */
  readonly planned: ReadonlyMap<number, Balances>
  readonly announced: ReadonlyMap<string, Cents>
  /** The income GIS goes by until a whole year is in the forecast: next year's, as scheduled. */
  readonly firstTest: Readonly<Record<Person, TestIncome>>
  /** What could be spent before the money's gone. */
  readonly toSpend: ReadonlyArray<Account>
}

/** What stays the same from day to day. */
export interface Plan {
  readonly today: Day
  readonly through: Day
  readonly accounts: ReadonlyMap<AccountId, Account>
  /** What changes each balance on a day, whatever's in it. */
  readonly changes: ReadonlyMap<Day, Balances>
  /** What can only be settled on its day, in the forecast's order: it depends on what's there, or on what's owed. */
  readonly setAside: ReadonlyMap<Day, ReadonlyArray<ForecastItem>>
  readonly wholeTransfers: ReadonlyArray<OpenTransfer>
  /** They top up the everyday account, or take what's too much in it. Only a plan says how much that is. */
  readonly asNeeded: ReadonlyArray<OpenTransfer>
  readonly isSkippedOn: (item: ScheduledItem["id"], nominal: Day) => boolean
  /** Who pays a bill its own account can't. */
  readonly standIn: Account | undefined
  /** Accounts that grow, with what they grow by in a day. */
  readonly growing: ReadonlyArray<{ readonly account: Account; readonly daily: number }>
  readonly scenario: RateScenario
  readonly interestCategory: CategoryId | undefined
  readonly taxCategory: CategoryId | undefined
  readonly retirement?: Retirement | undefined
}

/** What's known at some point in a day. */
export interface Known {
  readonly balances: Balances
  /** Interest and growth built up this month and not paid yet, in cents with decimals. */
  readonly building: ReadonlyMap<AccountId, number>
  /** The year so far of each account that's taxed as it's emptied. */
  readonly years: ReadonlyMap<AccountId, AccountYear>
  readonly incomes: Incomes
  /** Last year's tax, from January 1 until it's settled in April. */
  readonly taxDue: ForecastItem | undefined
  /** What this day's own workings made happen, and items settled on it. */
  readonly items: ReadonlyArray<ForecastItem>
  /** What a skipped transfer would have moved. */
  readonly skipped: ReadonlyArray<ForecastItem>
  /** Something that had to be paid couldn't be by anyone, or all there is to spend is gone. */
  readonly isShort: boolean
}

export type Step = (plan: Plan, day: Day, known: Known) => Known

export const held = (k: Known, a: Account): Cents => k.balances.get(a.id) ?? Money.zero
export const limitsFor = (k: Known, a: Account): Limits => {
  const year = k.years.get(a.id)
  return year ? limitsOf(year) : noLimits
}

/** `changes` on top of the balances. An account that isn't followed day by day (the mortgage) is left alone. */
export const changed = (balances: Balances, changes: Iterable<readonly [AccountId, Cents]>): Balances => {
  const after = new Map(balances)
  for (const [id, by] of changes) {
    const now = after.get(id)
    if (now !== undefined) after.set(id, Money.add(now, by))
  }
  return after
}
export const withItems = (k: Known, ...items: ReadonlyArray<ForecastItem | undefined>): Known => ({
  ...k, items: [...k.items, ...items.filter((i) => i !== undefined)]
})

/** The year of the account with a withdrawal in it, also one that came to nothing after it was counted on. */
export const yearsAfter = (k: Known, taken: Taken, from: Account, announced?: Cents): Known["years"] => {
  const year = k.years.get(from.id)
  return !year || !isTaxed(from) ? k.years : new Map(k.years).set(from.id, withTaken(year, taken, announced))
}

/** Money that left an account: out of its balance and its year, into where it goes, and onto its owner's return. */
export const moved = (plan: Plan, day: Day, k: Known, taken: Taken, from: Account, to: Account | undefined, announced?: Cents): Known => {
  const counted = plan.retirement && ofWithdrawal(plan.retirement.plan, taken, from, day)
  return {
    ...k,
    balances: changed(k.balances, [[from.id, Money.negate(taken.gross)], ...(to ? [[to.id, net(taken)] as const] : [])]),
    years: yearsAfter(k, taken, from, announced),
    incomes: counted ? withCounted(k.incomes, counted) : k.incomes
  }
}
