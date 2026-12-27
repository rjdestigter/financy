import { firstDayBelow, lowPoint } from "../../../contexts/forecast/index.ts"
import { kindName } from "../../../contexts/importing/index.ts"
import { type Account, isCash, isDebt, isValuedByHand } from "../../../contexts/ledger/index.ts"
import { type Cents, type Day, Days, Money } from "../../../shared-kernel/index.ts"
import { groupsToday } from "../../account-view.ts"
import { refuse } from "../../dealing.ts"
import { outlook } from "../../household-forecast.ts"
import { type Movement, period } from "../../period.ts"
import { day } from "../arguments.ts"
import { type Asked, dollars, nothing, shows, tool } from "../tool.ts"
import { accountName, iso, pathOf } from "../words.ts"

/* What the household has, now and on other days, as Overview and the Calendar show it. */

/** The most days told of at once. */
const mostDays = 93

const maybe = (amount: Cents | undefined): number | undefined => (amount === undefined ? undefined : dollars(amount))
const weekdayOf = (d: Day): string => Days.longDate(d).split(",")[0]!

const balances = ({ household: h, today }: Asked) => {
  const f = outlook(h, today), now = period(h, today, today, today), { lookAheadDays } = h.preferences
  const cash = (a: Account) => {
    const { lowBalanceAlert: alert } = a, low = lowPoint(f, a.id, lookAheadDays, alert), below = firstDayBelow(f, a.id, Money.zero)
    return {
      countedInCashOnHand: a.includeInCash, alert: alert ? dollars(alert) : undefined,
      lowestInLookAhead: low && { date: iso(low.day), balance: dollars(low.balance), belowAlert: low.isBelowAlert, belowZero: low.balance < 0 },
      firstDayBelowZero: below !== undefined && below > today ? iso(below) : undefined
    }
  }
  const groups = groupsToday(h, today)
  return shows({
    today: iso(today),
    accounts: groups.flatMap((g) => g.accounts).map(({ account: a, balance }) => ({
      name: a.name, kind: kindName[a.kind], balance: dollars(balance), owed: isDebt(a) ? dollars(Money.cents(Math.max(-balance, 0))) : undefined,
      valueAsOf: isValuedByHand(a) ? iso(a.known.day) : undefined, waitingForItsFirstBalance: a.waitingForBalance, ...(isCash(a) ? cash(a) : {})
    })),
    cashOnHand: maybe(now.cash.closing), owedOnCards: dollars(Money.sum(groups.flatMap((g) => g.accounts).flatMap(({ account, balance }) => (account.kind === "creditCard" && balance < 0 ? [Money.negate(balance)] : [])))),
    netWorth: maybe(now.netWorth.closing), lookAheadDays, forecastRates: h.preferences.rateScenario ?? "expected"
  })
}

/** What one category gets of a movement is one figure, however many lines it's in. */
const filedIn = (asked: Asked, { counted }: Movement) => {
  const by = [...Map.groupBy(counted.flatMap(({ amount, category }) => (category === undefined ? [] : [{ amount, category }])), (c) => c.category)]
    .map(([category, parts]) => ({ category: pathOf(asked.household, category), amount: dollars(Money.sum(parts.map((p) => p.amount))) }))
  return by.length > 1 ? { split: by } : { category: by[0]?.category }
}

/** The id other tools find it by. */
const idOf = (m: Movement): string | undefined => (m.kind === "recorded" ? m.row : m.kind === "expected" || m.kind === "skipped" ? m.item.id : undefined)

