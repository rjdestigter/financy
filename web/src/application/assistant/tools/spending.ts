import { Result } from "effect"
import { type Against, comparedWith, daysFrom, lengthOf, monthWith, type Period, type PeriodRow, topsOf, yearWith } from "../../../contexts/budgeting/index.ts"
import type { Household } from "../../../contexts/household/index.ts"
import { itemSpending } from "../../../contexts/purchases/index.ts"
import { type CategoryId, type Cents, type Day, Days, Money } from "../../../shared-kernel/index.ts"
import { groupsToday } from "../../account-view.ts"
import { type NotDealt, refuse } from "../../dealing.ts"
import { accountsIn, outByPayee, periodName, type Total, trendOf, type WhereItWent, whereItWent } from "../../where-it-went.ts"
import { day, type Given, month, oneOf, text, whole } from "../arguments.ts"
import { accountNamed, categoryNamed, maybe } from "../finding.ts"
import { type Asked, dollars, shows, tool } from "../tool.ts"
import { iso, isoMonth, mediumDate, pathOf } from "../words.ts"

/* Where the money went, as its screen counts it. */

/** The most payees, and the most items, listed. The rest are added up. */
const mostRows = 50

const takes = {
  month: month("yyyy-mm. This month when no month, year or dates are given."),
  year: whole("A calendar year, e.g. 2026, instead of a month.", 1900, 2199),
  from: day("yyyy-mm-dd, the first day of a run of days, instead of a month or a year."),
  through: day("yyyy-mm-dd, the last day of the run, counted too. Today when left out."),
  account: text("One account or card, by name. Every account when left out."),
  compareWith: oneOf(["previous", "yearEarlier", "nothing"], "What to set it against: previous (the month, the year or as many days just before; the default), yearEarlier (the same month or dates a year earlier; not for a year) or nothing."),
  category: text("A spending category, by name or path, to also get its last 12 months.")
}
type Sent = Given<typeof takes>

/** The month, the year or the run of days asked for, one of them only. */
const periodAsked = ({ from, month: inMonth, through, year }: Sent, today: Day): Result.Result<Period, NotDealt> => {
  if ([inMonth, year, from ?? through].filter((x) => x !== undefined).length > 1) return refuse("Give a `month`, a `year`, or `from` and `through`: only one of them.")
  if (through !== undefined && from === undefined) return refuse("`through` needs `from`, the first day to count.")
  if (from !== undefined && through !== undefined && through < from) return refuse(`\`through\` (${iso(through)}) is before \`from\` (${iso(from)}).`)
  const period = year !== undefined ? yearWith(Days.day(year, 1, 1)) : from !== undefined ? daysFrom(from, through ?? Days.latest(from, today)) : monthWith(inMonth ?? today)
  return period.first > today ? refuse(`${periodName(period)} hasn't come yet (today is ${mediumDate(today)}), and this shows what's recorded. get_calendar and get_budget show what's expected.`)
    : Result.succeed(period)
}

const againstBy = { previous: "before", yearEarlier: "yearBefore", nothing: "nothing" } as const satisfies Readonly<Record<string, Against>>

const spendingCategory = (h: Household, name: string): Result.Result<CategoryId, NotDealt> => Result.flatMap(categoryNamed(h, "category", name, { orArchived: true }), (id) =>
  topsOf(h.ledger.categories).isIncome(id) ? refuse(`“${pathOf(h, id)}” is an income category, and \`category\` is for spending. Money in is in \`moneyInByCategory\`.`) : Result.succeed(id))

const setAgainst = ({ before, now }: Total) => ({ amount: dollars(now), ...(before === undefined ? {} : { before: dollars(before), change: dollars(Money.subtract(now, before)) }) })
const minus = (a: Total, b: Total): Total => ({ now: Money.subtract(a.now, b.now), before: a.before === undefined || b.before === undefined ? undefined : Money.subtract(a.before, b.before) })
const row = (key: string) => (r: PeriodRow): object => ({ [key]: r.name, ...setAgainst({ now: r.amount, before: r.before }), inside: r.inside.length > 0 ? r.inside.map(row(key)) : undefined })
const sumOf = (rows: ReadonlyArray<PeriodRow>): Total => ({ now: Money.sum(rows.map((r) => r.amount)), before: rows.some((r) => r.before !== undefined) ? Money.sum(rows.map((r) => r.before ?? Money.zero)) : undefined })

const byMonth = (h: Household, { account, period }: WhereItWent, category: CategoryId, today: Day) => {
  const trend = trendOf(h, { of: { kind: "category", category, isGeneral: false, covers: new Set() } }, period, today, account)
  const of = (m: { readonly month: Day; readonly spent: Cents }) => ({ month: isoMonth(m.month), amount: dollars(m.spent) })
  return trend && {
    category: pathOf(h, category), months: trend.months.map((m) => ({ ...of(m), soFar: m.isGoingOn || undefined })),
    averageOfFinishedMonths: trend.average && dollars(trend.average), sameMonthAYearEarlier: trend.yearBefore && of(trend.yearBefore)
  }
}

