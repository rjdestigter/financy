import { type BudgetMonth, type BudgetNode, closing, lastDayOf, monthOf, pace, type Pace } from "../../../contexts/budgeting/index.ts"
import { type Household, schedulingFacts } from "../../../contexts/household/index.ts"
import { isPaidForATerm } from "../../../contexts/billing/index.ts"
import { itemOccurrences, monthsApart, scheduledAmount } from "../../../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, Money } from "../../../shared-kernel/index.ts"
import { budgetFor } from "../../budget/budget.ts"
import { behindIn } from "../../budget/not-in-yet.ts"
import { estimatedAMonth } from "../../budget/forecast-lines.ts"
import { potsOf } from "../../budget/planning.ts"
import { outlook, sizeOf } from "../../household-forecast.ts"
import { inflationOf } from "../../looking-ahead.ts"
import { month } from "../arguments.ts"
import { howOften } from "../how-often.ts"
import { type Asked, dollars, shows, tool } from "../tool.ts"
import { iso, isoMonth, pathOf } from "../words.ts"

/* A month's budget, as the Budget screen shows it. */

const sections = { fixed: "billsAndFixed", dayToDay: "dayToDay", setAside: "setAside" } as const
const setBys = { bills: "the bills due this month", mortgage: "the mortgage schedule", pay: "pay statements" } as const

/** What's under a category counts in it, as on a row with everything inside it. */
const totals = (n: BudgetNode): { readonly planned: Cents; readonly spent: Cents; readonly scheduled: Cents } => {
  const inside = n.inside.map(totals), all = (of: "planned" | "scheduled" | "spent") => Money.sum([n[of], ...inside.map((i) => i[of])])
  return { planned: all("planned"), spent: all("spent"), scheduled: all("scheduled") }
}
const nodeOf = (n: BudgetNode): ReadonlyArray<object> => {
  const { planned, scheduled, spent } = totals(n)
  const inside = n.inside.flatMap(nodeOf)
  // Money spent under one and paid back under another comes to nothing, and is still there to see.
  if (planned === 0 && spent === 0 && scheduled === 0 && inside.length === 0) return []
  return [{
    category: n.category.name, budgeted: dollars(planned), spent: dollars(spent), stillToCome: dollars(scheduled), left: dollars(Money.cents(planned - spent - scheduled)),
    section: sections[n.section], budgetedFrom: n.setBy && setBys[n.setBy], inside: inside.length > 0 ? inside : undefined
  }]
}

const paceOf = ({ left, spent }: BudgetMonth, { daysLeft, expected, perWeek, status }: Pace, isBegun: boolean): object | undefined => {
  if (status.kind === "finished") return undefined
  const how = status.kind === "over" ? { status: "over", by: dollars(Money.negate(left)) }
    : status.kind === "fast" ? { status: "aheadOfPace", by: dollars(Money.subtract(spent, expected)), mostlyIn: status.mostly }
    : status.kind === "slow" ? { status: "underPace", by: dollars(Money.subtract(expected, spent)) }
    : status.kind === "onPace" || status.kind === "unclear" || status.kind === "nothingToSpend" ? { status: status.kind } : {}
  return { ...how, ...(isBegun ? { spentByTodayOnPace: dollars(expected), perWeekToEndOfMonth: dollars(perWeek), daysLeft } : {}) }
}

/** The next payment of each bill that pays for a term, also of one that's still to start, and what that comes to a month. */
const termBills = (h: Household, from: Day) => {
  const { calendar } = schedulingFacts(h), size = sizeOf(h, Days.addMonths(from, 24))
  return h.scheduling.items.flatMap((item) => {
    const months = monthsApart(item.schedule)
    if (item.flow.kind !== "expense" || months === undefined || !isPaidForATerm(item.schedule) || !item.isActive) return []
    const next = itemOccurrences(item, from, Days.addMonths(Days.latest(from, item.schedule.start), months + 1), calendar)[0]
    if (!next) return []
    const known = size(item, next), amount = known?.amount ?? scheduledAmount(item, next.nominal, inflationOf(h))
    return [{ day: next.actual, name: item.name, due: iso(next.actual), amount: dollars(amount), monthsInTerm: months, monthlySetAside: dollars(Money.rounded(amount / months)), frequency: howOften(item.schedule) }]
  }).toSorted((a, b) => a.day - b.day || (a.name < b.name ? -1 : 1)).map(({ day: _, ...bill }) => bill)
}

const forecastSpending = (h: Household, today: Day): object => {
  const { dayToDay: s } = outlook(h, today)
  if (!s) return { follows: "spendingEstimate", perMonth: dollars(estimatedAMonth(h, today)) }
  return {
    follows: "budget", leftThisMonth: dollars(s.leftOfPlans), ...(s.notPlanned > 0 ? { notPlannedYetPerMonth: dollars(s.notPlanned), notPlannedYetLeftThisMonth: dollars(s.notPlannedNow) } : {}),
    estimateFrom: s.firstMonthWithoutPlans === undefined ? undefined : isoMonth(s.firstMonthWithoutPlans), moreAtYourPace: s.paceExtra > 0 ? dollars(s.paceExtra) : undefined
  }
}

