import { Result } from "effect"
import { type BudgetMonth, lastDayOf, monthOf, monthsBetween, movedInto, nextMonth, plannedIn, planRows } from "../../contexts/budgeting/index.ts"
import type { Forecast } from "../../contexts/forecast/index.ts"
import { change, type Household, type HouseholdCommand } from "../../contexts/household/index.ts"
import type { Account } from "../../contexts/ledger/index.ts"
import { type AccountId, type CategoryId, type Cents, type Day, Days, Money, type PartId } from "../../shared-kernel/index.ts"
import { householdForecast, outlook } from "../household-forecast.ts"
import { budgetFor, replacedNow } from "./budget.ts"
import { spendingAccount } from "./following.ts"

/*
 * Whether the day-to-day plans fit the money there will be: the lowest an account goes, against its alert, and what would keep it
 * above. Anything offered is tried first, so it does what it says.
 */

export interface LowestDay {
  readonly day: Day
  readonly balance: Cents
}

export type Fit =
  | { readonly kind: "fits" }
  /** The forecast spends the estimates, not a budget. */
  | { readonly kind: "noPlan" }
  /** It goes under with nothing more spent day to day: bills or transfers do it. */
  | { readonly kind: "notFromSpending" }
  /** It's how fast it's being spent. */
  | { readonly kind: "atPace" }
  /** What the plans don't cover of the estimate does it. What comes off a plan is still counted then. */
  | { readonly kind: "notPlannedYet" }
  /** Planning this much less this month keeps it above. */
  | { readonly kind: "tooMuch"; readonly by: Cents }

export interface FitCheck {
  readonly fit: Fit
  readonly account: Account
  readonly low: LowestDay
  readonly floor: Cents
  readonly hasAlert: boolean
}

const balancesFrom = (f: Forecast, account: AccountId, from: Day, through: Day): ReadonlyArray<LowestDay> =>
  (f.daily.get(account) ?? []).map((balance, i) => ({ day: Days.addDays(f.today, i), balance })).filter((p) => p.day >= from && p.day <= through)
const lowestOf = (days: ReadonlyArray<LowestDay>): LowestDay | undefined => days.reduce<LowestDay | undefined>((so, p) => (so === undefined || p.balance < so.balance ? p : so), undefined)

/** Where the budget's spending leaves from, also while the forecast doesn't follow it yet. */
export const spendsFrom = (h: Household, today: Day): Account | undefined => {
  const { dayToDay } = outlook(h, today)
  return h.ledger.accounts.find((a) => a.id === dayToDay?.account) ?? spendingAccount(h, replacedNow(h, today))
}

// ── Planning less ───────────────────────────────────────────────────────────────────────────────────────────────────

export interface Cut {
  readonly category: CategoryId
  readonly name: string
  readonly amount: Cents
}

const aDollar = 100

/**
 * What comes off each plan to plan some less for a month alone, in proportion to what can. That's what it has left, but only out of
 * the plan itself: what covering moved in stays. In whole dollars, and never more than was asked.
 */
export const cutsFor = (h: Household, b: BudgetMonth, less: Cents): ReadonlyArray<Cut> => {
  const open = planRows(b).flatMap((r) => {
    const { id, name } = r.node.category, own = Money.subtract(plannedIn(h.budget, id, b.month), movedInto(h.budget, { kind: "plan", category: id }, b.month)), most = Math.min(r.left, own)
    return r.planned > 0 && most > 0 ? [{ category: id, name, most }] : []
  })
  const all = open.reduce((n, o) => n + o.most, 0)
  if (less <= 0 || all === 0) return []
  return open.reduce<{ readonly given: number; readonly cuts: ReadonlyArray<Cut> }>(({ cuts, given }, { category, most, name }, i) => {
    const share = i === open.length - 1 ? less - given : Math.ceil(Math.trunc(less * most / all) / aDollar) * aDollar
    const amount = Money.cents(Math.min(share, most, less - given))
    return amount <= 0 ? { cuts, given } : { given: given + amount, cuts: [...cuts, { category, name, amount }] }
  }, { given: 0, cuts: [] }).cuts
}

