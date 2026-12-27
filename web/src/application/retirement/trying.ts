import type { AgeRange, BarEdge, PlanBar } from "../../contexts/forecast/index.ts"
import { type Household, type HouseholdCommand, jobsOf, paidByJobs } from "../../contexts/household/index.ts"
import { findAccount } from "../../contexts/ledger/index.ts"
import { ageOn, birthday, everydayAccountOf, retireDay, type RetirementPlan } from "../../contexts/retirement/index.ts"
import { type Ends, scheduledAmount, type ScheduledItem, timesAYear } from "../../contexts/scheduling/index.ts"
import { type AccountId, type Cents, type Day, Days, Money, type PartId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { Fresh } from "../dealing.ts"
import { inflationOf } from "../looking-ahead.ts"
import { depositOf } from "../pay/job-pays.ts"
import { isTakeHomePay } from "../pay/take-home.ts"
import { lastDayOfWork, planOf } from "./plan-ahead.ts"

/*
 * Changes to the plan, and to what's scheduled, that someone tries before keeping them. Each says what it changes in words
 * that follow "You changed".
 */

export interface Tried { readonly command: HouseholdCommand; readonly what: string }

const all = (commands: ReadonlyArray<HouseholdCommand>): HouseholdCommand => (commands.length === 1 ? commands[0]! : { domain: "together", commands })
const itemIn = (h: Household, id: ScheduledItemId): ScheduledItem | undefined => h.scheduling.items.find((i) => i.id === id)

/** The plan with something else in it. Undefined without a plan. */
export const changedPlan = (h: Household, what: string, change: (plan: RetirementPlan) => RetirementPlan): Tried | undefined =>
  h.retirement && { what, command: { domain: "retirement", command: { kind: "keepPlan", plan: change(h.retirement) } } }

/** The day after the last job ends, while that's still to come. */
export const jobsEnd = (h: Household, today: Day): Day | undefined => {
  const last = lastDayOfWork(h)
  return last !== undefined && last >= today ? Days.addDays(last, 1) : undefined
}

/** The same for pay that's known only by its deposits, for a household with no job. */
const depositsEnd = (h: Household, today: Day): Day | undefined => {
  if (jobsOf(h).length > 0) return undefined
  const ends = h.scheduling.items.filter((i) => i.isActive && isTakeHomePay(h)(i)).map((i) => i.schedule.end)
  const last = ends.reduce<Day | undefined>((last, end) => (last === undefined || end.kind !== "on" ? undefined : Days.latest(last, end.day)), -Infinity as Day)
  return last !== undefined && last >= today ? Days.addDays(last, 1) : undefined
}

// ── Dates ───────────────────────────────────────────────────────────────────────────────────────────────────────────

const withDates = ({ id, schedule }: ScheduledItem, dates: { readonly start?: Day; readonly end?: Ends }, today: Day): HouseholdCommand => ({
  domain: "scheduling", command: { kind: "changeDates", item: id, schedule: { ...schedule, ...dates }, today }
})
const endsOn = (day: Day | undefined): Ends => (day === undefined ? { kind: "never" } : { kind: "on", day })

/** One end of a scheduled item on an exact day. An end that's undefined is for life. */
export const onDay = (h: Household, item: ScheduledItemId, edge: BarEdge, day: Day | undefined, today: Day): Tried | undefined => {
  const it = itemIn(h, item)
  if (!it || (edge === "start" && day === undefined)) return undefined
  return { what: `when ${it.name} ${edge}s`, command: withDates(it, edge === "start" ? { start: day! } : { end: endsOn(day) }, today) }
}

const within = (age: number, { least, most }: AgeRange): number => Math.min(Math.max(age, least), most)
const withPension = (plan: RetirementPlan, id: PartId, edge: BarEdge, age: number, isNone: boolean): RetirementPlan => ({
  ...plan, pensions: plan.pensions.map((p) => {
    if (p.id !== id) return p
    const { toAge, ...rest } = p
    // It's paid in its last year too, so one that ends at 80 has 79 as its last.
    return edge === "start" ? { ...p, fromAge: age } : isNone ? rest : { ...rest, toAge: Math.max(p.fromAge, age - 1) }
  })
})

/** A bar's end moved to a birthday: it starts that day, or ends the day before. An end past the last age planned to is no end. */
export const movedTo = (h: Household, { name, of }: Pick<PlanBar, "name" | "of">, edge: BarEdge, age: number, today: Day): Tried | undefined => {
  const plan = h.retirement
  if (!plan) return undefined
  const on = birthday(plan.birth, age), isNone = age > plan.lifeExpectancy, what = `when ${name} ${edge}s`
  switch (of.kind) {
    case "item": return onDay(h, of.item, edge, edge === "start" ? on : isNone ? undefined : Days.addDays(on, -1), today)
    case "cpp": return changedPlan(h, what, (p) => ({ ...p, cppStartAge: within(age, { least: 60, most: 70 }) }))
    case "oas": return changedPlan(h, what, (p) => ({ ...p, oasStartAge: within(age, { least: 65, most: 70 }) }))
    case "pension": return changedPlan(h, what, (p) => withPension(p, of.income, edge, age, isNone))
    case "homeSale": return changedPlan(h, "when the home's sold", (p) => ({ ...p, ...(p.homeSale ? { homeSale: { ...p.homeSale, age, date: on } } : {}) }))
    case "mortgage": case "rent": case "partners": return undefined
  }
}

/** What the jobs pay into that has no last day, so it counts for life. */
export const openEndedJobs = (h: Household): ReadonlyArray<ScheduledItem> => {
  const jobs = paidByJobs(h)
  return h.scheduling.items.filter((i) => jobs.has(i.id) && i.isActive && i.flow.kind === "income" && i.schedule.end.kind === "never" && timesAYear(i.schedule) !== undefined)
}
/** Items ended the day before a birthday. */
export const endedAt = (h: Household, items: ReadonlyArray<ScheduledItem>, age: number, today: Day): Tried | undefined => {
  const day = h.retirement && Days.addDays(birthday(h.retirement.birth, age), -1)
  return day === undefined || items.length === 0 ? undefined : { what: "when your jobs end", command: all(items.map((i) => withDates(i, { end: endsOn(Days.latest(day, i.schedule.start)) }, today))) }
}

/** Every job ended by the day before a birthday. One that ends sooner stays, and one that would only start later is paused. */
export const jobsEndedAt = (h: Household, age: number, today: Day): Tried | undefined => {
  const plan = h.retirement
  if (!plan) return undefined
  const day = Days.addDays(birthday(plan.birth, age), -1)
  const commands = jobsOf(h).flatMap((job): ReadonlyArray<HouseholdCommand> => {
    const pay = depositOf(h, job)
    if (!pay?.isActive || (pay.schedule.end.kind === "on" && pay.schedule.end.day <= day)) return []
    return [pay.schedule.start > day ? { domain: "scheduling", command: { kind: "editItem", item: pay.id, edit: { isActive: false }, today } } : withDates(pay, { end: endsOn(day) }, today)]
  })
  return commands.length === 0 ? undefined : { what: "when your jobs end", command: all(commands) }
}

// ── What nobody gave an end ─────────────────────────────────────────────────────────────────────────────────────────

/** An item with no end, and about what it comes to a month now. */
export interface NoEnd { readonly item: ScheduledItem; readonly monthly: Cents }

const monthlyNow = (h: Household, item: ScheduledItem, today: Day): Cents =>
  Money.cents(Math.trunc(scheduledAmount(item, today, inflationOf(h)) * (timesAYear(item.schedule) ?? 0) / 12))
const largestFirst = (h: Household, today: Day, is: (item: ScheduledItem) => boolean): ReadonlyArray<NoEnd> =>
  h.scheduling.items.filter((i) => i.isActive && i.schedule.end.kind === "never" && timesAYear(i.schedule) !== undefined && i.runsForLife !== true && is(i))
    .map((item) => ({ item, monthly: monthlyNow(h, item, today) })).toSorted((a, b) => b.monthly - a.monthly)

/** Expenses that run for the rest of the plan without anyone having said so. */
export const spendingWithNoEnd = (h: Household, today: Day): ReadonlyArray<NoEnd> => {
  const stops = new Set(h.retirement?.homeSale?.stops)
  return largestFirst(h, today, (i) => i.flow.kind === "expense" && !stops.has(i.id))
}
/** Income that does. A job with no last day has its own notice, and money into a registered account is saving. */
export const incomeWithNoEnd = (h: Household, today: Day): ReadonlyArray<NoEnd> => {
  const jobs = paidByJobs(h)
  return largestFirst(h, today, ({ flow, id }) => flow.kind === "income" && !jobs.has(id) && findAccount(h.ledger, flow.account)?.registration === undefined)
}
/** The last day of work: the last job's, or the one before the birthday planned for. */
export const stopsWorkingOn = (h: Household, today: Day): Day | undefined => {
  const ends = jobsEnd(h, today), plan = planOf(h), day = ends ?? (plan && retireDay(plan))
  return day === undefined ? undefined : Days.addDays(day, -1)
}

/** Said to run for the rest of the plan. */
export const forLife = (item: ScheduledItem, today: Day): Tried => ({
  what: `how long ${item.name} lasts`, command: { domain: "scheduling", command: { kind: "editItem", item: item.id, edit: { runsForLife: true }, today } }
})
/** An expense that stops when the home is sold, or doesn't any more. */
export const withTheHome = (h: Household, item: Pick<ScheduledItem, "id" | "name">, isTied: boolean): Tried | undefined =>
  changedPlan(h, `when ${item.name} ends`, (p) => ({
    ...p, ...(p.homeSale ? { homeSale: { ...p.homeSale, stops: [...p.homeSale.stops.filter((s) => s !== item.id), ...(isTied ? [item.id] : [])] } } : {})
  }))

// ── Money moved, and money spent ────────────────────────────────────────────────────────────────────────────────────

/** Added to what's scheduled, to see what it does. */
export const added = (item: ScheduledItem, what: string): Tried => ({ what, command: { domain: "scheduling", command: { kind: "addItem", item } } })

export interface Lump {
  readonly from: AccountId
  readonly to: AccountId
  readonly on: Day
  /** In dollars of today. Missing: everything that's in it that day. */
  readonly amount?: Cents | undefined
}
/** One transfer of your own, on one day. */
export const lumpMoved = (h: Household, { amount, from, on, to }: Lump, today: Day, id: Fresh["id"]): Tried | undefined => {
  const [a, b] = [findAccount(h.ledger, from), findAccount(h.ledger, to)]
  return a && b && added({
    id: id() as ScheduledItemId, name: `${a.name} to ${b.name}`, detail: amount === undefined ? `Everything in ${a.name}` : "", note: "", flow: { kind: "transfer", from, to },
    amount: { kind: "fixed", amount: amount ?? Money.zero }, ...(amount === undefined ? { sizing: "wholeBalance" as const } : { rises: { from: today } }),
    schedule: { recurrence: { kind: "once", on }, shift: "keep", calendar: "bank", start: on, end: { kind: "never" } }, matchText: [], isEstimate: true, isActive: true
  }, `a move of ${amount === undefined ? "everything" : Money.formatMoney(amount, { decimals: false })} from ${a.name} to ${b.name}`)
}

/** An expense for spending more: a month in dollars of today, from the day the jobs end for life. */
export const extraSpending = (h: Household, monthly: Cents, today: Day, id: Fresh["id"]): ScheduledItem | undefined => {
  const plan = planOf(h), account = plan && everydayAccountOf(plan, h.ledger.accounts)
  return account && {
    id: id() as ScheduledItemId, name: "Extra spending", detail: "The most you can spend, from your retirement plan", note: "", flow: { kind: "expense", account: account.id },
    amount: { kind: "fixed", amount: monthly }, rises: { from: today },
    schedule: { recurrence: { kind: "monthly", on: { kind: "day", day: 1 } }, shift: "keep", calendar: "bank", start: jobsEnd(h, today) ?? depositsEnd(h, today) ?? today, end: { kind: "never" } },
    matchText: [], isEstimate: true, isActive: true
  }
}

/** The age a bar that ends on a day ends at: 60 for the day before that birthday. */
export const endAgeOf = ({ birth }: Pick<RetirementPlan, "birth">, day: Day): number => ageOn(birth, Days.addDays(day, 1))
