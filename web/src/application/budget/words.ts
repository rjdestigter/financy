import { type BudgetMonth, closing, firstOpenMonth, isUnclear, lastDayOf, monthOf, type Pace, type PlanRow, type Pot, unsorted } from "../../contexts/budgeting/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { type Account, toReview } from "../../contexts/ledger/index.ts"
import { type AccountId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { relativeDayInline } from "../relative-day.ts"
import { dayIn } from "../freshness.ts"
import type { FitCheck, PlanEffect } from "./fits.ts"
import type { Behind } from "./not-in-yet.ts"
import type { CloseChoice } from "./planning.ts"
import { alreadyCounted, type UntilPayday } from "./payday.ts"

/* What a month's budget says of itself, in words. */

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })
const less = Money.negate

export interface Said {
  readonly text: string
  readonly isWarning: boolean
}
const said = (text: string, isWarning = false): Said => ({ text, isWarning })

// ── The headline ────────────────────────────────────────────────────────────────────────────────────────────────────

export interface MonthHeadline {
  readonly title: string
  /** Undefined while it can't be told whether it's over. */
  readonly amount: Cents | undefined
  readonly aside: string
  readonly isOver: boolean
  readonly line: Said
  /** Where a closed month's leftover went, and what changed in it since. */
  readonly after: ReadonlyArray<Said>
  /** A month that's done and waits for a decision: what there is to decide. */
  readonly toDecide: string | undefined
}

/** "$500 that came in and $2,480 still to come in have no category, so they aren't counted." */
export const unsortedWords = (b: BudgetMonth): string => {
  const all = [...(b.unsortedReceived > 0 ? [`${whole(b.unsortedReceived)} that came in`] : []), ...(b.unsortedExpected > 0 ? [`${whole(b.unsortedExpected)} scheduled to come in`] : [])]
  return `${all.join(" and ")} ${all.length === 1 ? "has no category, so it isn't" : "have no category, so they aren't"} counted.`
}
/** What's missing from the figures, and where it's put right. Filing money that's here gives the item it was for its category too, so that comes first. */
export const unsortedIn = (h: Household, b: BudgetMonth): { readonly text: string; readonly at: "cashFlow" | "import" | "scheduled"; readonly does: string } | undefined => {
  if (unsorted(b) === 0) return undefined
  const text = unsortedWords(b), last = lastDayOf(b.month)
  if (b.unsortedReceived > 0 && toReview(h.ledger).some((r) => r.amount > 0 && r.category === undefined && r.day >= b.month && r.day <= last)) return { text, at: "import", does: "File what came in" }
  return b.unsortedExpected > 0 ? { text, at: "scheduled", does: "Choose its category on Scheduled" } : { text, at: "cashFlow", does: "Find it in Cash flow" }
}

const finished = (month: Day, left: Cents): Said =>
  said(`${Days.monthName(month)} finished ${left < 0 ? `${whole(less(left))} over` : `${whole(left)} under`} plan.`, left < 0)

const paceWords = (b: BudgetMonth, { perWeek, status }: Pace): Said => {
  const onPlan = `About ${whole(perWeek)} a week gets you to ${Days.monthDay(lastDayOf(b.month))} on plan.`
  switch (status.kind) {
    case "finished": return finished(b.month, b.left)
    case "over": return said(`${whole(less(b.left))} more is spent and scheduled than you have this month. Cover it from a category with room, or from next month.`, true)
    case "unclear": return said("Some of what came in, or will, isn't counted yet. It could be enough, so how this month goes can't be told.")
    case "fast": return said(`A bit ahead of pace${status.mostly === undefined ? "" : `, mostly in ${status.mostly}`}. ${onPlan}`, true)
    case "slow": return said(`Under pace so far. ${onPlan}`)
    case "onPace": return said(`On pace. ${onPlan}`)
    case "ahead": return said("Planned from your schedule and your budget. Nothing's spent yet.")
    case "nothingToSpend": return said("Bills and what's set aside take everything coming in this month, so there's nothing left for day to day.", true)
  }
}

