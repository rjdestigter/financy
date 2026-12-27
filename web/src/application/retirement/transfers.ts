import type { Household } from "../../contexts/household/index.ts"
import { playedAccounts, type River } from "../../contexts/forecast/index.ts"
import { ageOn, everydayAccountOf, type RetirementPlan } from "../../contexts/retirement/index.ts"
import { isAppMade, placedOn, type ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type AccountId, type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { PlanView } from "./plan-view.ts"
import { whole } from "./words.ts"

/* The transfers a plan plays with: the app's own, one for each answer, and yours. */

export interface PlanTransfer {
  readonly item: ScheduledItem
  readonly from: AccountId
  readonly to: AccountId
  /** The account that isn't the everyday one. */
  readonly other: AccountId
  /** From today on. */
  readonly starts: Day
  /** One of the app's: it can be answered again. */
  readonly canChange: boolean
  readonly when: string
  readonly amount: string
}

const isOnce = ({ schedule }: ScheduledItem): boolean => schedule.recurrence.kind === "once"

/** Still to come or under way, between the accounts that are played with. By when they start. */
export const planTransfers = (h: Household, plan: RetirementPlan, moved: PlanView["moved"], today: Day): ReadonlyArray<PlanTransfer> => {
  const { accounts } = h.ledger, ids = new Set(playedAccounts(plan, accounts).map((a) => a.id)), everyday = everydayAccountOf(plan, accounts)?.id
  const lastAge = Math.max(plan.lifeExpectancy, ageOn(plan.birth, today) + 1)
  const when = (item: ScheduledItem, starts: Day): string => {
    const age = ageOn(plan.birth, starts), { end } = item.schedule
    if (isOnce(item)) return `Once, ${Days.monthYear(starts)} (age ${age})`
    const to = end.kind === "on" ? ageOn(plan.birth, end.day) : lastAge
    return `${item.sizing === "asNeeded" ? "As needed" : "Monthly"}, ${age === to ? `age ${age}` : `age ${age} to ${to}`}`
  }
  const amount = (item: ScheduledItem): string => {
    const moves = moved.get(item.id)
    if (item.sizing === "wholeBalance") return `everything in it${moves === undefined ? "" : `, about ${Money.compactMoney(moves)}`}`
    if (isOnce(item) && item.amount.kind === "fixed") return whole(item.amount.amount)
    return moves !== undefined && moves > 0 ? `about ${whole(moves)} a month` : "moves nothing"
  }
  return h.scheduling.items.flatMap((item): ReadonlyArray<PlanTransfer> => {
    const { flow, isActive, schedule } = item, on = placedOn(schedule)
    if (!isActive || flow.kind !== "transfer" || flow.to === undefined || !ids.has(flow.from) || !ids.has(flow.to)) return []
    if (isOnce(item) ? on < today : schedule.end.kind === "on" && schedule.end.day < today) return []
    const starts = Days.latest(on, today)
    return [{ item, from: flow.from, to: flow.to, other: flow.from === everyday ? flow.to : flow.from, starts, canChange: isAppMade(item), when: when(item, starts), amount: amount(item) }]
  }).toSorted((a, b) => a.starts - b.starts || (a.item.name < b.item.name ? -1 : a.item.name > b.item.name ? 1 : 0))
}

/** What's said once no question is left. */
export const doneWords = (plan: RetirementPlan, { ages, bands, isShort }: River, transfers: ReadonlyArray<PlanTransfer>, today: Day): { readonly text: string; readonly isDry: boolean } => {
  const dry = isShort.indexOf(true), lastAge = Math.max(plan.lifeExpectancy, ageOn(plan.birth, today) + 1)
  if (dry >= 0) {
    // Money can be left that can't come out: in a LIRA, or a LIF past its yearly maximum.
    const isEmpty = bands.every((b) => b.amounts[dry]! < 10_000), age = Math.floor(ages[dry]!)
    const why = isEmpty ? "there's nothing left to take from: every account is empty" : "your everyday account runs short, and what's left elsewhere can't cover it then"
    return { isDry: true, text: `From ${age} ${why}. Change an earlier answer, or what you spend, to make it last.` }
  }
  const fixed = transfers.filter((t) => t.canChange && t.item.sizing !== "asNeeded" && !isOnce(t.item)).length
  return {
    isDry: false,
    text: fixed > 0
      ? `Your plan plays through to ${lastAge} on the ${transfers.length} transfers below, ${fixed} of them fixed amounts the app worked out earlier. Start Over to play it through and choose them yourself, a question at a time.`
      : `Your plan plays through to ${lastAge} with nothing left to decide. Press Change on a transfer to answer it differently; it replays from there.`
  }
}
