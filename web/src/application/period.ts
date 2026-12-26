import { balanceAt, type Forecast, type ForecastItem, madeOf } from "../contexts/forecast/index.ts"
import { type Household, paidByJobs } from "../contexts/household/index.ts"
import {
  type Account, accountGroups, balancesEachDay, balancesOn, findAccount, isCash, isImported, isValuedByHand, lineage, moneyInOrOut, register, runsLow
} from "../contexts/ledger/index.ts"
import { payoffSchedule } from "../contexts/mortgage/index.ts"
import { businessCalendar } from "../contexts/calendar/index.ts"
import { type AccountId, type CategoryId, type Cents, type Day, Days, type EntryId, Money, remembered, type RowId } from "../shared-kernel/index.ts"
import { groupTotal } from "./account-view.ts"
import { lateWords } from "./cash-flow.ts"
import { colourKey } from "./colour.ts"
import { type Choices, choicesFor } from "./dealing.ts"
import { notCounted, outlook } from "./household-forecast.ts"

/*
 * A stretch of days at a glance, past or ahead: what each account goes in and comes out with, what moved it, and where the
 * money went. The one place this is worked out, for every screen and for an assistant.
 */

export interface AccountOver {
  readonly account: Account
  /** At the end of the day before. */
  readonly opening: Cents | undefined
  /** At the end of the last day. */
  readonly closing: Cents | undefined
  /** From before the account's value was last told, so what it did in between isn't in it. */
  readonly isApproximate: boolean
  readonly isLow: boolean
}

export interface GroupOver {
  readonly name: string
  /** What's in it is owed, and shown as a positive amount. */
  readonly isOwed: boolean
  readonly total: Cents | undefined
  readonly accounts: ReadonlyArray<AccountOver>
}

/** What one thing did to one account. */
export interface Change {
  readonly account: AccountId
  readonly amount: Cents
}

interface Moved {
  readonly key: string
  readonly day: Day
  readonly name: string
  readonly detail: string
  /** The one it's told from: where money left, for a transfer. */
  readonly account: AccountId
  /** Signed for that account. */
  readonly amount: Cents
  /** Every account it changes. Together with an opening balance they come to the closing one. */
  readonly changes: ReadonlyArray<Change>
  /** What of it is money in or out: nothing for a move between accounts or growth, only what's filed for a transfer. */
  readonly counted: ReadonlyArray<{ readonly amount: Cents; readonly category: CategoryId | undefined }>
  readonly isTransfer: boolean
  /** The other side's day, where that's another one. */
  readonly arrivesOn?: Day
  readonly isPay: boolean
  /** The colour key of what it's for: missing for a transfer, "" when nothing says. */
  readonly colour: string | undefined
}
/** What moved an account's balance, or is expected to. */
export type Movement =
  | Moved & { readonly kind: "recorded"; readonly row: RowId; readonly isImported: boolean }
  /** A difference with a balance set by hand. */
  | Moved & { readonly kind: "corrected" }
  /** A card's payment that isn't recorded, but that the paying account's balance has in it: the card owes less by it. */
  | Moved & { readonly kind: "arrived" }
  | Moved & { readonly kind: "expected" | "skipped"; readonly item: ForecastItem; readonly choices: Choices }

export interface DayOver {
  readonly day: Day
  readonly moneyIn: Cents
  readonly moneyOut: Cents
  /** How many things, not counting what's skipped. */
  readonly count: number
  /** All of them move money between accounts here. Growth and a corrected balance don't. */
  readonly isAllTransfers: boolean
  readonly hasPay: boolean
  /** At its end, in the accounts counted as cash on hand. */
  readonly cash: Cents | undefined
  /** One of those ends it below its alert, or below zero. */
  readonly isLow: boolean
}

export interface Spent {
  /** The top category. Missing for what's under none. */
  readonly category: CategoryId | undefined
  readonly name: string
  readonly colour: string | undefined
  readonly amount: Cents
}

