import { type AccountId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { adjusted, type BusinessCalendar } from "../calendar/index.ts"
import type { Account, CardHabit, CardPaymentKey, RegisterRow } from "../ledger/index.ts"
import type { CardPaymentSlot, ForecastItem } from "./item.ts"
import { balanceCounts } from "./scheduled.ts"

/*
 * What a card's habit pays from its account: each charge a few days later, or each statement in full on its due date.
 */

const { addDays, addMonths, civil, clampedDay, earliest, latest, shortDate, toIso } = Days
const least = (n: number): Cents => Money.cents(Math.max(n, 0))

/** A card that's paid by a habit, from an account. Any other has no payments forecast. */
export interface PaidCard {
  readonly card: Account
  readonly payer: AccountId
  readonly habit: CardHabit
}
export const paidCard = (card: Account): PaidCard | undefined =>
  card.kind === "creditCard" && card.paidFrom !== undefined && card.cardHabit !== undefined
    ? { card, payer: card.paidFrom, habit: card.cardHabit }
    : undefined

export interface CardContext {
  readonly today: Day
  readonly through: Day
  readonly calendar: BusinessCalendar
  /** The card's rows recorded so far. */
  readonly recorded: ReadonlyArray<RegisterRow>
  /** Scheduled charges its known balance has in it that aren't recorded. */
  readonly counted: ReadonlyArray<ForecastItem>
  readonly nameOf: (key: Extract<CardPaymentKey, { kind: "charge" }>) => string | undefined
}

/**
 * A charge (negative) or credit (positive) still to come on a card. A transfer into it is a credit. One out of it that its
 * balance already has isn't still to come.
 */
export interface CardMove {
  readonly item: ForecastItem
  readonly day: Day
  readonly amount: Cents
}
export const movesOnto = (card: AccountId, items: ReadonlyArray<ForecastItem>): ReadonlyArray<CardMove> =>
  items.flatMap((item): ReadonlyArray<CardMove> =>
    item.amount === 0 || (item.hasLeft && item.account === card)
      ? []
      : item.account === card
      ? [{ item, day: item.day, amount: item.amount }]
      : item.to === card
      ? [{ item, day: item.day, amount: Money.negate(item.amount) }]
      : [])

// ── Payments that can be moved ──────────────────────────────────────────────────────────────────────────────────────

export const keyText = (k: CardPaymentKey): string => (k.kind === "statement" ? `s|${k.closing}` : `c|${k.item}|${k.nominal}`)

/** The day each payment moved by hand goes on. */
type HandMoves = ReadonlyMap<string, Day>
const handMoves = (card: Account, from: Day = -Infinity as Day): HandMoves =>
  new Map((card.movedPayments ?? []).filter((m) => m.to >= from).map((m) => [keyText(m), m.to]))

/** One payment in a run that stays in order: an item's charges, or a card's statements. */
interface Planned {
  readonly item: ForecastItem
  readonly key: CardPaymentKey
  readonly floor: Day
  readonly floorIs: CardPaymentSlot["earliestIs"]
  /** Missing: the next payment bounds it, or `reach` for the last. */
  readonly ceiling?: Day
  readonly ceilingIs: CardPaymentSlot["latestIs"]
}

/** How far a charge's payment can go when no later one of its item stops it. */
const reach = 31

const onDay = (item: ForecastItem, slot: CardPaymentSlot, day: Day): ForecastItem =>
  day === slot.planned
    ? { ...item, slot }
    : {
      ...item, slot, day,
      moved: { planned: slot.planned, to: day },
      movedReason: `You moved this from ${shortDate(slot.planned)}`
    }

/**
 * Puts each moved payment of a run on its day, after the one before it and before the one after. A move that no longer
 * fits is ignored. Each gets the days it can go on now.
 */
const place = (run: ReadonlyArray<Planned>, moves: HandMoves): ReadonlyArray<ForecastItem> => {
  type Bounded = Planned & { readonly day: Day; readonly from: Day }
  const bounded = run.reduce<ReadonlyArray<Bounded>>((done, p) => {
    const before = done.at(-1)
    const from = before ? latest(p.floor, addDays(before.day, 1)) : p.floor
    const to = moves.get(keyText(p.key))
    const fits = to !== undefined && to >= from && (p.ceiling === undefined || to <= p.ceiling)
    return [...done, { ...p, from, day: fits ? to : p.item.day }]
  }, [])
  return bounded.reduceRight<ReadonlyArray<ForecastItem>>((done, p) => {
    const planned = p.item.day
    const ceiling = p.ceiling ?? addDays(planned, reach)
    const next = done[0]
    const last = next ? earliest(ceiling, addDays(next.day, -1)) : ceiling
    const slot: CardPaymentSlot = {
      key: p.key,
      planned,
      earliest: p.from,
      latest: last,
      earliestIs: p.from > p.floor ? "previousPayment" : p.floorIs,
      latestIs: last < ceiling ? "nextPayment" : p.ceilingIs
    }
    return [onDay(p.item, slot, slotDay(moves, slot) ?? planned), ...done]
  }, [])
}

/** The day a payment was moved to, when that's a day it can go on. */
const slotDay = (moves: HandMoves, slot: CardPaymentSlot): Day | undefined => {
  const to = moves.get(keyText(slot.key))
  return to !== undefined && to >= slot.earliest && to <= slot.latest ? to : undefined
}

const payment = (
  { card, payer }: PaidCard, day: Day, amount: Cents, detail: string,
  { due, isLate = false, suffix = "" }: { readonly due?: Day; readonly isLate?: boolean; readonly suffix?: string } = {}
): ForecastItem => ({
  id: `card|${card.id}|${toIso(day)}|${detail}|${amount}${suffix}`,
  day,
  nominal: due ?? day,
  name: `${card.name} payment`,
  detail,
  account: payer,
  amount: Money.negate(amount),
  to: card.id,
  source: { kind: "cardPayment", card: card.id },
  isEstimate: false,
  isTransfer: true,
  isLate
})

// ── Each charge a few days later ────────────────────────────────────────────────────────────────────────────────────

type Charge = Extract<CardPaymentKey, { kind: "charge" }>
interface ChargePayment {
  readonly item: ForecastItem
  /** The charge it covers, when that's a scheduled one. */
  readonly covers?: { readonly key: Charge; readonly on: Day }
}

const payAsYouGo = (
  paid: PaidCard, lag: number, known: Cents, all: ReadonlyArray<CardMove>, c: CardContext
): ReadonlyArray<ForecastItem> => {
  // What has left another account for the card is as good as on it: it comes off today's balance, not off a later charge.
  const hasLanded = (m: CardMove): boolean => m.amount > 0 && m.item.hasLeft === true && m.day <= c.today
  const balance = Money.add(known, Money.sum(all.filter(hasLanded).map((m) => m.amount)))
  const moves = all.filter((m) => !hasLanded(m))
  const hand = handMoves(paid.card, c.today)
  const dayFor = (d: Day): Day => adjusted(c.calendar, addDays(d, lag), "after", "bank")

  // Two charges of an item on one date can't be told apart, so neither's payment can be moved.
  const isAlone = ({ item, nominal }: Charge): boolean =>
    c.recorded.filter((r) => r.posting.settles?.item === item && r.posting.settles.nominal === nominal && r.amount < 0 && r.day <= c.today).length
      + moves.filter((m) => m.amount < 0 && m.item.source.kind === "scheduled" && m.item.source.item === item && m.item.nominal === nominal).length === 1

  // A charge that's posted, and whose payment was moved, is paid on a day of its own out of what's owed today.
  const movedCharges = (paid.card.movedPayments ?? [])
    .filter((m) => m.kind === "charge" && m.to >= c.today)
    .toSorted((a, b) => a.to - b.to || (a.kind === "charge" && b.kind === "charge" ? a.nominal - b.nominal : 0))
  const posted = movedCharges.reduce<{ readonly owed: Cents; readonly done: ReadonlyArray<ChargePayment> }>((so, m) => {
    if (m.kind !== "charge" || so.owed === 0 || !isAlone(m)) return so
    const row = c.recorded.find((r) =>
      r.posting.settles?.item === m.item && r.posting.settles.nominal === m.nominal && r.amount < 0 && r.day <= c.today)
    if (!row) return so
    const amount = Money.cents(Math.min(-row.amount, so.owed))
    const key: Charge = { kind: "charge", item: m.item, nominal: m.nominal }
    const item = payment(paid, dayFor(c.today), amount, `Covers ${(c.nameOf(key) ?? row.payee).toLowerCase()}`, {
      suffix: `|${m.item}|${toIso(m.nominal)}`
    })
    return { owed: Money.subtract(so.owed, amount), done: [...so.done, { item, covers: { key, on: row.day } }] }
  }, { owed: least(-balance), done: [] })
  const today: ReadonlyArray<ChargePayment> = posted.owed > 0
    ? [{ item: payment(paid, dayFor(c.today), posted.owed, "Pays off today's balance") }]
    : []

  // In order, a credit first on a day: each comes off the next charge.
  const order = (a: CardMove, b: CardMove): number =>
    a.day - b.day || Number(a.amount < 0) - Number(b.amount < 0) || (a.item.id < b.item.id ? -1 : a.item.id > b.item.id ? 1 : 0)
  const ahead = moves.toSorted(order).reduce<{ readonly credit: Cents; readonly done: ReadonlyArray<ChargePayment> }>((so, m) => {
    if (m.amount > 0) return { ...so, credit: Money.add(so.credit, m.amount) }
    const used = Money.cents(Math.min(so.credit, -m.amount))
    const credit = Money.subtract(so.credit, used)
    if (-m.amount === used) return { ...so, credit }
    const less = used > 0 ? `, less ${Money.formatMoney(used)} in credit` : ""
    const item = payment(paid, dayFor(m.day), Money.cents(-m.amount - used), `Covers ${m.item.name.toLowerCase()}${less}`)
    const { nominal, source } = m.item
    return {
      credit,
      done: [...so.done, source.kind === "scheduled"
        ? { item, covers: { key: { kind: "charge", item: source.item, nominal }, on: m.day } }
        : { item }]
    }
  }, { credit: least(balance), done: [] })

  const payments = [...posted.done, ...today, ...ahead.done]
  const runs = Map.groupBy(payments.filter((p) => p.covers), (p) => p.covers?.key.item)
  const placed = new Map([...runs.values()].flatMap((run) => {
    const alone = run
      .filter((p) => p.covers !== undefined && isAlone(p.covers.key))
      .toSorted((a, b) => (a.covers?.key.nominal ?? 0) - (b.covers?.key.nominal ?? 0))
    const items = place(alone.flatMap(({ covers, item }) =>
      covers ? [{ item, key: covers.key, floor: covers.on, floorIs: "charge", ceilingIs: "nextPayment" } as const] : []), hand)
    return alone.map((p, i) => [p, items[i]] as const)
  }))
  return payments.map((p) => placed.get(p) ?? p.item)
}

// ── Each statement in full ──────────────────────────────────────────────────────────────────────────────────────────

/** The days a statement closes and is due, from its days of the month. */
export const statementDays = (statementDay: number, dueDay: number) => {
  const inMonth = (d: Day, date: number): Day => clampedDay(civil(d).year, civil(d).month, date)
  const closingFrom = (d: Day): Day => {
    const s = inMonth(d, statementDay)
    return s < d ? addMonths(s, 1) : s
  }
  const closingBefore = (s: Day): Day => inMonth(addMonths(s, -1), statementDay)
  /** Before it moves to a business day. */
  const dueAfter = (s: Day): Day => {
    const due = inMonth(s, dueDay)
    return due > s ? due : inMonth(addMonths(s, 1), dueDay)
  }
  return {
    closingFrom,
    closingBefore,
    dueAfter,
    /** How far past the end credits still matter: the due day of the last statement closing in the forecast. */
    creditsReach: (through: Day): Day => {
      const next = closingFrom(through)
      return dueAfter(next === through ? next : closingBefore(next))
    }
  }
}

const statementInFull = (
  paid: PaidCard, days: ReturnType<typeof statementDays>, balance: Cents, moves: ReadonlyArray<CardMove>, c: CardContext
): ReadonlyArray<ForecastItem> => {
  const paidOn = (s: Day): Day => adjusted(c.calendar, days.dueAfter(s), "before", "bank")
  const next = days.closingFrom(c.today), last = days.closingBefore(next)
  /** Credits after a statement closes, up to the day it's paid, come off its payment too. */
  const creditsComing = (after: Day, through: Day): number =>
    moves.reduce((n, m) => (m.day > after && m.day <= through ? n + Math.max(m.amount, 0) : n), 0)

  // What's owed today splits at the last close: that statement, less what's been paid or credited since, and what was
  // bought since, recorded or only scheduled, which goes on the next one.
  const since = [...c.recorded, ...c.counted].filter((r) => r.day > last && r.day <= c.today)
  const atClose = balance - since.reduce((n, r) => n + r.amount, 0)
  const creditedSince = since.reduce((n, r) => n + Math.max(r.amount, 0), 0)
  const currentDay = latest(paidOn(last), c.today)
  const current = least(-atClose - creditedSince - creditsComing(last, currentDay))
  // Late once the due date itself has gone by, not when it only moved back to a business day before today.
  const isLate = days.dueAfter(last) < c.today
  const now: ReadonlyArray<Planned> = current === 0 ? [] : [{
    item: payment(paid, currentDay, current, "Pays the current statement", { due: paidOn(last), isLate }),
    key: { kind: "statement", closing: last },
    floor: last,
    floorIs: "close",
    ceiling: isLate ? addDays(next, -1) : currentDay,
    ceilingIs: isLate ? "nextStatement" : "due"
  }]

  // Each statement after that pays what's owed when it closes, less credits before it's paid. One in credit isn't paid.
  const byStatement = Map.groupBy(moves, (m) => days.closingFrom(m.day))
  const closings = [...new Set([next, ...byStatement.keys()])].toSorted((a, b) => a - b)
  const ahead = closings.reduce<{ readonly owing: number; readonly done: ReadonlyArray<Planned> }>((so, s) => {
    const owing = so.owing + (byStatement.get(s) ?? []).reduce((n, m) => n + m.amount, 0)
    if (owing >= 0) return { ...so, owing }
    // A due date moved back to a business day can be before today when the statement closes today.
    const day = latest(paidOn(s), c.today)
    const amount = least(-owing - creditsComing(s, day))
    return amount === 0 ? { ...so, owing } : {
      owing: owing + amount,
      done: [...so.done, {
        item: payment(paid, day, amount, `Pays the statement closing ${shortDate(s)}`),
        key: { kind: "statement", closing: s },
        floor: s,
        floorIs: "close",
        ceiling: day,
        ceilingIs: "due"
      }]
    }
  }, { owing: balance + current, done: [] })
  return place([...now, ...ahead.done], handMoves(paid.card, c.today))
}

/** A card's payments through the end, given its balance today and what's still to come on it. */
export const paymentsOf = (
  paid: PaidCard, balance: Cents, moves: ReadonlyArray<CardMove>, c: CardContext
): ReadonlyArray<ForecastItem> => {
  const { habit } = paid
  const all = habit.kind === "payAsYouGo"
    ? payAsYouGo(paid, habit.lagDays, balance, moves, c)
    : statementInFull(paid, statementDays(habit.statementDay, habit.dueDay), balance, moves, c)
  // Only now: a move can bring one in from past the end, or send one out.
  return all.filter((p) => p.day <= c.through)
}

/**
 * The day a payment counts as made because the paying account's balance already has it, or undefined when it's still to
 * come. Once it's late, or a day it was moved to has gone by, only a balance as of that very day has it: one set later,
 * with the card still owing, says it wasn't paid.
 */
export const alreadyPaidOn = (p: ForecastItem, card: Account, payer: Account | undefined, today: Day): Day | undefined => {
  const moved = p.slot && slotDay(handMoves(card), p.slot)
  const day = moved ?? p.nominal
  const isCounted = day < today && (p.isLate || moved !== undefined) ? payer?.known.day === day : balanceCounts(payer, day)
  return isCounted ? day : undefined
}
