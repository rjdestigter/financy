import { businessCalendar } from "../../contexts/calendar/index.ts"
import { type Household, type HouseholdCommand, jobsOf, paidByJobs } from "../../contexts/household/index.ts"
import { type Account, findAccount } from "../../contexts/ledger/index.ts"
import { birthday, everydayAccountOf, retireDay, type RetirementPlan } from "../../contexts/retirement/index.ts"
import { appMadeTransfers, itemOccurrences, scheduledAmount, type ScheduledItem, timesAYear } from "../../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { type Dealing, type Dealt, doing, type Fresh, refuse } from "../dealing.ts"
import { sizeOf } from "../household-forecast.ts"
import { inflationOf } from "../looking-ahead.ts"
import { depositOf } from "../pay/job-pays.ts"
import { isTakeHomePay } from "../pay/take-home.ts"
import { planOf } from "./plan-ahead.ts"
import { after, suggestedTransfers, withoutTheApps } from "./playing.ts"

/* Starting a retirement plan from what the household has, and clearing it. */

const keepPlan = (plan: RetirementPlan): HouseholdCommand => ({ domain: "retirement", command: { kind: "keepPlan", plan } })
const all = (commands: ReadonlyArray<HouseholdCommand>): HouseholdCommand => ({ domain: "together", commands })

const isOpenEnded = ({ isActive, schedule }: ScheduledItem): boolean => isActive && schedule.end.kind === "never" && timesAYear(schedule) !== undefined
/** Its last payment by a day. */
const endingOn = ({ id, schedule }: ScheduledItem, day: Day, today: Day): HouseholdCommand => ({
  domain: "scheduling", command: { kind: "changeDates", item: id, schedule: { ...schedule, end: { kind: "on", day } }, today }
})

/** The main job, when it runs on past the birthday work stops on, and pay that's known only as a deposit. */
const workWithNoEnd = (h: Household): ReadonlyArray<ScheduledItem> => {
  const main = jobsOf(h)[0], deposit = main && depositOf(h, main), isTakeHome = isTakeHomePay(h)
  return h.scheduling.items.filter((i) => (i.id === deposit?.id ? i.schedule.end.kind !== "on" : isOpenEnded(i) && i.runsForLife !== true && isTakeHome(i)))
}

/** Money that goes into or out of savings, or lands straight in a registered account and isn't pay. */
const isSaving = (h: Household): ((item: ScheduledItem) => boolean) => {
  const jobs = paidByJobs(h), account = (id: Account["id"] | undefined): Account | undefined => (id === undefined ? undefined : findAccount(h.ledger, id))
  return ({ flow, id }) => flow.kind === "expense" ? false
    : flow.kind === "income" ? account(flow.account)?.registration !== undefined && !jobs.has(id)
    : [account(flow.from), account(flow.to)].some((a) => a?.kind === "savings" || a?.kind === "investment")
}

/** What goes out a month over the next year for things with no end. What stops with the home isn't counted, nor what only starts after work. */
export const openEndedSpending = (h: Household, plan: RetirementPlan, today: Day): Cents => {
  const through = Days.addDays(Days.addMonths(today, 12), -1), stop = Days.latest(retireDay(plan), today), calendar = businessCalendar(h.daysOff), size = sizeOf(h, through), inflation = inflationOf(h)
  const items = h.scheduling.items.filter((i) => i.flow.kind === "expense" && isOpenEnded(i) && i.schedule.start < stop && !plan.homeSale?.stops.includes(i.id))
  const year = items.flatMap((i) => itemOccurrences(i, today, through, calendar).map((o) => size(i, o.nominal)?.amount ?? scheduledAmount(i, o.nominal, inflation)))
  return Money.cents(Math.trunc(Money.sum(year) / 12))
}

/**
 * What every plan has, where it's missing: a comfortable amount of about two months of spending, with what's extra going to
 * the first savings account, and the day the home is sold. Undefined when nothing's missing.
 */