export interface Low {
  readonly account: Account
  readonly day: Day
  readonly balance: Cents
}

/** A total at the start and the end. Missing when a balance in it isn't known. */
export interface TotalOver {
  readonly opening: Cents | undefined
  readonly closing: Cents | undefined
}

export interface Period {
  readonly start: Day
  readonly end: Day
  readonly when: "past" | "now" | "ahead"
  readonly accounts: ReadonlyArray<AccountOver>
  readonly groups: ReadonlyArray<GroupOver>
  readonly movements: ReadonlyArray<Movement>
  readonly days: ReadonlyArray<DayOver>
  readonly lows: ReadonlyArray<Low>
  readonly moneyIn: Cents
  readonly moneyOut: Cents
  readonly spending: ReadonlyArray<Spent>
  readonly cash: TotalOver
  readonly netWorth: TotalOver
  /** Days something has to be paid that no account of the household can. */
  readonly shortDays: ReadonlyArray<Day>
  /** What its forecast leaves out so far, when some of it is forecast. */
  readonly notCounted: ReadonlyArray<string>
  /** Where the forecast ends, when that's before this does. */
  readonly forecastEnds: Day | undefined
}

// ── Balances ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** What's owed on the mortgage after its payments up to a day. Before its own known balance, that one. */
const mortgageOwed = ({ daysOff, mortgage }: Household) => {
  if (!mortgage) return undefined
  const { rows } = payoffSchedule(mortgage, businessCalendar(daysOff))
  return (day: Day): Cents => Money.negate(rows.findLast((r) => r.day <= day)?.balance ?? mortgage.balance)
}

/** Card payments only the paying account's balance knows of. */
const arrivedIn = ({ inBalance }: Forecast): ReadonlyArray<ForecastItem> => inBalance.filter((i) => i.source.kind === "cardPayment" && i.hasLeft)

type Balances = ReadonlyMap<AccountId, ReadonlyArray<Cents | undefined>>

/** At the end of each day: what the ledger says before today, and the forecast from then on. */
const balancesOver = (h: Household, f: Forecast, from: Day, through: Day): Balances => {
  const { today } = f, now = balancesOn(h.ledger, today)
  const past = balancesEachDay(h.ledger, from, Days.earliest(through, Days.addDays(today, -1)))
  const owed = from < today ? mortgageOwed(h) : undefined
  const openings = new Map(h.ledger.entries.flatMap((e) => (e.kind === "opening" ? [[e.account, e.amount] as const] : [])))
  const arrived = arrivedIn(f)
  return new Map(h.ledger.accounts.map((a) => {
    const paid = arrived.filter((i) => i.to === a.id)
    const recorded = (day: Day): Cents | undefined => {
      const balance = past.get(a.id)?.[day - from]
      return balance === undefined ? undefined : Money.sum([balance, ...paid.filter((i) => i.day <= day).map((i) => Money.negate(i.amount))])
    }
    const before = (day: Day): Cents | undefined =>
      owed && a.id === h.mortgage?.accountID ? owed(day)
        // What an investment or a home is worth was about its first value before that was known.
        : recorded(day) ?? (isValuedByHand(a) ? openings.get(a.id) : undefined)
    const ahead = (day: Day): Cents | undefined => day > f.through ? undefined : balanceAt(f, a.id, day) ?? now.get(a.id)
    return [a.id, Array.from({ length: through - from + 1 }, (_, i) => {
      const day = Days.addDays(from, i)
      return day < today ? before(day) : ahead(day)
    })] as const
  }))
}

const totalOf = (of: ReadonlyArray<Cents | undefined>): Cents | undefined =>
  of.every((b) => b !== undefined) ? Money.sum(of) : undefined

// ── What moved ──────────────────────────────────────────────────────────────────────────────────────────────────────

const joined = (...words: ReadonlyArray<string | undefined>): string => words.filter((w) => w).join(" · ")

