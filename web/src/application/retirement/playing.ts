import { Result } from "effect"
import {
  answerTo, balanceAt, firstShort, type Forecast, nextQuestion, type Outcome, outcomeOf, type Question
} from "../../contexts/forecast/index.ts"
import { change, type Household, type HouseholdCommand } from "../../contexts/household/index.ts"
import type { Account, RateScenario } from "../../contexts/ledger/index.ts"
import { endDay, everydayAccountOf, extraAccountOf, extraChoices, type RetirementPlan, topUpAccounts } from "../../contexts/retirement/index.ts"
import { appMadeTransfers, asNeededTransfer, type ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type Day, Days, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { Fresh } from "../dealing.ts"
import { householdForecast } from "../household-forecast.ts"
import { planOf } from "./plan-ahead.ts"

/* Playing the household's plan: its next question, what each answer would do, and what answering changes. */

type NewId = Fresh["id"]
const newItem = (id: NewId): ScheduledItemId => id() as ScheduledItemId
const scheduling = (command: Extract<HouseholdCommand, { domain: "scheduling" }>["command"]): HouseholdCommand => ({ domain: "scheduling", command })

/** The household after a command of the app's own. It can only be refused when something it goes by is gone, and then nothing changes. */
export const after = (h: Household, command: HouseholdCommand): Household => Result.getOrElse(change(h, command), () => h)

/** The forecast through the end of the household's plan. Undefined without a plan. */
export const planForecast = (h: Household, today: Day, scenario: RateScenario): Forecast | undefined => {
  const plan = planOf(h)
  return plan && householdForecast(h, today, { through: Days.latest(endDay(plan, today), Days.addMonths(today, 12)), scenario })
}

const everydayIn = (h: Household, plan: RetirementPlan): Account | undefined => everydayAccountOf(plan, h.ledger.accounts)

export const questionIn = (h: Household, forecast: Forecast): Question | undefined => {
  const plan = planOf(h)
  return plan && nextQuestion({ forecast, plan, accounts: h.ledger.accounts, items: h.scheduling.items })
}

/** What answering with an account changes: one transfer, from the question's day on. */
export const answered = (h: Household, q: Question, chosen: Account, id: NewId): HouseholdCommand | undefined => {
  const plan = planOf(h), everyday = plan && everydayIn(h, plan)
  return everyday && everyday.id !== chosen.id ? scheduling(answerTo(q, chosen, everyday, newItem(id))) : undefined
}

/** An answer, what it would do, and the forecast with it. */
export interface Preview {
  readonly account: Account
  readonly outcome: Outcome
  readonly forecast: Forecast
}

/** Worked out on a household that has the answer. Nothing in this one changes. */
export const previewOf = (h: Household, q: Question, chosen: Account, before: Forecast, scenario: RateScenario): Preview | undefined => {
  const plan = planOf(h), everyday = plan && everydayIn(h, plan), id = "preview" as ScheduledItemId, command = answered(h, q, chosen, () => id)
  const forecast = command && planForecast(after(h, command), before.today, scenario)
  return plan && everyday && forecast && { account: chosen, forecast, outcome: outcomeOf(q, chosen, id, { before, after: forecast }, plan, everyday) }
}

/** The answer of a plain rule: when short, the account with the most in it. Extra goes to the first there is. */
const plainAnswer = (q: Question, forecast: Forecast): Account | undefined => {
  const holds = (a: Account): number => balanceAt(forecast, a.id, q.on) ?? 0
  return q.kind === "short" ? q.accounts.reduce<Account | undefined>((most, a) => (most && holds(most) >= holds(a) ? most : a), undefined) : q.accounts[0]
}

const isSame = (a: Question, b: Question): boolean => a.kind === b.kind && a.on === b.on && a.accounts.length === b.accounts.length && a.accounts.every((x, i) => x.id === b.accounts[i]!.id)

/** The answers to every question that's left, in one scenario. */
export const answerTheRest = (h: Household, today: Day, scenario: RateScenario, id: NewId): ReadonlyArray<HouseholdCommand> => {
  const answer = (h: Household, so: ReadonlyArray<HouseholdCommand>, last: Question | undefined): ReadonlyArray<HouseholdCommand> => {
    const forecast = so.length < mostAnswers ? planForecast(h, today, scenario) : undefined, q = forecast && questionIn(h, forecast)
    // The same question again means the answer didn't take. It's left to the person.
    const chosen = q && !(last && isSame(last, q)) ? plainAnswer(q, forecast) : undefined, command = q && chosen && answered(h, q, chosen, id)
    return command ? answer(after(h, command), [...so, command], q) : so
  }
  return answer(h, [], undefined)
}
const mostAnswers = 40

/** Takes away every transfer the app made, so the plan plays from the start. */
export const withoutTheApps = (h: Household): HouseholdCommand => scheduling({ kind: "removeItems", items: appMadeTransfers(h.scheduling).map((i) => i.id) })
/** Takes one answer back, with those after it, so its question comes up again. */
export const takenBack = (transfer: ScheduledItemId): HouseholdCommand => scheduling({ kind: "takeBack", transfer })

const mostTurns = 24
/**
 * A short set of as-needed transfers in place of the app's own: extra goes to one account for good, and the everyday account
 * is topped up from one at a time, each until it runs dry. Yours stay as they are.
 */
export const suggestedTransfers = (given: Household, today: Day, id: NewId): ReadonlyArray<HouseholdCommand> => {
  const clear = withoutTheApps(given), h = after(given, clear), plan = planOf(h), everyday = plan && everydayIn(h, plan)
  if (!plan || !everyday) return []
  const { accounts } = h.ledger, end = endDay(plan, today), extra = extraAccountOf(plan, accounts) ?? extraChoices(plan, accounts)[0]
  const added = (item: ScheduledItem): HouseholdCommand => scheduling({ kind: "addItem", item })
  interface So { readonly done: ReadonlyArray<ScheduledItem>; readonly open?: ScheduledItem | undefined; readonly cut?: Day | undefined; readonly tried: ReadonlySet<Account["id"]>; readonly turns: number }
  const topUp = ({ cut: before, done, open, tried: already, turns }: So): ReadonlyArray<ScheduledItem> => {
    const all = [...done, ...(open ? [open] : [])]
    const f = turns < mostTurns ? planForecast(all.reduce((h, item) => after(h, added(item)), h), today, "expected") : undefined
    const short = f && firstShort(f, plan, everyday.id, today)
    if (!f || short === undefined || short >= end) return all
    const { month, year } = Days.civil(short), cut = Days.latest(Days.day(year, month, 1), today), tried = cut === before ? already : new Set<Account["id"]>()
    // What was covering it has run dry: it stops here, or goes if it never gave anything.
    const kept = [...done, ...(open && open.schedule.start < cut ? [{ ...open, schedule: { ...open.schedule, end: { kind: "on" as const, day: Days.addDays(cut, -1) } } }] : [])]
    const next = topUpAccounts(plan, accounts).find((a) => !tried.has(a.id) && (balanceAt(f, a.id, short) ?? 0) > 10_000)
    return next ? topUp({ done: kept, open: asNeededTransfer({ id: newItem(id), from: next, to: everyday, start: cut }), cut, tried: new Set([...tried, next.id]), turns: turns + 1 }) : kept
  }
  const items = topUp({ done: extra ? [asNeededTransfer({ id: newItem(id), from: everyday, to: extra, start: today })] : [], tried: new Set(), turns: 0 })
  return [clear, ...items.map(added)]
}
