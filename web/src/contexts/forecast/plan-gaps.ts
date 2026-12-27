import { type AccountId, type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { Account } from "../ledger/index.ts"
import { endDay, everydayAccountOf, extraAccountOf, pricesOn, type RetirementPlan, topUpAccounts } from "../retirement/index.ts"
import { appNotes, asNeededTransfer, type ScheduledItem } from "../scheduling/index.ts"
import type { Forecast } from "./forecast.ts"
import { grossFor, isTaxed } from "./money-out.ts"

/*
 * Where the plan needs a transfer nobody scheduled. Nothing moves between accounts unless it's scheduled, so an account can
 * go short, or cash can pile up in the everyday one.
 */

/** A stretch of that. Its amounts are in dollars of today. */
export interface PlanGap {
  readonly kind: "short" | "piling"
  readonly account: Account
  /** The first month of it through the one it's deepest, or highest. A transfer over these months covers it. */
  readonly from: Day
  readonly to: Day
  /** A month, about. */
  readonly monthly: Cents
  /** The furthest it gets below zero, or above the comfortable amount. */
  readonly most: Cents
}

/** Where everything the plan does stops, as far as a forecast goes. That day itself doesn't count. */
export const planEnd = (f: Forecast, plan: RetirementPlan): Day => Days.earliest(endDay(plan, f.today), f.through)

/** The lowest an account gets in a month, in cents of today with decimals. */
interface MonthsLow { readonly first: Day; readonly low: number }

const monthsLows = (f: Forecast, plan: RetirementPlan, account: AccountId): ReadonlyArray<MonthsLow> => {
  const { today } = f, daily = f.daily.get(account) ?? [], end = planEnd(f, plan), { month, year } = Days.civil(today)
  const starts = (n: number): Day => Days.addMonths(Days.day(year, month, 1), n), last = Days.civil(end)
  return Array.from({ length: (last.year - year) * 12 + last.month - month + 1 }, (_, n): MonthsLow => {
    const first = starts(n), from = Days.latest(first, today), next = Days.earliest(starts(n + 1), end)
    return { first, low: daily.slice(from - today, next - today).reduce((low, balance, i) => Math.min(low, balance / pricesOn(plan, today, Days.addDays(from, i))), Infinity) }
  }).filter((m) => m.low !== Infinity)
}

/** Runs of months in a row that something is so of. */
const runs = (months: ReadonlyArray<MonthsLow>, is: (m: MonthsLow) => boolean): ReadonlyArray<ReadonlyArray<MonthsLow>> =>
  months.flatMap((m, i) => {
    if (!is(m) || (i > 0 && is(months[i - 1]!))) return []
    const length = months.slice(i).findIndex((next) => !is(next))
    return [months.slice(i, length < 0 ? undefined : i + length)]
  })

const monthsEnd = (first: Day): Day => Days.addDays(Days.addMonths(first, 1), -1)
const step = 5_000, hundred = 10_000

const shortIn = (f: Forecast, plan: RetirementPlan, account: Account): ReadonlyArray<PlanGap> =>
  runs(monthsLows(f, plan, account.id), (m) => m.low < 0).flatMap((run) => {
    const deep = run.reduce((at, m, i) => (m.low < run[at]!.low ? i : at), 0), most = -run[deep]!.low
    // The most any month needs, with what's short up to it spread evenly from the first.
    const need = Math.max(...run.slice(0, deep + 1).map((m, i) => -m.low / (i + 1)))
    return most < hundred ? [] : [{
      kind: "short" as const, account, from: Days.latest(run[0]!.first, f.today), to: monthsEnd(run[deep]!.first),
      monthly: Money.cents(Math.ceil(need / step) * step), most: Money.cents(Math.trunc(most))
    }]
  })

/** Half a year or more with far more in it than twice what's comfortable. */
const pilingIn = (f: Forecast, plan: RetirementPlan, account: Account): ReadonlyArray<PlanGap> => {
  const cushion = plan.moves?.cushion ?? 0
  return runs(monthsLows(f, plan, account.id), (m) => m.low > cushion * 2 + 1_000_000).flatMap((run) => {
    const peak = run.reduce((at, m, i) => (m.low > run[at]!.low ? i : at), 0), most = run[peak]!.low - cushion
    const monthly = Math.floor(most / (peak + 1) / step) * step
    return run.length < 6 || monthly < hundred ? [] : [{
      kind: "piling" as const, account, from: Days.latest(run[0]!.first, f.today), to: monthsEnd(run[peak]!.first), monthly: Money.cents(monthly), most: Money.cents(Math.trunc(most))
    }]
  })
}

const goesShort: ReadonlySet<Account["kind"]> = new Set(["chequing", "savings", "cash", "investment"])
/** By when they start. The forecast has to run to the plan's end. */
export const planGaps = (f: Forecast, plan: RetirementPlan, accounts: ReadonlyArray<Account>): ReadonlyArray<PlanGap> => {
  const everyday = everydayAccountOf(plan, accounts)?.id
  return accounts.filter((a) => goesShort.has(a.kind)).flatMap((a) => [...shortIn(f, plan, a), ...(a.id === everyday ? pilingIn(f, plan, a) : [])])
    .toSorted((a, b) => a.from - b.from || (a.account.name < b.account.name ? -1 : a.account.name > b.account.name ? 1 : 0))
}

/** Where extra could go, the plan's own choice first. */
export const extraCouldGoTo = (plan: RetirementPlan, accounts: ReadonlyArray<Account>): ReadonlyArray<Account> => {
  const chosen = extraAccountOf(plan, accounts), everyday = everydayAccountOf(plan, accounts)?.id
  return [...(chosen ? [chosen] : []), ...accounts.filter((a) => (a.kind === "savings" || a.kind === "investment") && a.id !== chosen?.id && a.id !== everyday)]
}

/** The accounts a stretch's transfer could come from, or go to when cash piles up: the likeliest first. */
export const accountsFor = ({ account, kind }: PlanGap, plan: RetirementPlan, accounts: ReadonlyArray<Account>): ReadonlyArray<Account> => {
  const everyday = everydayAccountOf(plan, accounts)
  return kind === "piling" ? extraCouldGoTo(plan, accounts)
    : [...topUpAccounts(plan, accounts).filter((a) => a.id !== account.id), ...(everyday && everyday.id !== account.id ? [everyday] : [])]
}

/**
 * A monthly transfer over a stretch's months that covers it. Into or out of the everyday account it moves what's needed, so
 * covering one stretch can't open another. Between two others it's an amount, with the tax that's kept from it on top.
 */
export const draftedTransfer = (gap: PlanGap, other: Account, { everyday, id, today }: { readonly everyday: AccountId | undefined; readonly id: ScheduledItemId; readonly today: Day }): ScheduledItem => {
  const isShort = gap.kind === "short", [from, to] = isShort ? [other, gap.account] : [gap.account, other]
  const drafted = asNeededTransfer({ id, from, to, start: Days.latest(gap.from, today), end: gap.to, detail: isShort ? appNotes.shortStretch : appNotes.pilingUp })
  if (from.id === everyday || to.id === everyday) return drafted
  const { sizing: _, ...fixed } = drafted
  const amount = isShort && isTaxed(other) ? Money.cents(Math.ceil(grossFor(gap.monthly) / step) * step) : gap.monthly
  return { ...fixed, amount: { kind: "fixed", amount }, rises: { from: today } }
}