/** The words a movement gets in a list across accounts. */
const describing = (h: Household) => {
  const names = new Map(h.ledger.categories.map((c) => [c.id, c.name])), colour = colourKey(h.ledger.categories)
  const account = (id: AccountId): string => findAccount(h.ledger, id)?.name ?? "an account"
  const filed = (parts: ReadonlyArray<{ readonly category?: CategoryId | undefined }>): string => {
    const all = [...new Set(parts.flatMap((p) => (p.category === undefined ? [] : [names.get(p.category) ?? ""])).filter((n) => n))]
    return `${all.slice(0, 3).join(", ")}${all.length > 3 ? "…" : ""}`
  }
  /** "Everyday Chequing → Rainy Day · Savings · a note" */
  const about = (from: AccountId, to: AccountId | undefined, parts: Parameters<typeof filed>[0], isTransfer: boolean, note: string, late?: string): string => {
    const where = to === undefined ? account(from) : `${account(from)} → ${account(to)}`
    const what = isTransfer ? (to === undefined ? "Transfer" : "") : filed(parts)
    // "Everyday Chequing → Car loan · Car loan" says it twice.
    return late ? joined(where, late) : joined(where, where.endsWith(what) ? undefined : what, note)
  }
  return { about, colour }
}

const byDayThenKind = { recorded: 0, corrected: 0, arrived: 0, expected: 1, skipped: 2 } as const
const inOrder = (a: Movement, b: Movement): number =>
  a.day - b.day || byDayThenKind[a.kind] - byDayThenKind[b.kind] || Number(a.amount <= 0) - Number(b.amount <= 0) || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0)

/** The row the money left from, of each transfer with both sides known. */
const departuresOf = remembered((ledger: Household["ledger"]): ReadonlyMap<EntryId, RowId> =>
  new Map([...Map.groupBy(register(ledger).filter((r) => r.isMove), (r) => r.entry)].flatMap(([entry, rows]) =>
    (rows.length < 2 ? [] : [[entry, rows.reduce((so, r) => (r.amount < so.amount ? r : so)).row] as const]))))

const happened = (h: Household, start: Day, end: Day): ReadonlyArray<Movement> => {
  const { about, colour } = describing(h), jobs = paidByJobs(h)
  const accounts = new Map(h.ledger.accounts.map((a) => [a.id, a])), departures = departuresOf(h.ledger)
  // What was in an account that's gone counts nowhere, as in the balances.
  const recorded = [...Map.groupBy(register(h.ledger).filter((r) => r.day >= start && r.day <= end && accounts.has(r.account)), (r) => r.entry).values()].flatMap((rows) => {
    // A transfer with both sides here is one, told from where the money left.
    const [r, other] = rows.toSorted((a, b) => a.amount - b.amount)
    if (!r) return []
    const left = departures.get(r.entry), account = accounts.get(r.account)
    const filed = r.parts.filter((p) => p.category !== undefined), counted = moneyInOrOut(r, account, left !== undefined && left !== r.row)
    const isTransfer = account?.kind === "mortgage" || (r.isMove && filed.length === 0)
    return [{
      kind: "recorded" as const, key: r.row, row: r.row, isImported: isImported(r.posting), day: r.day, name: r.payee || "No name",
      detail: about(r.account, other?.account, r.parts, isTransfer, r.memo),
      account: r.account, amount: r.amount, changes: rows.map(({ account, amount }) => ({ account, amount })),
      ...(other && other.day !== r.day ? { arrivesOn: other.day } : {}),
      counted: counted.map(({ amount, category }) => ({ amount, category })), isTransfer,
      isPay: r.posting.settles !== undefined && jobs.has(r.posting.settles.item), colour: colour(r.category ?? filed[0]?.category, isTransfer)
    }]
  })
  const corrected = h.ledger.entries.flatMap((e): ReadonlyArray<Movement> => e.kind !== "adjustment" || e.amount === 0 || e.day < start || e.day > end ? [] : [{
    kind: "corrected", key: e.id, day: e.day, name: "Balance set by hand", detail: about(e.account, undefined, [], false, "The difference with the transactions here"),
    account: e.account, amount: e.amount, changes: [{ account: e.account, amount: e.amount }], counted: [], isTransfer: false, isPay: false, colour: undefined
  }])
  return [...recorded, ...corrected]
}