export const monthHeadline = (h: Household, b: BudgetMonth, pace: Pace, today: Day, notIn?: Said): MonthHeadline => {
  const isDone = today > lastDayOf(b.month), closed = closing(h.budget, b.month), left = closed?.leftover ?? b.left, cantTell = !closed && isUnclear(b), next = Days.monthName(firstOpenMonth(h.budget, b.month)), since = b.sinceClosing
  return {
    title: `Yours to spend in ${Days.monthName(b.month)}`, amount: cantTell ? undefined : Money.cents(Math.abs(left)), aside: cantTell ? "" : !closed && isDone && notIn ? (left < 0 ? "over so far" : "left so far") : left < 0 ? "over" : isDone ? "left over" : "left", isOver: left < 0 && !cantTell,
    // How a month went can't be told before all of it is in.
    line: closed ? finished(b.month, closed.leftover) : isDone && notIn ? notIn : cantTell ? paceWords(b, { ...pace, status: { kind: "unclear" } }) : paceWords(b, pace),
    after: closed === undefined ? [] : [
      said(closed.leftover === 0 ? "Closed." : closed.leftover > 0 ? `Closed: it went to ${closed.destination}.` : `Closed: ${closed.destination} covered it.`),
      ...(since === 0 ? [] : [said(`Since you closed it: ${since < 0 ? `${whole(less(since))} more spent` : `${whole(since)} came back`}, carried into ${next}.`, since < 0)])
    ],
    toDecide: closed || !isDone || b.left === 0 ? undefined : notIn ? "Or close it with what's here." : cantTell ? "Or close it as if that money weren't there." : b.left > 0 ? `Decide where the ${whole(b.left)} goes.` : "Decide what covers it."
  }
}

export interface PaydayHeadline {
  readonly title: string
  readonly amount: Cents
  readonly aside: string
  readonly lines: ReadonlyArray<string>
}

export const paydayHeadline = (u: UntilPayday, today: Day): PaydayHeadline => ({
  title: `Yours to spend until payday, ${Days.shortDate(u.pay.day)}`, amount: u.toSpend, aside: `for ${u.days} ${u.days === 1 ? "day" : "days"}`,
  lines: [
    `About ${whole(u.perDay)} a day. ${alreadyCounted(u)}`,
    `Your ${whole(u.pay.amount)} pay lands ${relativeDayInline(u.pay.day, today)}. ${Days.monthName(today)}'s plan picks up from there.`
  ]
})

/** Last month, while it's still to be closed. */
export const closeWords = (b: BudgetMonth): Said => {
  const { left, month } = b, name = `${Days.monthName(month)} is done: `
  if (isUnclear(b)) return said(`${name.slice(0, -2)}, but ${unsortedWords(b)} That could be enough, so how it went can't be told yet.`)
  return left > 0 ? said(`${name}you finished ${whole(left)} under plan. Decide where it goes.`) : said(`${name}it went ${whole(less(left))} over plan. Decide what covers it.`, true)
}

/** "Chequing only has statements up to Dec 7 and Visa up to Dec 5" */
export const upToWords = (behind: ReadonlyArray<Behind>, today: Day): string => {
  const list = new Intl.ListFormat("en"), days = [...Map.groupBy(behind, (b) => b.through)]
  return list.format(days.map(([day, of], i) => `${list.format(of.map((b) => b.account.name))}${i > 0 ? "" : ` only ${of.length === 1 ? "has" : "have"} statements`} up to ${dayIn(day, today)}`))
}

/** What a month that isn't all in says of that. Undefined when everything is. */
export const notInWords = (month: Day, behind: ReadonlyArray<Behind>, today: Day): Said | undefined =>
  behind.length === 0 ? undefined : said(today > lastDayOf(month) ? `${Days.monthName(month)} isn't all in yet: ${upToWords(behind, today)}. Import the rest before you close it.`
    : `${upToWords(behind, today)}, so what you spent since isn't counted.`)

