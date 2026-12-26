import { type AccountId, type Cents, type Day, Days, Money, type PartId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { findAccount, type Ledger } from "../ledger/index.ts"
import { type Mortgage, paymentOn } from "../mortgage/index.ts"
import { ageOn, type Benefits, birthday, birthOf, inTodaysDollars, partnersOwn, type PlanIncome, pricesOn } from "../retirement/index.ts"
import { perMonth, type ScheduledItem, timesAYear } from "../scheduling/index.ts"
import type { Forecast } from "./forecast.ts"
import type { PlanAhead } from "./plan-ahead.ts"

/* The plan's timeline: everything that repeats as a bar over your ages, by its own dates, read from the forecast. */

// ── Selling the home ────────────────────────────────────────────────────────────────────────────────────────────────

/** What selling the home comes to, as forecast. */
export interface SaleOutcome {
  readonly day: Day
  readonly price: Cents
  readonly costs: Cents
  /** What was still owed on the mortgage. */
  readonly owed: Cents
  readonly proceeds: Cents
  readonly proceedsToday: Cents
  readonly into?: AccountId | undefined
}

export const saleOutcome = ({ items, today }: Forecast, { plan, proceedsInto }: PlanAhead): SaleOutcome | undefined => {
  const sold = items.find((i) => i.source.kind === "homeSold"), got = items.find((i) => i.source.kind === "homeProceeds"), { homeSale } = plan
  if (!sold || !homeSale) return undefined
  const price = Money.negate(sold.amount), costs = Money.rounded(price * homeSale.sellingCosts), proceeds = got?.amount ?? Money.zero
  return {
    day: sold.day, price, costs, proceeds, owed: Money.cents(Math.max(0, price - costs - proceeds)),
    proceedsToday: inTodaysDollars(plan, proceeds, today, sold.day), into: got?.account ?? proceedsInto?.id
  }
}

// ── The bars ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** What a bar stands for. A partner's own aren't moved here: they go by the partner's age. */
export type BarOf =
  | { readonly kind: "item"; readonly item: ScheduledItemId }
  | { readonly kind: "pension"; readonly income: PartId }
  | { readonly kind: "partners"; readonly what: "cpp" | "oas" | PartId }
  | { readonly kind: "cpp" | "oas" | "homeSale" | "mortgage" | "rent" }
export type BarEdge = "start" | "end"

/** The ages an end can be moved over. One past the last age planned to means no end. */
export interface AgeRange { readonly least: number; readonly most: number }

export interface PlanBar {
  readonly id: string
  readonly of: BarOf
  readonly name: string
  readonly isIncome: boolean
  readonly from: Day
  /** The last day. Missing: for the rest of the plan. */
  readonly to?: Day | undefined
  /** In dollars of today. For the home, what's left of its price. */
  readonly monthly: Cents
  /** Missing: that end isn't moved here. */
  readonly starts?: AgeRange | undefined
  readonly ends?: AgeRange | undefined
  /** Spending nobody gave an end, or said is for life. */
  readonly hasNoEnd?: true
  /** Why an end is where it is, or what the amount is. */
  readonly note?: string | undefined
}

export interface TimelineOf {
  readonly forecast: Forecast
  readonly ahead: PlanAhead
  readonly items: ReadonlyArray<ScheduledItem>
  readonly ledger: Ledger
  readonly mortgage: Mortgage | undefined
  /** What the jobs pay into. */
  readonly paidByJobs: ReadonlySet<ScheduledItemId>
}

const byName = (a: PlanBar, b: PlanBar): number => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0)
const lastMoment = Infinity as Day

/** When each scheduled item is in the forecast, and what its first year comes to a month in dollars of today. */
interface Shown { readonly first: Day; readonly last: Day; readonly monthly: Cents }
const shownIn = ({ items, today }: Forecast, { plan }: PlanAhead): ReadonlyMap<ScheduledItemId, Shown> => {
  const paid = items.flatMap((i) => (i.source.kind === "scheduled" ? [{ item: i.source.item, day: i.day, amount: Math.abs(i.amount) }] : []))
  return new Map([...Map.groupBy(paid, (p) => p.item)].map(([id, all]) => {
    const first = all[0]!.day, last = all.at(-1)!.day, a = Days.civil(first), b = Days.civil(last)
    const year = all.filter((p) => Days.daysBetween(first, p.day) < 365).reduce((n, p) => n + p.amount / pricesOn(plan, today, p.day), 0)
    return [id, { first, last, monthly: Money.rounded(year / Math.max(1, Math.min(12, (b.year - a.year) * 12 + b.month - a.month + 1))) }]
  }))
}