const notesOf = (w: WhereItWent, { accountName, hasItems, isLeftOut, isNoneRecorded, today }: {
  readonly accountName: string | undefined; readonly hasItems: boolean; readonly isLeftOut: boolean; readonly isNoneRecorded: boolean; readonly today: Day
}): ReadonlyArray<string> => {
  const { against, period } = w, name = periodName(period)
  return [
    ...(w.out.length > 0 || w.in.length > 0 ? [] : [isNoneRecorded
      ? "No transactions are recorded yet. They come in with statements: the person drops the bank's file on the app, or an assistant adds one with add_statement."
      : `Nothing is recorded for ${accountName ?? "any account"} in ${name}${against ? ` or ${periodName(against)}` : ""}.`]),
    "Only what's recorded is counted, so a stretch whose statements aren't in yet looks low. Moves between the person's own accounts, card payments included, aren't counted.",
    ...(against ? ["`before` is the same figure for `comparedWith`, and `change` is `amount` less `before`."] : []),
    ...(against && period.last > today && period.kind !== "days" ? [`${name} isn't over, and it's set against the whole of ${periodName(against)}, as on the screen.`] : []),
    "Money back, like a refund, comes off what was spent: a negative amount means more came back than went out.",
    ...(hasItems ? ["Items come from the lines on receipts and split transactions, before tax, so they don't add up to money out."] : []),
    ...(isLeftOut ? [`Only the ${mostRows} largest are listed by payee and by item. \`leftOut\` counts and adds up the rest; a shorter period or one account lists more of them.`] : [])
  ]
}

const spending = (sent: Sent, { household: h, today }: Asked) => Result.gen(function*() {
  const period = yield* periodAsked(sent, today), how = sent.compareWith ?? "previous"
  if (how === "yearEarlier" && period.kind === "year") return yield* refuse("A year is set against the year before: use `compareWith` previous, or leave it out.")
  const account = yield* maybe(sent.account, (name) => accountNamed(h, name)), category = yield* maybe(sent.category, (name) => spendingCategory(h, name))
  const against = comparedWith(period, againstBy[how]), w = whereItWent(h, period, against, account?.id)
  const payees = outByPayee(h, w), items = itemSpending(h.ledger, h.purchases.catalogue ?? [], period.first, period.last, account?.id), morePayees = payees.slice(mostRows), moreItems = items.items.slice(mostRows)
  const isLeftOut = morePayees.length > 0 || moreItems.length > 0
  const described = (p: Period) => ({ name: periodName(p), from: iso(p.first), through: iso(p.last), days: lengthOf(p), soFar: p.last > today || undefined })
  return yield* shows({
    today: iso(today), period: described(period), comparedWith: against && described(against), account: account?.name ?? "every account",
    moneyIn: setAgainst(w.cameIn), moneyOut: setAgainst(w.wentOut), leftOver: setAgainst(minus(w.cameIn, w.wentOut)),
    spendingByCategory: w.out.map(row("category")), spendingByPayee: payees.slice(0, mostRows).map(row("payee")),
    spendingByItem: items.items.slice(0, mostRows).map(({ bought, item, returned, spent }) => ({ item: item.name, amount: dollars(spent), timesBought: bought, timesReturned: returned || undefined })),
    linesWithNoItem: dollars(items.notInCatalogue), moneyInByCategory: w.in.map(row("category")),
    accountsWithActivity: accountsIn(h, [period, ...(against ? [against] : [])], groupsToday(h, today).flatMap((g) => g.accounts).map((a) => a.account)).map((a) => a.name),
    categoryByMonth: category && byMonth(h, w, category, today),
    leftOut: isLeftOut ? {
      payees: morePayees.length > 0 ? { count: morePayees.length, ...setAgainst(sumOf(morePayees)) } : undefined,
      items: moreItems.length > 0 ? { count: moreItems.length, amount: dollars(Money.sum(moreItems.map((i) => i.spent))) } : undefined
    } : undefined,
    notes: notesOf(w, { accountName: account?.name, today, isLeftOut, hasItems: items.items.length > 0 || items.notInCatalogue !== 0, isNoneRecorded: h.ledger.entries.length === 0 })
  })
})

export const seeingSpending = { get_spending: tool("Where the money went, as the app's Where it went screen shows it, to answer \"where did my money go?\", \"what do I spend most on?\" or \"how much did I spend at that store?\". For a month, a year or a run of days: money in, money out and what was left over, spending by category (with the categories inside each), by payee and by catalogue item, and where money in came from, each largest first and set against an earlier period. For every account or just one. With `category`, also that category's spending month by month. It counts what's recorded, not what's expected (get_calendar and get_budget show that).", takes, spending) }