/** A plan for one month alone writes nothing in the book. */
const nothingWritten = { action: "" as PartId, ids: [] }
export const planningLess = (h: Household, month: Day, cuts: ReadonlyArray<Cut>): HouseholdCommand => ({
  domain: "together",
  commands: cuts.map(({ amount, category }): HouseholdCommand => ({
    domain: "budgeting", command: { kind: "setPlan", category, amount: Money.subtract(plannedIn(h.budget, category, month), amount), month, onlyThisMonth: true, ...nothingWritten }
  }))
})

// ── Whether it fits ─────────────────────────────────────────────────────────────────────────────────────────────────

const ten = 1000

/** An account's lowest day from today through another, and what takes it under. */
export const fitOf = (h: Household, account: Account, through: Day, today: Day): FitCheck | undefined => {
  const f = outlook(h, today), now = balancesFrom(f, account.id, today, through), low = lowestOf(now), floor = account.lowBalanceAlert ?? Money.zero, spending = f.dayToDay
  if (!low) return undefined
  const checked = (fit: Fit): FitCheck => ({ fit, account, low, floor, hasAlert: account.lowBalanceAlert !== undefined })
  if (low.balance >= floor) return checked({ kind: "fits" })
  if (!spending) return checked({ kind: "noPlan" })
  // A month's plans are spent less what's still due in it, so these go to the end of one as well, whatever day is looked at.
  const wholeMonths = lastDayOf(through)
  // The same with nothing more spent day to day this month. If that goes under too, bills do it.
  const without = balancesFrom(householdForecast(h, today, { through: wholeMonths, withoutThisMonthsPlans: true }), account.id, today, through)
  if (without.some((p) => p.balance < floor)) return checked({ kind: "notFromSpending" })
  if (spending.paceExtra > 0) return checked({ kind: "atPace" })
  if (spending.notPlannedNow > 0) return checked({ kind: "notPlannedYet" })
  const left = spending.leftOfPlans
  if (left <= 0) return checked({ kind: "notFromSpending" })
  // Planning less takes each day part of the way there, so what's needed lifts the worst one to the floor.
  const need = Math.max(...now.flatMap((p, i) => (p.balance < floor ? [Math.ceil((floor - p.balance) * left / (without[i]!.balance - p.balance))] : [])))
  const b = budgetFor(h, today)(today)
  for (const less of new Set([Math.min(Math.ceil(need / ten) * ten, left), left])) {
    const cuts = cutsFor(h, b, Money.cents(less)), after = Result.getOrUndefined(change(h, planningLess(h, b.month, cuts)))
    if (!after) continue
    // It can leave the pace to count instead, so only one that keeps the account above is offered, for what really comes off.
    const then = householdForecast(after, today, { through: wholeMonths })
    if (balancesFrom(then, account.id, today, through).every((p) => p.balance >= floor)) return checked({ kind: "tooMuch", by: Money.sum(cuts.map((c) => c.amount)) })
    if ((then.dayToDay?.paceExtra ?? 0) > 0) return checked({ kind: "atPace" })
    if ((then.dayToDay?.notPlannedNow ?? 0) > 0) return checked({ kind: "notPlannedYet" })
  }
  return checked({ kind: "notFromSpending" })
}

// ── What a plan does ────────────────────────────────────────────────────────────────────────────────────────────────

export interface PlanEffect {
  readonly before: LowestDay
  readonly after: LowestDay
  /** The last day looked at, and the balance then. */
  readonly by: Day
  readonly ends: { readonly before: Cents; readonly after: Cents }
}

/** What a plan that's being typed does to an account by the end of the month after: a card is only paid off then. Undefined when nothing. */
export const effectOf = (h: Household, command: HouseholdCommand, account: AccountId, month: Day, today: Day): PlanEffect | undefined => {
  const from = Days.latest(today, monthOf(month)), by = lastDayOf(nextMonth(month)), changed = Result.getOrUndefined(change(h, command))
  if (!changed || from > by || monthsBetween(today, month) < 0) return undefined
  const was = balancesFrom(outlook(h, today), account, from, by), is = balancesFrom(householdForecast(changed, today, { through: by }), account, from, by), before = lowestOf(was), after = lowestOf(is)
  if (!before || !after) return undefined
  const ends = { before: was.at(-1)!.balance, after: is.at(-1)!.balance }
  return before.day === after.day && before.balance === after.balance && ends.before === ends.after ? undefined : { before, after, by, ends }
}