const arrivals = (h: Household, f: Forecast, start: Day, end: Day): ReadonlyArray<Movement> => {
  const { about } = describing(h)
  return arrivedIn(f).flatMap((i): ReadonlyArray<Movement> => i.to === undefined || i.day < start || i.day > end ? [] : [{
    kind: "arrived", key: `arrived|${i.id}`, day: i.day, name: i.name, account: i.account, amount: i.amount,
    detail: about(i.account, i.to, [], true, `In ${findAccount(h.ledger, i.account)?.name ?? "the account"}'s balance already`),
    changes: [{ account: i.to, amount: Money.negate(i.amount) }], counted: [], isTransfer: true, isPay: false, colour: undefined
  }])
}

const awaited = (h: Household, f: Forecast, start: Day, end: Day): ReadonlyArray<Movement> => {
  const { about, colour } = describing(h), jobs = paidByJobs(h)
  const valued = new Set(h.ledger.accounts.filter(isValuedByHand).map((a) => a.id))
  const movement = (kind: "expected" | "skipped") => (item: ForecastItem): Movement => {
    const { account, amount, category, source, to } = item
    const isGrowth = source.kind === "growth" && valued.has(source.account)
    const made = madeOf(item, h.ledger.categories), parts = made.length > 0 ? made.map((p) => ({ ...p, category: p.category ?? category })) : [{ amount, category }]
    // Of a transfer only what's filed counts, the same as once it's recorded.
    const filed = item.isTransfer ? parts.filter((p) => p.category !== undefined) : parts, isTransfer = item.isTransfer && filed.length === 0
    return {
      kind, item, key: `${kind}|${item.id}`, day: item.day, name: item.name,
      detail: about(account, to, parts, isTransfer, item.detail, lateWords(item)),
      choices: kind === "skipped" ? { canSkip: false } : choicesFor(h, item, f.today),
      account, amount,
      // Only the principal of a mortgage's payment lowers what's owed.
      changes: kind === "skipped" ? [] : [
        ...(item.hasLeft ? [] : [{ account, amount }]),
        ...(to === undefined ? [] : [{ account: to, amount: item.split?.principal ?? Money.negate(amount) }])
      ],
      // What has left already was money out on that day.
      counted: kind === "skipped" || item.hasLeft || isTransfer || isGrowth ? [] : filed.map(({ amount, category }) => ({ amount, category })),
      isTransfer, isPay: source.kind === "scheduled" && jobs.has(source.item), colour: colour(category ?? filed[0]?.category, item.isTransfer || isGrowth)
    }
  }
  const isHere = (i: ForecastItem): boolean => i.day >= start && i.day <= end
  return [...f.items.filter(isHere).map(movement("expected")), ...f.skipped.filter(isHere).map(movement("skipped"))]
}

// ── Totals ──────────────────────────────────────────────────────────────────────────────────────────────────────────

const amountOf = ({ counted }: Movement): Cents => Money.sum(counted.map((c) => c.amount))
const inAndOut = (all: ReadonlyArray<Movement>) => {
  const amounts = all.map(amountOf)
  return { moneyIn: Money.sum(amounts.filter((a) => a > 0)), moneyOut: Money.negate(Money.sum(amounts.filter((a) => a < 0))) }
}