type ItemBar = (item: ScheduledItem) => PlanBar | undefined

/** An income or an expense by its own dates. */
const ownBar = ({ ahead: { plan }, forecast: { today } }: TimelineOf, shown: ReadonlyMap<ScheduledItemId, Shown>): ItemBar => {
  const age = (day: Day): number => ageOn(plan.birth, day), now = age(today), last = Math.max(plan.lifeExpectancy, now + 1)
  return ({ flow, id, isActive, name, schedule }) => {
    const its = shown.get(id), { end, start } = schedule
    const to = end.kind === "never" ? undefined : end.kind === "on" ? end.day : its?.last
    if (!isActive || !its || timesAYear(schedule) === undefined || (to !== undefined && to < today)) return undefined
    const from = Days.latest(start, today), endsAt = to === undefined ? last + 1 : age(Days.addDays(to, 1))
    return {
      id: `item|${id}`, of: { kind: "item", item: id }, name, isIncome: flow.kind === "income", from, to, monthly: its.monthly,
      ...(start > today ? { starts: { least: now + 1, most: Math.max(now + 1, endsAt - 1) } } : {}),
      ...(end.kind === "after" ? { note: "Ends after a set number of times" } : { ends: { least: Math.min(age(from) + 1, last + 1), most: last + 1 } })
    }
  }
}

const jobsAndIncome = ({ items, paidByJobs }: TimelineOf, barOf: ItemBar): ReadonlyArray<PlanBar> =>
  items.flatMap((i): ReadonlyArray<PlanBar> => {
    const bar = i.flow.kind === "income" ? barOf(i) : undefined
    return bar ? [paidByJobs.has(i.id) ? { ...bar, note: "Take-home pay" } : bar] : []
  }).toSorted((a, b) => a.from - b.from || byName(a, b))

/** Bills and everyday spending, and loans until they're paid off, by when they end. */
const spending = ({ ahead: { plan }, items, ledger }: TimelineOf, shown: ReadonlyMap<ScheduledItemId, Shown>, barOf: ItemBar, sold: Day | undefined): ReadonlyArray<PlanBar> => {
  const stops = new Set(sold === undefined ? [] : plan.homeSale?.stops)
  return items.flatMap((i): ReadonlyArray<PlanBar> => {
    const to = i.flow.kind === "transfer" && i.flow.to !== undefined ? findAccount(ledger, i.flow.to) : undefined, isLoan = to?.kind === "loan"
    const bar = i.flow.kind === "expense" || isLoan ? barOf(i) : undefined
    if (!bar) return []
    const { ends: _, starts: __, ...fixed } = bar
    if (isLoan) return [{ ...fixed, to: shown.get(i.id)?.last, note: "Until it's paid off" }]
    // It stops with the home, unless its own end comes first.
    if (sold !== undefined && stops.has(i.id) && (bar.to === undefined || bar.to >= sold)) {
      return [{ ...fixed, ...(bar.starts ? { starts: bar.starts } : {}), to: Days.addDays(sold, -1), note: "Until the home's sold" }]
    }
    return [i.schedule.end.kind === "never" && i.runsForLife !== true ? { ...bar, hasNoEnd: true } : bar]
  }).toSorted((a, b) => (a.to ?? lastMoment) - (b.to ?? lastMoment) || byName(a, b))
}

