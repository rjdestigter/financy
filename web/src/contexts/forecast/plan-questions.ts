import { type AccountId, type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { Account } from "../ledger/index.ts"
import { everydayAccountOf, pricesOn, type RetirementPlan, topUpAccounts } from "../retirement/index.ts"
import { appNotes, asNeededTransfer, isAppMade, placedOn, type ScheduledItem, type TakeOver } from "../scheduling/index.ts"
import type { Forecast } from "./forecast.ts"
import { balanceAt } from "./outlook.ts"
import { accountsFor, extraCouldGoTo, planEnd, planGaps } from "./plan-gaps.ts"

/*
 * Playing the plan: the forecast runs on and stops at the first moment money has to move that no transfer covers. Each stop
 * is one question, and its answer one transfer. It's found afresh from the forecast each time, so an answer can't leave a
 * gap before it.
 */

export type Question = {
  /** When the transfer that answers it starts. */
  readonly on: Day
  /** The accounts that could answer it, the likeliest first. */
  readonly accounts: ReadonlyArray<Account>
} & (
  /** The everyday account goes below zero, by about this much a month in dollars of today. */
  | {
    readonly kind: "short"; readonly monthly: Cents
    /** What was topping it up and has run dry. */
    readonly ranDry?: Account | undefined
    /** Or an income that stopped just before. */
    readonly incomeEnded?: string | undefined
  }
  /** Cash piles up in it. */
  | { readonly kind: "extra"; readonly monthly: Cents }
  /** One large amount lands in it, such as from a home that's sold: in dollars of today, and of that day. */
  | { readonly kind: "lump"; readonly size: Cents; readonly onTheDay: Cents }
)

/** What a question is asked of. */
export interface Asked {
  readonly forecast: Forecast
  readonly plan: RetirementPlan
  readonly accounts: ReadonlyArray<Account>
  readonly items: ReadonlyArray<ScheduledItem>
}

/** The first day from one on that an account is below zero, before the plan's end. */
export const firstShort = (f: Forecast, plan: RetirementPlan, account: AccountId, from: Day): Day | undefined => {
  const end = planEnd(f, plan) - f.today, at = (f.daily.get(account) ?? []).findIndex((b, i) => i >= from - f.today && i < end && b < 0)
  return at < 0 ? undefined : Days.addDays(f.today, at)
}

const monthsFirst = (day: Day): Day => { const { month, year } = Days.civil(day); return Days.day(year, month, 1) }
/** Less than this in it isn't worth taking. */
const worthTaking = 10_000

/** Accounts that a transfer of everything in them has emptied by a day. Nobody means to use them again. One that's skipped, or held to a LIF's yearly maximum, leaves an account in use. */
const emptiedBy = (f: Forecast, items: ReadonlyArray<ScheduledItem>, day: Day): ReadonlySet<AccountId> => {
  const hasEmptied = ({ id, schedule }: ScheduledItem, from: AccountId): boolean => placedOn(schedule) < f.today
    || f.items.some((i) => i.source.kind === "scheduled" && i.source.item === id && i.account === from && i.day <= day && (balanceAt(f, from, i.day) ?? 0) <= worthTaking)
  return new Set(items.flatMap((i) => (i.isActive && i.sizing === "wholeBalance" && i.flow.kind === "transfer" && placedOn(i.schedule) <= day && hasEmptied(i, i.flow.from) ? [i.flow.from] : [])))
}

const isTopUp = (i: ScheduledItem, everyday: AccountId): boolean => i.isActive && i.sizing === "asNeeded" && i.flow.kind === "transfer" && i.flow.to === everyday

/** LIFs already topping the everyday account up on a day it's short anyway: they've given all they may that year. */
const usedUpLifs = (items: ReadonlyArray<ScheduledItem>, everyday: AccountId, day: Day): ReadonlySet<AccountId> =>
  new Set(items.flatMap((i) => (isTopUp(i, everyday) && i.flow.kind === "transfer" && i.schedule.start <= day && !(i.schedule.end.kind === "on" && i.schedule.end.day < day) ? [i.flow.from] : [])))

const shortQuestion = ({ accounts, forecast: f, items, plan }: Asked, everyday: Account): Question | undefined => {
  const { today } = f, day = firstShort(f, plan, everyday.id, today)
  if (day === undefined) return undefined
  const holds = (id: AccountId, on = day): number => balanceAt(f, id, on) ?? 0, emptied = emptiedBy(f, items, day), used = usedUpLifs(items, everyday.id, day)
  const sources = topUpAccounts(plan, accounts).filter((a) => holds(a.id) > worthTaking && !emptied.has(a.id) && !(a.registration === "lif" && used.has(a.id)))
  if (sources.length === 0) return undefined
  // How far it falls behind over the next year.
  const ahead = Days.earliest(Days.addMonths(day, 12), Days.addDays(planEnd(f, plan), -1)), months = Math.max(1, Days.daysBetween(day, ahead) / 30.4)
  const behind = -holds(everyday.id, ahead) / pricesOn(plan, today, ahead) / months
  const ranDry = items.reduce<ScheduledItem | undefined>((last, i) =>
    isTopUp(i, everyday.id) && i.schedule.start <= day && i.flow.kind === "transfer" && holds(i.flow.from) <= worthTaking && (!last || i.schedule.start > last.schedule.start) ? i : last, undefined)?.flow
  const ended = items.find(({ flow, isActive, schedule: { end } }) => isActive && flow.kind === "income" && end.kind === "on" && end.day <= day && Days.daysBetween(end.day, day) <= 62)
  const source = ranDry?.kind === "transfer" ? accounts.find((a) => a.id === ranDry.from) : undefined
  return {
    kind: "short", on: Days.latest(monthsFirst(day), today), accounts: sources, monthly: Money.cents(Math.round(Math.max(behind, 0) / 5_000) * 5_000),
    ...(source ? { ranDry: source } : ended ? { incomeEnded: ended.name } : {})
  }
}

const extraQuestion = ({ accounts, forecast: f, items, plan }: Asked, everyday: Account): Question | undefined => {
  const gap = planGaps(f, plan, accounts).find((g) => g.kind === "piling" && g.account.id === everyday.id)
  if (!gap) return undefined
  const on = Days.latest(monthsFirst(gap.from), f.today), emptied = emptiedBy(f, items, on)
  return { kind: "extra", on, monthly: gap.monthly, accounts: accountsFor(gap, plan, accounts).filter((a) => !emptied.has(a.id)) }
}

/**
 * A month in which far more is taken away than usual, after a transfer's first. Only the app's own are asked about: an
 * answer doesn't change yours, so the question would come back for ever.
 */
const lumpQuestion = ({ accounts, forecast: f, items, plan }: Asked, everyday: Account): Question | undefined => {
  const { today } = f, end = planEnd(f, plan), least = Math.max(2_500_000, (plan.moves?.cushion ?? 0) * 3)
  const sweeps = new Set(items.flatMap((i) => (i.isActive && i.sizing === "asNeeded" && isAppMade(i) && i.flow.kind === "transfer" && i.flow.from === everyday.id ? [i.id] : [])))
  const moves = f.items.flatMap((i) => (i.source.kind === "scheduled" && i.isTransfer && sweeps.has(i.source.item) && i.day < end ? [{ move: i, by: i.source.item }] : []))
  const first = new Map(moves.toReversed().map(({ by, move }) => [by, move.id]))
  const lump = moves.find(({ by, move }) => first.get(by) !== move.id && Math.abs(move.amount) / pricesOn(plan, today, move.day) >= least)?.move
  if (!lump) return undefined
  const emptied = emptiedBy(f, items, lump.day), onTheDay = Money.cents(Math.abs(lump.amount))
  return {
    kind: "lump", on: Days.latest(lump.nominal, today), size: Money.cents(Math.trunc(onTheDay / pricesOn(plan, today, lump.day))), onTheDay,
    accounts: extraCouldGoTo(plan, accounts).filter((a) => !emptied.has(a.id))
  }
}

/** The earliest moment that needs a transfer nothing covers yet. None once the plan plays through. */
export const nextQuestion = (asked: Asked): Question | undefined => {
  const everyday = everydayAccountOf(asked.plan, asked.accounts)
  // Being short comes first on the same day.
  return everyday && [shortQuestion(asked, everyday), extraQuestion(asked, everyday), lumpQuestion(asked, everyday)]
    .reduce((first, q) => (q && (!first || q.on < first.on) ? q : first), undefined)
}

/** What answering with an account schedules. A lump is extra like any other: from its month on, what's above the comfortable amount goes there. */
export const answerTo = ({ kind, on }: Question, chosen: Account, everyday: Account, id: ScheduledItemId): TakeOver => {
  const [from, to] = kind === "short" ? [chosen, everyday] : [everyday, chosen]
  return { kind: "takeOver", way: kind === "short" ? "into" : "outOf", transfer: asNeededTransfer({ id, from, to, start: on, detail: appNotes.played }) }
}

// ── What an answer would do ─────────────────────────────────────────────────────────────────────────────────────────

/** An amount before tax, and the tax kept from it. */
export interface Drawn { readonly gross: Cents; readonly held: Cents }

/** In dollars of today. */
export type Outcome = {
  /** What's in the account when the question comes up. */
  readonly holds: Cents
} & (
  | {
    readonly kind: "short"
    /** When the everyday account is next below zero. Missing: never again. */
    readonly lastsUntil?: Day | undefined
    /** The first top-up is told apart: it also brings the everyday account back up to its comfortable amount. */
    readonly first: Drawn
    /** A month over the rest of its first year, or for as long as it lasts. */
    readonly monthly: Drawn
  }
  /** What's in it ten years on, or for a lump a year on. */
  | { readonly kind: "extra" | "lump"; readonly later: Cents; readonly on: Day }
)

const whole = (amount: number): Cents => Money.cents(Math.trunc(amount))

export const outcomeOf = (q: Question, chosen: Account, transfer: ScheduledItemId, { after, before }: { readonly before: Forecast; readonly after: Forecast }, plan: RetirementPlan, everyday: Account): Outcome => {
  const { today } = before, prices = (day: Day): number => pricesOn(plan, today, day), holds = whole((balanceAt(before, chosen.id, q.on) ?? 0) / prices(q.on))
  if (q.kind !== "short") {
    const on = [Days.addDays(planEnd(after, plan), -1), after.through].reduce(Days.earliest, Days.addMonths(q.on, q.kind === "extra" ? 120 : 12))
    return { kind: q.kind, holds, on, later: whole((balanceAt(after, chosen.id, on) ?? 0) / prices(on)) }
  }
  const second = Days.addMonths(q.on, 1), year = Days.addMonths(q.on, 12), lastsUntil = firstShort(after, plan, everyday.id, q.on)
  const moves = after.items.filter((i) => i.source.kind === "scheduled" && i.source.item === transfer), ids = new Set(moves.map((i) => i.id))
  const kept = after.items.filter((i) => i.source.kind === "taxHeldBack" && ids.has(i.source.from))
  const over = (from: Day, to: Day, share = 1): Drawn => {
    const sum = (items: Forecast["items"]): number => items.reduce((n, i) => (i.day >= from && i.day < to ? n - i.amount / prices(i.day) : n), 0), held = sum(kept)
    return { gross: whole((sum(moves) + held) / share), held: whole(held / share) }
  }
  // Every month of the rest of the year counts, or up to the last it gave anything when it runs dry.
  const monthOf = (day: Day): number => { const { month, year } = Days.civil(day); return year * 12 + month }
  const last = moves.filter((i) => i.day < year).reduce((day, i) => Days.latest(day, i.day), second)
  const months = lastsUntil !== undefined && lastsUntil < year ? monthOf(last) - monthOf(second) + 1 : 11
  return { kind: "short", holds, lastsUntil, first: over(q.on, second), monthly: over(second, year, months) }
}