const calendar = ({ from: first, through: last }: { readonly from: Day | undefined; readonly through: Day | undefined }, asked: Asked) => {
  const { household: h, today } = asked, from = first ?? today, through = last ?? from, days = through - from + 1
  if (days < 1) return refuse(`\`through\` (${iso(through)}) is before \`from\` (${iso(from)}).`)
  if (days > mostDays) return refuse(`That's ${days} days. Ask for ${mostDays} or fewer at a time.`)
  const p = period(h, from, through, today), otherSide = (m: Movement) => m.changes.find((c) => c.account !== m.account)
  const movements = p.movements.map((m) => {
    const to = otherSide(m), item = m.kind === "expected" || m.kind === "skipped" ? m.item : undefined
    return {
      id: idOf(m), date: iso(m.day), weekday: weekdayOf(m.day), name: m.name, account: accountName(h, m.account), amount: dollars(m.amount),
      status: m.kind === "arrived" || m.kind === "corrected" ? "recorded" : m.kind, detail: m.detail || undefined, toAccount: to && accountName(h, to.account),
      betweenOwnAccounts: m.isTransfer || undefined, growth: item?.source.kind === "growth" || undefined, pay: m.isPay || undefined,
      estimate: item?.isEstimate || undefined, late: item?.isLate || undefined, ...filedIn(asked, m)
    }
  })
  const notes = [
    ...(p.when === "past" ? [] : ["Expected items and balances after today are the app's forecast, not certain."]),
    ...(p.notCounted.length > 0 ? [`Not counted in the forecast yet: ${p.notCounted.join("; ")}.`] : []),
    ...(p.forecastEnds === undefined ? [] : [`The forecast ends on ${iso(p.forecastEnds)}; days after that aren't included.`]),
    ...(p.accounts.some((a) => a.isApproximate) ? ["A balance marked approximate is worked back from the account's last update and leaves out changes in its value in between."] : []),
    ...(movements.some((m) => m.betweenOwnAccounts || m.growth) ? ["Moves between the user's own accounts and growth aren't counted in money in, money out or spending."] : [])
  ]
  return shows({
    from: iso(from), through: iso(through), today: iso(today), fromWeekday: weekdayOf(from), when: { past: "past", now: "includes today", ahead: "future" }[p.when],
    moneyIn: dollars(p.moneyIn), moneyOut: dollars(p.moneyOut), net: dollars(Money.subtract(p.moneyIn, p.moneyOut)),
    balances: p.accounts.map(({ account, closing, isApproximate, opening }) => ({
      account: account.name, kind: kindName[account.kind], start: maybe(opening), end: maybe(closing),
      change: opening === undefined || closing === undefined ? undefined : dollars(Money.subtract(closing, opening)),
      unknown: opening === undefined || closing === undefined || undefined, approximate: isApproximate || undefined
    })),
    movements, spending: p.spending.map(({ amount, name }) => ({ category: name, amount: dollars(amount) })),
    lowPoints: p.lows.map(({ account, balance, day }) => ({ account: account.name, date: iso(day), balance: dollars(balance), alert: maybe(account.lowBalanceAlert) })),
    daysSomethingCantBePaid: p.shortDays.length > 0 ? p.shortDays.map(iso) : undefined,
    cashOnHand: { start: maybe(p.cash.opening), end: maybe(p.cash.closing) },
    days: days === 1 ? undefined : p.days.map((d) => ({
      date: iso(d.day), weekday: weekdayOf(d.day), moneyIn: dollars(d.moneyIn), moneyOut: dollars(d.moneyOut), cashAtEndOfDay: maybe(d.cash), low: d.isLow || undefined, payday: d.hasPay || undefined
    })),
    notes: notes.length > 0 ? notes : undefined
  })
}

export const seeingBalances = {
  get_balances: tool("Every account's balance today (a debt is negative, with `owed` as the positive figure), cash on hand, what's owed on cards and net worth. For each chequing, savings and cash account: its alert, its lowest point in the app's look-ahead window and whether that's below the alert or below zero.", nothing, (_, asked) => balances(asked)),
  get_calendar: tool("A day, a week or any stretch up to 93 days, past or future, as the app's Calendar screen shows it: each account's balance going in and coming out, everything recorded or expected in between (its id for the tools that act on one, account, amount, category, and whether it's an estimate, late or skipped), money in and out, spending by category, cash at the end of each day, and any day a cash account drops below its alert. Days after today come from the app's forecast, up to 20 years out. Use it for \"what's going out next week?\" or \"what will chequing be on the 15th?\".", {
  from: day("yyyy-mm-dd, the first day. Today when left out."),
  through: day("yyyy-mm-dd, the last day. The same day as `from` when left out.")
}, calendar)
}