/** One person's pensions, CPP and OAS, each from the birthday it starts on or from today. */
const governmentAndPensions = ({ ahead: { plan }, forecast: { today } }: TimelineOf, { cpp, estimate, oas, pensions, who }: Benefits): ReadonlyArray<PlanBar> => {
  const its = who === "partner" ? plan.partner : plan, birth = birthOf(plan, who)
  if (!its) return []
  const isYours = who === "you", now = ageOn(birth, today), last = Math.max(plan.lifeExpectancy, now + 1)
  const named = (name: string): string => (isYours ? name : partnersOwn(plan, name))
  const starting = (age: number, yearly: (day: Day) => number): Pick<PlanBar, "from" | "isIncome" | "monthly"> => {
    const from = Days.latest(birthday(birth, age), today)
    return { isIncome: true, from, monthly: Money.rounded(yearly(from) * 100 / 12) }
  }
  const pension = ({ income, on }: { readonly income: PlanIncome; readonly on: (day: Day) => number }): ReadonlyArray<PlanBar> => {
    const to = income.toAge === undefined ? undefined : Days.addDays(birthday(birth, income.toAge + 1), -1)
    return income.annual <= 0 || (to !== undefined && to < today) ? [] : [{
      id: `${who}|${income.id}`, of: isYours ? { kind: "pension", income: income.id } : { kind: "partners", what: income.id }, name: named(income.name), to, ...starting(income.fromAge, on),
      ...(isYours && income.fromAge > now ? { starts: { least: now + 1, most: last } } : {}), ...(isYours ? { ends: { least: Math.max(income.fromAge, now) + 1, most: last + 1 } } : {})
    }]
  }
  const government = (kind: "cpp" | "oas", name: string, age: number, least: number, yearly: (day: Day) => number, note?: string): PlanBar => ({
    id: `${who}|${kind}`, of: isYours ? { kind } : { kind: "partners", what: kind }, name: named(name), note, ...starting(age, yearly),
    ...(isYours && age > now && now < 70 ? { starts: { least: Math.max(least, now + 1), most: 70 } } : {})
  })
  return [
    ...pensions.flatMap(pension),
    // A partner's CPP is only there once it's typed in.
    ...(isYours || (plan.partner?.cppAt65 ?? 0) > 0 ? [government("cpp", "CPP", its.cppStartAge, 60, cpp, estimate ? "Estimated from your pay" : undefined)] : []),
    government("oas", isYours ? "Old Age Security" : "OAS", its.oasStartAge, 65, oas)
  ]
}

const mortgageBar = ({ forecast: { payoff, today }, mortgage }: TimelineOf, sold: Day | undefined): ReadonlyArray<PlanBar> => {
  if (!mortgage || !payoff) return []
  const paidOff = payoff.payoffDay, before = sold === undefined ? undefined : Days.addDays(sold, -1)
  const to = paidOff !== undefined && before !== undefined ? Days.earliest(paidOff, before) : paidOff ?? before
  return to !== undefined && to < today ? [] : [{
    id: "mortgage", of: { kind: "mortgage" }, name: "Mortgage", isIncome: false, from: today, to, monthly: perMonth(mortgage.paymentSchedule, paymentOn(mortgage, today)?.amount ?? Money.zero),
    note: to === undefined ? undefined : to === paidOff ? "Until it's paid off" : "Until the home's sold"
  }]
}

/** What comes in first, then what goes out. Transfers aren't here: they're the plan's own moves. */
export const planBars = (of: TimelineOf): ReadonlyArray<PlanBar> => {
  const { ahead, forecast } = of, { plan } = ahead, { today } = forecast, shown = shownIn(forecast, ahead), barOf = ownBar(of, shown), sale = saleOutcome(forecast, ahead)
  const now = ageOn(plan.birth, today), rent = plan.homeSale?.rentMonthly ?? Money.zero
  return [
    ...jobsAndIncome(of, barOf),
    ...ahead.benefits.flatMap((b) => governmentAndPensions(of, b)),
    ...(sale ? [{
      id: "homeSale", of: { kind: "homeSale" as const }, name: "Home sold", isIncome: true, from: sale.day, to: sale.day, monthly: sale.proceedsToday,
      starts: { least: now + 1, most: Math.max(plan.lifeExpectancy, now + 1) }, note: `What's left after costs${sale.owed > 0 ? " and the mortgage" : ""}`
    }] : []),
    ...spending(of, shown, barOf, sale?.day),
    ...mortgageBar(of, sale?.day),
    ...(sale && rent > 0 ? [{ id: "rent", of: { kind: "rent" as const }, name: "Rent", isIncome: false, from: sale.day, monthly: rent, note: "From when the home's sold" }] : [])
  ]
}