/** Under a choice in closing a month: "$400 → $540 to spend" */
export const closeNote = ({ after, before, short, to }: CloseChoice, left: Cents, into: string): string => {
  const moves = `${whole(before)} → ${whole(after)}`
  if (to.kind === "room") return `${moves} to spend`
  if (to.kind === "plan") return `${moves} for ${into}'s surprises`
  if (!short) return moves
  const month = Days.monthName(short.due)
  return left >= short.amount ? `${moves}. Covers the ${whole(short.amount)} it was short for ${month}.` : `${moves}. ${whole(left)} of the ${whole(short.amount)} it's short for ${month}.`
}

// ── Whether it fits ─────────────────────────────────────────────────────────────────────────────────────────────────

export interface FitWords extends Said {
  readonly does?: { readonly kind: "planLess"; readonly name: string; readonly by: Cents } | { readonly kind: "cashFlow"; readonly name: string; readonly account: AccountId } | { readonly kind: "scheduled"; readonly name: string }
}

export const fitWords = ({ account, fit, floor, hasAlert, low }: FitCheck, { month }: BudgetMonth, through: Day, today: Day): FitWords => {
  const lowest = `${whole(low.balance)} ${relativeDayInline(low.day, today)}`, under = hasAlert ? `under your ${whole(floor)} alert` : "below zero", span = through < lastDayOf(month) ? "before payday" : "this month"
  const { name } = account, drops = `${name} would drop to ${lowest}, ${under}.`
  switch (fit.kind) {
    case "fits": return said(`Your plan fits: ${name}'s lowest point ${span} is ${lowest}${hasAlert ? `, above your ${whole(floor)} alert` : ""}.`)
    case "tooMuch": return {
      ...said(`Your plan is ${whole(fit.by)} too much for ${name}: it would drop to ${lowest}, ${under}.`, true), does: { kind: "planLess", by: fit.by, name: `Plan ${whole(fit.by)} less for ${Days.monthName(month)}` }
    }
    case "atPace": return said(`At the pace you're spending, ${drops}`, true)
    case "notFromSpending": return { ...said(`${name} drops to ${lowest}, ${under}, even with nothing more spent day to day.`, true), does: { kind: "cashFlow", name: "See why in Cash flow", account: account.id } }
    case "notPlannedYet": return {
      ...said(`${drops} Planning less doesn't help: below your spending estimate, Cash flow still counts the rest of it. Lower the estimate if your plans are the whole story.`, true),
      does: { kind: "scheduled", name: "Open Scheduled" }
    }
    case "noPlan": return said(`On the forecast, which spends your spending estimate until you plan day to day here, ${name}'s lowest point ${span} is ${lowest}.`, low.balance < floor)
  }
}

/** What a plan that's being typed does to an account. */
export const effectWords = (account: Account, { after, before, by, ends }: PlanEffect): Said => {
  const isUnder = after.balance < (account.lowBalanceAlert ?? 0), day = Days.monthDay(after.day)
  return said(before.balance !== after.balance || before.day !== after.day
    ? `${account.name}'s lowest point by ${Days.monthDay(by)}: ${whole(before.balance)} → ${whole(after.balance)}, ${day}`
    : `${account.name} on ${Days.monthDay(by)}: ${whole(ends.before)} → ${whole(ends.after)}. Its lowest point stays ${whole(after.balance)}, ${day}.`, isUnder)
}

// ── The sum ─────────────────────────────────────────────────────────────────────────────────────────────────────────

export interface Part {
  readonly label: string
  readonly value: Cents
  readonly note: string
}

