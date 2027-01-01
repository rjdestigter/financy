import {
  balanceAt, canMark, firstDayBelow, type Forecast, type ForecastItem, itemsFor, type LowPoint, lowPoint
} from "../contexts/forecast/index.ts"
import { lastDayOf, monthOf } from "../contexts/budgeting/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { type Account, type AccountKind, findAccount, register } from "../contexts/ledger/index.ts"
import { payoffSchedule } from "../contexts/mortgage/index.ts"
import { businessCalendar } from "../contexts/calendar/index.ts"
import { type AccountId, type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { groupTotal, mainAccount } from "./account-view.ts"
import { estimatedAMonth } from "./budget/forecast-lines.ts"
import { colourKey } from "./colour.ts"
import { type Choices, choicesFor } from "./dealing.ts"
import { notCounted, outlook } from "./household-forecast.ts"
import { usualEnd } from "./looking-ahead.ts"

/* "Will chequing hold?", then what needs doing today. */

/** An expected movement as a list across accounts shows it. */
export interface Expected {
  readonly item: ForecastItem
  /** Missing for the main account's own. */
  readonly accountName: string | undefined
  /** The colour key of what it's for: missing for a transfer, "" when nothing says. */
  readonly colour: string | undefined
  readonly choices: Choices
}

export interface Headline {
  readonly low: LowPoint
  /** How far ahead was looked. */
  readonly days: number
  /** Whether this month is fine, and if it isn't or a later day isn't, when: "December stays above your $500 alert. Jan 12 dips to $420." */
  readonly answer: Answer
  /** Why it gets that low, in sentences. */
  readonly why: string
  /** The first later day it ends below zero, and whether extra mortgage payments come out of it before then. */
  readonly belowZero: { readonly day: Day; readonly withExtras: boolean } | undefined
}

export interface Glance {
  readonly label: string
  readonly value: string
  readonly note?: string
}

export interface Overview {
  readonly account: Account
  readonly balance: Cents
  readonly headline: Headline
  readonly nextPay: ForecastItem | undefined
  /** Due today or late, and there to be confirmed. */
  readonly due: ReadonlyArray<Expected>
  readonly nextDue: ForecastItem | undefined
  readonly comingUp: ReadonlyArray<{ readonly day: Day; readonly items: ReadonlyArray<Expected> }>
  readonly glance: ReadonlyArray<Glance>
  readonly notCounted: ReadonlyArray<string>
}

// ── The lowest point ────────────────────────────────────────────────────────────────────────────────────────────────

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })
/** In whole dollars, unless it's only cents: those aren't nothing. */
const nearly = (c: Cents): string => (c !== 0 && Math.abs(c) < 100 ? Money.formatMoney(c) : whole(c))
const words = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
const count = (n: number): string => words[n] ?? String(n)
const list = (parts: ReadonlyArray<string>): string => new Intl.ListFormat("en").format(parts)

/** What takes this much or more in the days up to the lowest is named. */
const worthNaming = 20_000
const daysBefore = 8

const largeOnes = (f: Forecast, account: AccountId, low: LowPoint): ReadonlyArray<string> => {
  const large = itemsFor(f, account).filter((i) => i.item.day > low.day - daysBefore && i.item.day <= low.day && i.amount <= -worthNaming)
  return [...Map.groupBy(large, (i) => i.item.name)]
    .map(([name, all]) => ({ name, times: all.length, day: all[0]!.item.day, total: Money.negate(Money.sum(all.map((i) => i.amount))) }))
    .toSorted((a, b) => b.total - a.total)
    .slice(0, 3)
    .toSorted((a, b) => a.day - b.day)
    .map(({ day, name, times, total }) =>
      times === 1 ? `${name} ${whole(total)} on ${Days.shortDate(day)}` : `${count(times)} ${name}s totalling ${whole(total)}`)
}

const isPay = ({ amount, item }: { readonly amount: Cents; readonly item: ForecastItem }): boolean => amount > 0 && !item.isTransfer

const whySoLow = (f: Forecast, { id, lowBalanceAlert: alert }: Account, low: LowPoint): string => {
  const against = alert === undefined ? [] : [
    low.balance < alert
      ? `That's ${nearly(Money.subtract(alert, low.balance))} under your ${whole(alert)} alert.`
      : `${nearly(Money.subtract(low.balance, alert))} above your ${whole(alert)} alert.`
  ]
  const large = low.day > f.today ? largeOnes(f, id, low) : []
  const pay = itemsFor(f, id).find((i) => isPay(i) && i.item.day > low.day)?.item
  const before = pay ? `, before ${pay.name} pays on ${Days.shortDate(pay.day)}` : ""
  return [...against, ...(large.length === 0 ? [] : [`It reaches that after ${list(large)}${before}.`])].join(" ")
}