/** By top category, largest first. A refund lowers its category's; tax and the like kept from a pay was never here to spend. */
const spendingOf = (h: Household, all: ReadonlyArray<Movement>): ReadonlyArray<Spent> => {
  const up = lineage(h.ledger.categories), colour = colourKey(h.ledger.categories)
  const spent = all.flatMap((m) => m.counted.filter((c) => amountOf(m) < 0 || c.amount > 0).map((c) => {
    const top = c.category === undefined ? undefined : up(c.category).at(-1)
    return { top, amount: Money.negate(c.amount), isIncome: top?.kind === "top" ? top.isIncome : amountOf(m) > 0 }
  })).filter((c) => !c.isIncome)
  return [...Map.groupBy(spent, (c) => c.top?.id)]
    .map(([category, of]) => ({ category, name: of[0]?.top?.name ?? "No category", colour: colour(category, false), amount: Money.sum(of.map((c) => c.amount)) }))
    .filter((s) => s.amount > 0)
    .toSorted((a, b) => b.amount - a.amount || (a.name < b.name ? -1 : 1))
}

// ── All of it ───────────────────────────────────────────────────────────────────────────────────────────────────────

export const period = (h: Household, start: Day, end: Day, today: Day): Period => {
  const f = outlook(h, today), balances = balancesOver(h, f, Days.addDays(start, -1), end), { accounts } = h.ledger
  // The first is of the day before.
  const at = (a: Account, i: number): Cents | undefined => balances.get(a.id)?.[i]
  const last = end - start + 1
  const over = (of: ReadonlyArray<Account>): TotalOver => ({ opening: totalOf(of.map((a) => at(a, 0))), closing: totalOf(of.map((a) => at(a, last))) })
  const movements = [
    ...happened(h, start, Days.earliest(end, today)), ...arrivals(h, f, start, end), ...awaited(h, f, Days.latest(start, today), end)
  ].toSorted(inOrder)
  const byDay = Map.groupBy(movements, (m) => m.day)
  const cash = accounts.filter((a) => isCash(a) && a.includeInCash)
  const isLow = (a: Account, balance: Cents | undefined): balance is Cents => balance !== undefined && runsLow(a, balance)
  const each = accounts.map((account): AccountOver => {
    const isMortgage = account.id === h.mortgage?.accountID, closing = at(account, last)
    const told = isMortgage ? h.mortgage.balanceDate : account.known.day
    return {
      account, opening: at(account, 0), closing, isLow: isLow(account, closing),
      isApproximate: (isMortgage || isValuedByHand(account)) && end < today && end < told
    }
  })
  return {
    start, end, when: end < today ? "past" : start > today ? "ahead" : "now", movements, accounts: each,
    groups: accountGroups.flatMap(({ kinds, name, owed }) => {
      const mine = each.filter((a) => kinds.includes(a.account.kind)), known = mine.flatMap((a) => (a.closing === undefined ? [] : [{ balance: a.closing }]))
      return mine.length === 0 ? [] : [{ name, isOwed: owed, accounts: mine, total: known.length < mine.length ? undefined : groupTotal(owed, known) }]
    }),
    days: Array.from({ length: last }, (_, i) => {
      const day = Days.addDays(start, i), real = (byDay.get(day) ?? []).filter((m) => m.kind !== "skipped"), arriving = movements.filter((m) => m.arrivesOn === day)
      return {
        day, ...inAndOut(real), count: real.length + arriving.length, isAllTransfers: real.every((m) => m.isTransfer), hasPay: real.some((m) => m.isPay),
        cash: totalOf(cash.map((a) => at(a, i + 1))), isLow: accounts.some((a) => isLow(a, at(a, i + 1)))
      }
    }),
    // Every account that runs low, also one left out of the total.
    lows: accounts.flatMap((account): ReadonlyArray<Low> => {
      const low = Array.from({ length: last }, (_, i) => ({ day: Days.addDays(start, i), balance: at(account, i + 1) }))
        .flatMap(({ balance, day }) => (isLow(account, balance) ? [{ account, day, balance }] : []))
      return low.length === 0 ? [] : [low.reduce((so, l) => (l.balance < so.balance ? l : so))]
    }),
    ...inAndOut(movements), spending: spendingOf(h, movements), cash: over(cash), netWorth: over(accounts),
    shortDays: f.shortDays.filter((d) => d >= start && d <= end), notCounted: end < today ? [] : notCounted(h, today),
    forecastEnds: end > f.through ? f.through : undefined
  }
}