const notes = [
  "`forecastSpending` says what the cash flow forecast spends day to day: the budget's plans (what's left of this month's, then each month's), or the spending estimates on Scheduled when nothing is planned day to day. `notPlannedYetPerMonth` is what the plans don't cover of the estimates they replace, a month, which it still spends (`notPlannedYetLeftThisMonth` of it in the rest of this month). `estimateFrom` is the first later month with no plan of its own, which spends the estimates themselves. `moreAtYourPace` is what it adds when spending is ahead of pace.",
  "`yoursToSpend` is income less bills and fixed costs less what's set aside, plus what came from other months. `dayToDay.left` is that less day-to-day spending and what's still scheduled, both including what has no category yet.",
  "Each category's `section` says where the Budget screen shows it. A category's `left` is what's budgeted less spent less still to come.",
  "`statementsMissing`, when it's there, lists accounts whose imported statements stop before this month is all in. Payments due since then count as still expected or to come, and spending since then isn't known, so the month can't be called over or under plan yet.",
  "`cameInWithNoCategory` and `stillToComeInWithNoCategory` are money in that isn't counted as income, since nothing says what it is. When the pace is `unclear`, the month only looks over without it: don't call it over, and offer to file it or to give the scheduled item its category.",
  "Pots hold money set aside for irregular costs: `balance` is what's in one now, and `next` is the next scheduled payment from it."
]

const budget = ({ household: h, today }: Asked, shown: Day) => {
  const b = budgetFor(h, today)(shown), behind = closing(h.budget, shown) ? [] : behindIn(h, shown, today), closed = closing(h.budget, shown), terms = termBills(h, shown), tops = b.tops.map(totals)
  const all = (of: "planned" | "scheduled" | "spent"): number => dollars(Money.sum(tops.map((t) => t[of])))
  return shows({
    month: isoMonth(shown), today: iso(today),
    income: { received: dollars(b.received), stillExpected: dollars(b.expected), total: dollars(b.income) },
    billsAndFixed: { total: dollars(b.fixed), paid: dollars(b.fixedPaid) },
    setAside: {
      total: dollars(b.setAside), forLater: dollars(b.forLater), savings: b.saved.map((s) => ({ name: s.name, date: iso(s.day), amount: dollars(s.amount), moved: s.isDone })),
      pots: potsOf(h, shown, today).map((p) => ({
        category: pathOf(h, p.category.id), monthly: dollars(p.monthly), balance: dollars(p.balance), next: p.due && { amount: dollars(p.due.amount), due: iso(p.due.day), short: dollars(p.due.short) },
        monthlyToCoverIt: p.due?.needed === undefined ? undefined : dollars(p.due.needed)
      }))
    },
    yoursToSpend: dollars(b.yoursToSpend),
    dayToDay: { planned: dollars(b.planned), spent: dollars(b.spent), stillToCome: dollars(b.scheduled), left: dollars(b.left), notPlannedYet: dollars(b.unplanned) },
    budgeted: all("planned"), spent: all("spent"), stillToCome: all("scheduled"), categories: b.tops.flatMap(nodeOf), termBills: terms.length > 0 ? terms : undefined,
    fromOtherMonths: b.carried === 0 ? undefined : dollars(b.carried), changedSinceClosing: b.sinceClosing === 0 ? undefined : dollars(b.sinceClosing),
    spentWithNoCategory: b.unfiledSpent === 0 ? undefined : dollars(b.unfiledSpent), stillToComeWithNoCategory: b.unfiledScheduled === 0 ? undefined : dollars(b.unfiledScheduled),
    cameInWithNoCategory: b.unsortedReceived === 0 ? undefined : dollars(b.unsortedReceived), stillToComeInWithNoCategory: b.unsortedExpected === 0 ? undefined : dollars(b.unsortedExpected),
    statementsMissing: behind.length === 0 ? undefined : behind.map(({ account, through }) => ({ account: account.name, through: iso(through) })),
    closed: closed && { leftover: dollars(closed.leftover), wentTo: closed.destination }, pace: paceOf(b, pace(b, today), shown <= today && today <= lastDayOf(shown)), forecastSpending: forecastSpending(h, today), notes
  })
}

export const seeingBudget = {
  get_budget: tool("A month's budget as the app's Budget screen shows it: what's coming in, less bills and fixed costs and what's set aside (savings transfers and pots for irregular costs), is yours to spend day to day; how much of that is left, how spending is pacing, and for each category what's planned, spent so far, still to come this month (scheduled bills and payments) and left. Bills paid once a quarter, half year or year are listed in termBills with their next due date, full amount, and that amount spread over the months of the term (monthlySetAside); the forecast takes the full amount on the due date.", {
  month: month("yyyy-mm. This month when left out.")
}, (given, asked) => budget(asked, given.month ?? monthOf(asked.today)))
}