/** Whether it's enough, and the day it isn't. */
export interface Answer {
  readonly says: string
  readonly day?: Day
}

/** This month and the days after it each get a word, so that it agrees with what the budget says of the month. */
const answerOf = (f: Forecast, { id, lowBalanceAlert: alert }: Account, low: LowPoint, days: number): Answer => {
  const floor = alert ?? Money.zero, line = alert === undefined ? "$0" : `your ${whole(alert)} alert`, month = Days.monthName(f.today), ends = Days.addDays(f.today, days)
  const left = lastDayOf(monthOf(f.today)) - f.today, soon = lowPoint(f, id, Math.min(left, days))
  const above = ({ balance }: LowPoint) => (balance > floor ? `above ${line}` : `at ${line} or above`)
  const isLater = low.day > f.today + left, first = firstDayBelow(f, id, floor)
  if (low.balance >= floor || soon === undefined || first === undefined) return { says: days <= left ? `It stays ${above(low)} until ${Days.monthDay(ends)}.` : `${month} stays ${above(low)}, and so do the days until ${Days.monthDay(ends)}.` }
  // A few cents under it is still under it.
  const dip = whole(low.balance) === whole(floor) ? Money.formatMoney(low.balance) : nearly(low.balance)
  if (soon.balance >= floor) return { says: `${month} stays ${above(soon)}. ${Days.monthDay(low.day)} dips to ${dip}.`, day: low.day }
  const now = first === f.today ? `It's under ${line} today already.` : `${month} dips under ${line} on ${Days.monthDay(first)}.`
  return { says: isLater ? `${now} ${Days.monthDay(low.day)} is lower still.` : now, day: first === f.today ? low.day : first }
}

const headline = (f: Forecast, account: Account, days: number, until: Day): Headline | undefined => {
  const low = lowPoint(f, account.id, days, account.lowBalanceAlert)
  if (!low) return undefined
  const below = firstDayBelow(f, account.id, Money.zero)
  return {
    low, days, why: whySoLow(f, account, low), answer: answerOf(f, account, low, days),
    belowZero: below === undefined || below <= f.today || below > until ? undefined : {
      day: below,
      withExtras: f.items.some((i) => i.source.kind === "mortgageExtra" && i.account === account.id && i.day <= below)
    }
  }
}

// ── What's expected ─────────────────────────────────────────────────────────────────────────────────────────────────

/** There to be confirmed: a real payment, not an estimate or interest. */
const isToConfirm = (item: ForecastItem): boolean => !item.isEstimate && canMark(item)

const expectedIn = (h: Household, main: Account, today: Day) => {
  const colour = colourKey(h.ledger.categories)
  return (item: ForecastItem): Expected => ({
    item,
    accountName: item.account === main.id ? undefined : findAccount(h.ledger, item.account)?.name,
    colour: colour(item.category, item.isTransfer),
    choices: choicesFor(h, item, today)
  })
}

const twoWeeks = 14
const mostComingUp = 16

/** The next two weeks, a day at a time. A real charge on a card is left out: what matters is when the card is paid. */
const comingUp = (h: Household, f: Forecast, expected: (i: ForecastItem) => Expected): Overview["comingUp"] => {
  const cards = new Set(h.ledger.accounts.filter((a) => a.kind === "creditCard").map((a) => a.id))
  const items = f.items
    .filter((i) => i.day <= f.today + twoWeeks && !i.hasLeft && !(cards.has(i.account) && !i.isEstimate) && !(i.day === f.today && isToConfirm(i)))
    .slice(0, mostComingUp)
  return [...Map.groupBy(items, (i) => i.day)].map(([day, all]) => ({ day, items: all.map(expected) }))
}

// ── At a glance ─────────────────────────────────────────────────────────────────────────────────────────────────────

/** "2 yrs 3 mo" */
const inYears = (months: number): string => {
  const years = Math.floor(months / 12), rest = months % 12
  return [years > 0 ? `${years} yr${years === 1 ? "" : "s"}` : "", rest > 0 ? `${rest} mo` : ""].filter((x) => x).join(" ")
}
const monthsBetween = (from: Day, to: Day): number => {
  const a = Days.civil(from), b = Days.civil(to)
  return (b.year - a.year) * 12 + b.month - a.month
}

const mortgageFree = ({ daysOff, mortgage }: Household): ReadonlyArray<Glance> => {
  if (!mortgage) return []
  const calendar = businessCalendar(daysOff)
  const day = payoffSchedule(mortgage, calendar).payoffDay
  if (day === undefined) return []
  const without = payoffSchedule(mortgage, calendar, { extras: false }).payoffDay
  const early = without === undefined ? 0 : monthsBetween(day, without)
  return [{ label: "Mortgage-free", value: Days.monthYear(day), ...(early > 0 ? { note: `${inYears(early)} early` } : {}) }]
}

