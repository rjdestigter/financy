import { lasting } from "../../contexts/forecast/index.ts"
import { type Household, jobsOf } from "../../contexts/household/index.ts"
import type { RateScenario } from "../../contexts/ledger/index.ts"
import { ageOn, birthday } from "../../contexts/retirement/index.ts"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { Fresh } from "../dealing.ts"
import { lastDayOfWork, planOf } from "./plan-ahead.ts"
import { after, planForecast } from "./playing.ts"
import { added, endAgeOf, extraSpending, jobsEndedAt, type Tried } from "./trying.ts"

/* The plan's two helpers: the most that can be spent, and the earliest the jobs can end, with the money still lasting. */

/** Whether the money lasts to the plan's end. Undefined without a plan. */
export const moneyLasts = (h: Household, today: Day, scenario: RateScenario): boolean | undefined => {
  const plan = planOf(h), f = plan && planForecast(h, today, scenario)
  return plan && f && lasting(f, plan).runsOut === undefined
}

const step = 5_000, mostTried = 6_400_000
/** Halfway, in whole steps, and always past `low`. */
const between = (low: number, high: number, step: number): number => Math.max(low + step, Math.floor((low + high) / 2 / step) * step)
/** The most of something that works, between one that does and one that doesn't. */
const mostThatWorks = (low: number, high: number, step: number, works: (n: number) => boolean): number => {
  if (high - low <= step) return low
  const mid = between(low, high, step)
  return works(mid) ? mostThatWorks(mid, high, step, works) : mostThatWorks(low, mid, step, works)
}

/** How much more could go out a month from the day the jobs end, to $50. Undefined when the money doesn't last as things are. */
export const roomToSpend = (h: Household, today: Day, scenario: RateScenario): Cents | undefined => {
  const lasts = (extra: number): boolean => {
    const item = extra > 0 ? extraSpending(h, Money.cents(extra), today, () => "extra") : undefined
    return moneyLasts(item ? after(h, added(item, "").command) : h, today, scenario) ?? false
  }
  if (!lasts(0)) return undefined
  const tooMuch = (low: number, high: number): Cents => !lasts(high) ? Money.cents(mostThatWorks(low, high, step, lasts)) : high * 2 > mostTried ? Money.cents(high) : tooMuch(high, high * 2)
  return tooMuch(0, 100_000)
}

const latestStop = 75
/** The earliest age every job can end by. Undefined without a job, or when it doesn't last even working to 75. */
export const earliestStop = (h: Household, today: Day, scenario: RateScenario): number | undefined => {
  const plan = planOf(h)
  if (!plan || jobsOf(h).every((j) => j.ruleID === undefined)) return undefined
  const lasts = (age: number): boolean => {
    const ended = jobsEndedAt(h, age, today)
    return moneyLasts(ended ? after(h, ended.command) : h, today, scenario) ?? false
  }
  const next = ageOn(plan.birth, today) + 1, last = Math.max(next, Math.min(latestStop, plan.lifeExpectancy))
  // Later is never worse, so the last age that doesn't work is one before the first that does.
  return lasts(last) ? last - mostThatWorks(0, last - next + 1, 1, (sooner) => lasts(last - sooner)) : undefined
}

// ── In words ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** What a helper found, and what it sets to try. */
export interface Found { readonly note: string; readonly tried?: Tried | undefined }

export const foundRoom = (h: Household, room: Cents | undefined, today: Day, scenario: RateScenario, id: Fresh["id"]): Found | undefined => {
  const to = planOf(h)?.lifeExpectancy
  if (to === undefined) return undefined
  if (room === undefined) return { note: `As things are, your money doesn't last to ${to} with ${scenario} returns, so there's no room to spend more. Something going out would have to end sooner, or more come in.` }
  const item = room > 0 ? extraSpending(h, room, today, id) : undefined
  return item
    ? {
      note: `You could spend ${Money.formatMoney(room, { decimals: false })} a month more from ${Days.mediumDate(item.schedule.start)}, in today's dollars, with the money lasting to ${to} on ${scenario} returns. It's added as an Extra spending item for you to try: keep it or put it back.`,
      tried: added(item, "what you spend")
    }
    : { note: `You're at the most you can spend already: $50 a month more and the money runs out before ${to}, with ${scenario} returns.` }
}

export const foundStop = (h: Household, age: number | undefined, today: Day, scenario: RateScenario): Found | undefined => {
  const plan = planOf(h), last = lastDayOfWork(h)
  if (!plan) return undefined
  const to = plan.lifeExpectancy, now = last === undefined ? undefined : endAgeOf(plan, last)
  if (age === undefined) return { note: `Even with your jobs running to ${latestStop}, your money doesn't last to ${to} with ${scenario} returns. Something going out would have to come down first.` }
  const tried = jobsEndedAt(h, age, today)
  // A last job that ends a while before that birthday stays as it is too.
  return age === now || !tried
    ? { note: `${now ?? age} is the earliest your jobs can end already: a year sooner and the money runs out before ${to}, with ${scenario} returns.` }
    : {
      note: `The earliest your jobs can end is ${age} (last day ${Days.mediumDate(Days.addDays(birthday(plan.birth, age), -1))}), with the money lasting to ${to} on ${scenario} returns. It's set for you to try: keep it or put it back.`,
      tried
    }
}