/** Coming in, less bills and what's set aside, is yours to spend. */
export const sumOf = (b: BudgetMonth, today: Day): ReadonlyArray<Part> => {
  const isDone = today > lastDayOf(b.month), billsDue = Money.sum(b.nodes.filter((n) => n.section === "fixed").map((n) => n.scheduled)), toCome = isDone ? billsDue : Money.subtract(b.fixed, b.fixedPaid), later = isDone ? "not in yet" : "to come"
  return [
    { label: "Coming in", value: b.income, note: `${whole(b.received)} in · ${whole(b.expected)} ${b.expected > 0 ? later : "to come"}${unsorted(b) > 0 ? ` · ${whole(unsorted(b))} without a category` : ""}` },
    { label: "− Bills and fixed", value: b.fixed, note: toCome > 0 ? `${whole(b.fixedPaid)} paid · ${whole(toCome)} ${later}` : b.fixedPaid > 0 ? `${whole(b.fixedPaid)} paid` : "Planned by your schedule" },
    { label: "− Set aside", value: b.setAside, note: `${whole(b.savings)} savings · ${whole(b.forLater)} for later` },
    { label: "= Yours to spend", value: b.yoursToSpend, note: b.carried === 0 ? `${whole(b.spent)} spent so far` : `${Money.formatMoney(b.carried, { sign: true, decimals: false })} from other months` }
  ]
}

/** A month's own plan, and what's left of it. For a closed one, before its leftover and what changed since moved out of it. */
export const ownPlan = (h: Household, b: BudgetMonth): { readonly plan: Cents; readonly left: Cents } => {
  const closed = closing(h.budget, b.month)
  return { plan: Money.sum([b.yoursToSpend, closed?.leftover ?? Money.zero, b.sinceClosing]), left: closed?.leftover ?? b.left }
}

/** "$1,070 planned · $951 not planned yet" */
export const plannedWords = (planned: Cents, plan: Cents): Said => {
  const open = Money.subtract(plan, planned), all = `${whole(planned)} planned`
  return open < 0 ? said(`${all} · ${whole(less(open))} more than you have`, true) : said(open > 0 && planned > 0 ? `${all} · ${whole(open)} not planned yet` : all)
}

// ── Rows ────────────────────────────────────────────────────────────────────────────────────────────────────────────

/** "$212 spent · $60 to come" */
export const spentWords = ({ scheduled, spent }: { readonly spent: Cents; readonly scheduled: Cents }): ReadonlyArray<string> => [
  ...(spent === 0 ? [] : [`${whole(spent)} spent`]), ...(scheduled === 0 ? [] : [`${whole(scheduled)} to come`])
]

const cushionName = "Cushion"

export const rowWords = (row: PlanRow, parent: string | undefined): string => {
  const { categories, node } = row, spent = spentWords(row)
  return [
    ...(parent === undefined ? [] : [parent]), ...(categories.length > 1 ? [`${categories.length - 1} inside`] : []),
    ...(spent.length > 0 ? spent : [node.category.name === cushionName ? "For what you didn't see coming" : "Nothing yet"])
  ].join(" · ")
}

export const potWords = ({ balance, due, monthly, spentThisMonth }: Pot, thisMonth: Cents): Said => {
  const state = balance < 0 ? said(`${whole(less(balance))} more spent than set aside`, true)
    : balance === 0 && monthly === 0 && thisMonth === 0 && !due ? said("Nothing set aside yet")
    : !due ? said(`${whole(monthly)} a month`)
    : due.short === 0 ? said(`Due ${Days.monthDay(due.day)} · on track`)
    : said(`Due ${Days.monthDay(due.day)} · ${whole(due.short)} short.${due.needed === undefined ? "" : ` ${whole(due.needed)} a month would cover it.`}`, true)
  return spentThisMonth > 0 ? { ...state, text: `${state.text} · ${whole(spentThisMonth)} spent from it this month` } : state
}

/** Whether a month can still be planned and covered in. */
export const canChange = ({ month }: BudgetMonth, today: Day): boolean => month >= monthOf(today)