// ── Days, weeks and months ──────────────────────────────────────────────────────────────────────────────────────────

export type Span = "day" | "week" | "month"

/** The day, week or month a day is in. `firstWeekday` is the one weeks start on: 1 for Monday to 7 for Sunday. */
export const spanAround = (span: Span, day: Day, firstWeekday: Days.Weekday): { readonly start: Day; readonly end: Day } => {
  if (span === "day") return { start: day, end: day }
  if (span === "week") {
    const start = Days.addDays(day, -((Days.weekday(day) - firstWeekday + 7) % 7))
    return { start, end: Days.addDays(start, 6) }
  }
  const { month, year } = Days.civil(day)
  return { start: Days.day(year, month, 1), end: Days.lastOfMonth(year, month) }
}

/** One day, week or month along. By month the day of the month stays, so going back to days lands somewhere sensible. */
export const stepped = (span: Span, day: Day, by: 1 | -1, last: Day): Day => {
  const to = span === "month" ? Days.addMonths(day, by) : Days.addDays(day, by * (span === "week" ? 7 : 1))
  // Only going forward stops at the last day. The last month has days past it, and back from one of those is one step still.
  return by > 0 ? Days.earliest(to, last) : to
}
export const canStepOn = (span: Span, day: Day, last: Day, firstWeekday: Days.Weekday): boolean =>
  spanAround(span, day, firstWeekday).end < last

/** "3 weeks": under 14 days counts days, under 60 weeks, under 730 months, then years. */
const distance = (days: number): string =>
  days < 14 ? `${days} days` : days < 60 ? `${Math.floor(days / 7)} weeks`
  : days < 730 ? `${Math.max(2, Math.round(days / 30.44))} months` : `${Math.round(days / Days.daysPerYear)} years`

/** "In 3 weeks · forecast": how far away it is, and what it rests on. */
export const whereItIs = (span: Span, day: Day, today: Day, firstWeekday: Days.Weekday, last: Day): string => {
  const { end, start } = spanAround(span, day, firstWeekday), now = spanAround(span, today, firstWeekday)
  const named = (previous: string, next: string, far: string): string => {
    const isPast = end < today
    const words = Math.abs(units) === 1 ? (isPast ? previous : next) : isPast ? `${far} ago` : `In ${far}`
    return `${words} · ${isPast ? "from your statements" : start > last ? "past the forecast" : "forecast"}`
  }
  const months = ({ month, year }: Days.CivilDate): number => year * 12 + month
  const units = span === "day" ? day - today : span === "week" ? (start - now.start) / 7 : months(Days.civil(start)) - months(Days.civil(today))
  const away = Math.abs(units)
  if (units === 0) {
    return span === "day" ? "Today · what's happened so far, then what's still expected" : `This ${span} · what's happened so far, then what's expected`
  }
  return span === "day" ? named("Yesterday", "Tomorrow", distance(away))
    : span === "week" ? named("Last week", "Next week", distance(away * 7))
    : named("Last month", "Next month", away < 24 ? `${away} months` : `${Math.floor(away / 12)} years`)
}

/** "Monday, December 7", "Dec 6 – 12" or "December 2026", with the year when it isn't this one. */
export const titleOf = (span: Span, day: Day, today: Day, firstWeekday: Days.Weekday): string => {
  const { end, start } = spanAround(span, day, firstWeekday), { year } = Days.civil(today)
  if (span === "day") return `${Days.longDate(day)}${Days.civil(day).year === year ? "" : `, ${Days.civil(day).year}`}`
  const a = Days.civil(start), b = Days.civil(end)
  if (span === "month") return `${Days.monthName(start)} ${a.year}`
  return `${Days.monthDay(start)} – ${a.month === b.month ? b.day : Days.monthDay(end)}${a.year === year && b.year === year ? "" : `, ${b.year}`}`
}
