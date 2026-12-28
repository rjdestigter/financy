import {
  type AtAge, balanceAt, balancesByAge, type Forecast, type Lasting, lasting, type PlanBar, planBars, type PlanGap, planGaps, type PlanYear, planYears, type Question,
  type River, riverOf, type SaleOutcome, saleOutcome, type Worth, worthAhead
} from "../../contexts/forecast/index.ts"
import { type Household, paidByJobs } from "../../contexts/household/index.ts"
import { rateFor, type RateScenario } from "../../contexts/ledger/index.ts"
import { ageOn, everydayAccountOf, retireDay, type RetirementPlan, savedForRetirement } from "../../contexts/retirement/index.ts"
import { type AccountId, type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { planAhead } from "./plan-ahead.ts"
import { planForecast, questionIn } from "./playing.ts"

/*
 * Everything the Plan screen shows of a household's plan with one set of returns. It takes a whole forecast to work out, so
 * it's plain data that can be made elsewhere and sent here.
 */

/** Money a scheduled item puts into what's saved for retirement, or takes out, until work stops. */
export interface SavingFlow {
  readonly item: ScheduledItemId | undefined
  readonly name: string
  readonly account: AccountId
  readonly other: AccountId | undefined
  /** Below zero when it comes out. */
  readonly each: Cents
  readonly total: Cents
  readonly times: number
  readonly first: Day
  readonly last: Day
}

/** What an account saved for retirement comes to by the day work stops. */
export interface SavedAccount {
  readonly account: AccountId
  /** As a share a year. */
  readonly rate: number
  readonly now: Cents
  readonly goingIn: Cents
  readonly takenOut: Cents
  readonly growth: Cents
  readonly then: Cents
  readonly thenInTodays: Cents
}

/** What goes into an account saved for retirement over the next 12 months, less what comes out, and what it grows by. */
export interface YearAhead {
  readonly account: AccountId
  readonly goesIn: Cents
  /** As a share a year. Missing when none is set. */
  readonly rate: number | undefined
}

export interface PlanView extends Lasting {
  readonly scenario: RateScenario
  readonly runsOutAt?: number
  /** At the start of the last year planned to. */
  readonly leftAtEnd: Cents
  readonly years: ReadonlyArray<PlanYear>
  readonly sale: SaleOutcome | undefined
  readonly bars: ReadonlyArray<PlanBar>
  /** In accounts other than the everyday one, whose own come up as questions. */
  readonly gaps: ReadonlyArray<PlanGap>
  readonly question: Question | undefined
  readonly river: River
  /** What each transfer moves in the months it moves something. */
  readonly moved: ReadonlyMap<ScheduledItemId, Cents>
  readonly byAge: ReadonlyArray<AtAge>
  readonly worth: ReadonlyArray<Worth>
  readonly flows: ReadonlyArray<SavingFlow>
  /** None once work has stopped. */
  readonly saved: ReadonlyArray<SavedAccount>
  /** Also once work has stopped. */
  readonly yearAhead: ReadonlyArray<YearAhead>
}

/** Everyday money and savings together, as a year starts. */
export const allMoney = ({ everyday, saved }: Pick<PlanYear, "everyday" | "saved">): Cents => Money.add(everyday, saved)
/** The furthest ahead net worth is looked at month by month. */
export const mostYearsOfWorth = 20

const inTodays = (plan: RetirementPlan, today: Day, amount: number, day: Day): number => amount / Days.growth(1 + plan.inflation, today, day)

const movedAMonth = (f: Forecast, plan: RetirementPlan): ReadonlyMap<ScheduledItemId, Cents> => {
  const moves = f.items.flatMap((i) => (i.isTransfer && i.source.kind === "scheduled" ? [{ item: i.source.item, month: Days.monthYear(i.day), amount: inTodays(plan, f.today, Math.abs(i.amount), i.day) }] : []))
  return new Map([...Map.groupBy(moves, (m) => m.item)].map(([id, all]) => [id, Money.cents(Math.trunc(all.reduce((n, m) => n + m.amount, 0) / new Set(all.map((m) => m.month)).size))]))
}

const flowsUntilWorkStops = (f: Forecast, h: Household, plan: RetirementPlan): ReadonlyArray<SavingFlow> => {
  const saved = new Set(savedForRetirement(plan, h.ledger.accounts).map((a) => a.id)), stop = retireDay(plan)
  const flows = f.items.flatMap((i) => {
    const isInto = i.to !== undefined && saved.has(i.to), isOut = saved.has(i.account), { kind } = i.source
    if (isInto === isOut || i.day >= stop || kind === "growth" || kind === "taxHeldBack" || kind === "minimum") return []
    const item = i.source.kind === "scheduled" ? i.source.item : undefined
    return [{ key: item ?? `${i.name}|${isInto ? i.to : i.account}`, day: i.day, name: i.name, item, account: isInto ? i.to! : i.account, other: isInto ? i.account : i.to, amount: isInto ? Money.negate(i.amount) : i.amount }]
  })
  return [...Map.groupBy(flows, (x) => x.key).values()].map((all): SavingFlow => {
    const [first] = all as [typeof all[number], ...typeof all]
    return { item: first.item, name: first.name, account: first.account, other: first.other, each: first.amount, total: Money.sum(all.map((x) => x.amount)), times: all.length, first: first.day, last: all.at(-1)!.day }
  }).toSorted((a, b) => a.first - b.first)
}

/** Moves between two of them are neither in nor out. What the plan takes by itself, such as tax held back, is out. */
const savedUntilWorkStops = (f: Forecast, h: Household, plan: RetirementPlan, scenario: RateScenario): ReadonlyArray<SavedAccount> => {
  const all = savedForRetirement(plan, h.ledger.accounts), saved = new Set(all.map((a) => a.id)), stop = retireDay(plan)
  if (stop <= f.today) return []
  const items = f.items.filter((i) => i.day < stop && !(saved.has(i.account) && i.to !== undefined && saved.has(i.to))), held = (id: AccountId, day: Day) => Money.cents(Math.max(0, balanceAt(f, id, day) ?? 0))
  return all.map((a) => {
    const changes = items.flatMap((i) => (i.account === a.id ? [{ grows: i.source.kind === "growth", amount: i.amount }] : i.to === a.id ? [{ grows: false, amount: Money.negate(i.amount) }] : []))
    const sum = (is: (c: typeof changes[number]) => boolean) => Money.sum(changes.filter(is).map((c) => c.amount)), then = held(a.id, stop)
    return {
      account: a.id, rate: rateFor(a, scenario) ?? 0, now: held(a.id, f.today), goingIn: sum((c) => !c.grows && c.amount > 0), takenOut: Money.negate(sum((c) => !c.grows && c.amount < 0)),
      growth: sum((c) => c.grows), then, thenInTodays: Money.cents(Math.trunc(inTodays(plan, f.today, then, stop)))
    }
  })
}

const yearAheadOf = (f: Forecast, h: Household, plan: RetirementPlan, scenario: RateScenario): ReadonlyArray<YearAhead> => {
  const end = Days.addMonths(f.today, 12), items = f.items.filter((i) => i.day < end && i.source.kind !== "growth")
  return savedForRetirement(plan, h.ledger.accounts).map((a) => ({
    // The forecast doesn't let savings shrink by themselves.
    account: a.id, rate: ((rate) => (rate === undefined ? undefined : Math.max(rate, 0)))(rateFor(a, scenario)),
    goesIn: Money.sum(items.flatMap((i) => [...(i.account === a.id ? [i.amount] : []), ...(i.to === a.id ? [Money.negate(i.amount)] : [])]))
  }))
}

/** Undefined without a plan. */
export const planView = (h: Household, today: Day, scenario: RateScenario): PlanView | undefined => {
  const ahead = planAhead(h, today), f = ahead && planForecast(h, today, scenario)
  if (!ahead || !f) return undefined
  const { plan } = ahead, { accounts } = h.ledger, everyday = everydayAccountOf(plan, accounts)?.id, years = planYears(f, ahead, accounts), last = years.at(-1), lasts = lasting(f, plan)
  return {
    ...lasts, scenario, years,
    ...(lasts.runsOut === undefined ? {} : { runsOutAt: ageOn(plan.birth, lasts.runsOut) }),
    leftAtEnd: last ? allMoney(last) : Money.zero,
    sale: saleOutcome(f, ahead),
    bars: planBars({ forecast: f, ahead, items: h.scheduling.items, ledger: h.ledger, mortgage: h.mortgage, paidByJobs: paidByJobs(h) }),
    gaps: planGaps(f, plan, accounts).filter((g) => g.account.id !== everyday),
    question: questionIn(h, f),
    river: riverOf(f, plan, accounts),
    moved: movedAMonth(f, plan),
    byAge: balancesByAge(f, plan, accounts),
    worth: worthAhead(f, plan, accounts, mostYearsOfWorth),
    flows: flowsUntilWorkStops(f, h, plan),
    saved: savedUntilWorkStops(f, h, plan, scenario),
    yearAhead: yearAheadOf(f, h, plan, scenario)
  }
}