export const completedPlan = (h: Household, today: Day): RetirementPlan | undefined => {
  const plan = planOf(h), kept = h.retirement
  if (!plan || !kept) return undefined
  const { homeSale, moves } = kept, needsDay = homeSale !== undefined && homeSale.date === undefined
  if (moves && !needsDay) return undefined
  const everyday = everydayAccountOf(plan, h.ledger.accounts)?.id, savings = h.ledger.accounts.find((a) => a.kind === "savings" && a.registration === undefined && a.id !== everyday)
  const monthly = Math.round(openEndedSpending(h, plan, today) / 5_000) * 5_000
  return {
    ...kept, oneForecast: true,
    moves: { ...moves ?? { cushion: Money.cents(Math.max(200_000, Math.floor(monthly * 2 / 100_000) * 100_000)), day: 1, ...(savings ? { extraInto: savings.id } : {}) }, scheduled: true },
    ...(homeSale && needsDay ? { homeSale: { ...homeSale, date: birthday(plan.birth, homeSale.age) } } : {})
  }
}

/** One command after another, each made from what the ones before it left. */
const inTurn = (h: Household, steps: ReadonlyArray<(h: Household) => ReadonlyArray<HouseholdCommand>>): ReadonlyArray<HouseholdCommand> =>
  steps.reduce<{ readonly h: Household; readonly commands: ReadonlyArray<HouseholdCommand> }>((so, step) => {
    const commands = step(so.h)
    return { h: commands.length > 0 ? after(so.h, all(commands)) : so.h, commands: [...so.commands, ...commands] }
  }, { h, commands: [] }).commands

export interface NewPlan { readonly birth: Day; readonly stopAt: number }

/** What the plan of someone starting one has before they say more. */
const newPlan = ({ birth, stopAt }: NewPlan): RetirementPlan => ({
  birth, retireAge: stopAt, lifeExpectancy: 90, cppStartAge: 65, oasStartAge: 65, yearsInCanada: 40, pensions: [], inflation: 0.021, retirementReturn: 0.045, oneForecast: true
})

/** Work and open-ended saving end with it, and money moves by a few as-needed transfers. Everything stays theirs to change. */
export const startPlan = (h: Household, start: NewPlan, today: Day, { id }: Pick<Fresh, "id">): Dealing => {
  if (start.birth >= today) return refuse("Your date of birth has to be before today.")
  const lastDay = Days.addDays(birthday(start.birth, start.stopAt), -1)
  const commands = inTurn(h, [
    () => [keepPlan(newPlan(start))],
    (h) => (lastDay >= today ? workWithNoEnd(h).map((i) => endingOn(i, Days.latest(lastDay, i.schedule.start), today)) : []),
    (h) => {
      const stop = retireDay(planOf(h)!)
      return stop > today ? h.scheduling.items.filter((i) => isOpenEnded(i) && isSaving(h)(i) && i.schedule.start < stop).map((i) => endingOn(i, Days.addDays(stop, -1), today)) : []
    },
    (h) => { const plan = completedPlan(h, today); return plan ? [keepPlan(plan)] : [] },
    (h) => suggestedTransfers(h, today, id)
  ])
  return doing(h, all(commands), "Your plan is started. Transfers you set up yourself are kept; saving with no end date now stops when you retire.")
}

/** The plan and the app's transfers for it go. Payments that stood for one stay, and stand for nothing. */
export const clearPlan = (h: Household): Dealing => {
  const n = appMadeTransfers(h.scheduling).length
  return doing(h, all([withoutTheApps(h), { domain: "retirement", command: { kind: "clearPlan" } }]), `Cleared your plan${n === 0 ? "" : ` and the ${n === 1 ? "transfer" : `${n} transfers`} the app made for it`}. Your accounts and your own transfers stay.`)
}

/** A plan from an older file, given what every plan has now. Nothing scheduled changes. */
export const completeOldPlan = (h: Household, today: Day): Dealt | undefined => {
  const plan = completedPlan(h, today)
  return plan && { command: keepPlan(plan), says: "Your plan has what newer plans have: a comfortable amount for your everyday account." }
}