const glance = (h: Household, f: Forecast): ReadonlyArray<Glance> => {
  const of = (...kinds: ReadonlyArray<AccountKind>) =>
    h.ledger.accounts.filter((a) => kinds.includes(a.kind)).map((a) => ({ name: a.name, balance: balanceAt(f, a.id, f.today) ?? Money.zero }))
  const total = (all: ReturnType<typeof of>): Cents => Money.sum(all.map((a) => a.balance))
  const investments = of("investment"), home = of("asset"), spending = f.dayToDay
  const payers = [...new Set(h.ledger.accounts.flatMap((a) => (a.kind === "creditCard" && a.paidFrom ? [findAccount(h.ledger, a.paidFrom)?.name] : [])))].filter((n) => n !== undefined)
  return [
    { label: "Cash on hand", value: whole(total(of("chequing", "savings", "cash"))) },
    ...(investments.length === 0 ? [] : [{
      label: "Investments", value: whole(total(investments)), note: investments.map((a) => `${a.name} ${whole(a.balance)}`).join(" · ")
    }]),
    ...(home.length === 0 ? [] : [{ label: "Home & assets", value: whole(total(home)), note: "Your estimate" }]),
    { label: "Credit cards owed", value: whole(groupTotal(true, of("creditCard"))), ...(payers.length > 0 ? { note: `Paid from ${payers.join(", ")}` } : {}) },
    spending ? { label: "Day-to-day spending", value: `${whole(Money.add(spending.planned, spending.notPlanned))}/mo`, note: spending.notPlanned > 0 ? "Your plan, and the rest of your estimate" : "Your budget's plan" }
      : { label: "Day-to-day spending", value: `≈ ${whole(estimatedAMonth(h, f.today))}/mo`, note: "Your estimate" },
    ...mortgageFree(h)
  ]
}

// ── All of it ───────────────────────────────────────────────────────────────────────────────────────────────────────

/** Undefined without a chequing account to follow. */
export const overview = (h: Household, today: Day): Overview | undefined => {
  const account = mainAccount(h)
  if (!account) return undefined
  const f = outlook(h, today)
  const top = headline(f, account, h.preferences.lookAheadDays, usualEnd(h, today))
  if (!top) return undefined
  const expected = expectedIn(h, account, today)
  return {
    account,
    balance: balanceAt(f, account.id, today) ?? Money.zero,
    headline: top,
    nextPay: itemsFor(f, account.id).find((i) => isPay(i) && i.item.day >= today)?.item,
    due: f.items.filter((i) => i.day === today && isToConfirm(i)).map(expected),
    nextDue: f.items.find((i) => i.day > today && isToConfirm(i)),
    comingUp: comingUp(h, f, expected),
    glance: glance(h, f),
    notCounted: notCounted(h)
  }
}

// ── The balance chart ───────────────────────────────────────────────────────────────────────────────────────────────

export interface BalancePoint {
  readonly day: Day
  readonly balance: Cents
}

export interface BalanceLine {
  /** What the bank's statements said, joined to today. Empty when they say nothing of the days before. */
  readonly past: ReadonlyArray<BalancePoint>
  readonly ahead: ReadonlyArray<BalancePoint>
  readonly low: LowPoint | undefined
  readonly itemsOn: (day: Day) => ReadonlyArray<{ readonly name: string; readonly amount: Cents }>
}

const pastDays = 30

export const balanceLine = (h: Household, account: Account, today: Day, days: number): BalanceLine => {
  const f = outlook(h, today)
  const ahead = (f.daily.get(account.id) ?? []).slice(0, days + 1).map((balance, i) => ({ day: Days.addDays(today, i), balance: Money.cents(balance) }))
  // The last one the bank printed each day.
  const printed = new Map(register(h.ledger).flatMap((r) =>
    r.account === account.id && r.posting.bank?.balance !== undefined && r.day >= today - pastDays && r.day < today
      ? [[r.day, r.posting.bank.balance] as const] : []))
  const past = [...printed].map(([day, balance]) => ({ day, balance })).toSorted((a, b) => a.day - b.day)
  return {
    past: past.length > 0 && ahead[0] ? [...past, ahead[0]] : [],
    ahead,
    low: lowPoint(f, account.id, days, account.lowBalanceAlert),
    itemsOn: (day) => itemsFor(f, account.id).filter((i) => i.item.day === day).map((i) => ({ name: i.item.name, amount: i.amount }))
  }
}
