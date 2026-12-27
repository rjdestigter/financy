import { type AccountId, type Cents, type Day, Days, type EntryId, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import type { RegisterRow } from "../ledger/index.ts"
import { amountOn, occurrences } from "../scheduling/index.ts"
import { mostYears, payoffSchedule, regularRow } from "./payoff-schedule.ts"
import { dailyRate, type Mortgage, paymentOn } from "./terms.ts"

/** What a regular payment was made of. */
export interface MortgageSplit {
  readonly interest: Cents
  readonly principal: Cents
  readonly tax: Cents
}

/** What one payment took from the paying account, and when it went through. */
interface Paid {
  readonly day: Day
  readonly amount: number
}
interface PaidRegular extends Paid {
  readonly nominal: Day
}
interface PaidExtra extends Paid {
  readonly plan: ScheduledItemId
  readonly nominal: Day
}
/** An extra payment as it counts when working back: what it took if recorded, else what was planned. */
interface Extra extends Paid {
  readonly isRecorded: boolean
}

/** What the ledger says went to the mortgage. */
interface History {
  readonly regular: ReadonlyArray<PaidRegular>
  /** One for each time an extra went through, so one paid in parts lowers what's owed from each part's day. */
  readonly extras: ReadonlyArray<PaidExtra>
  /** The interest the bank charged, by the day of the payment it was in. */
  readonly bank: BankInterest
}

const sum = <T>(all: ReadonlyArray<T>, of: (x: T) => number): number => all.reduce((n, x) => n + of(x), 0)

/** The day a payment is due, after any weekend move. */
const scheduledDay = (m: Mortgage, nominal: Day, calendar: BusinessCalendar): Day =>
  occurrences(m.paymentSchedule, Days.addDays(nominal, -7), Days.addDays(nominal, 7), calendar)
    .find((o) => o.nominal === nominal)?.actual ?? nominal

/** How many payments are due on a day, after any weekend move: two dates can come to one. */
const dueOn = (m: Mortgage, day: Day, calendar: BusinessCalendar): number =>
  occurrences(m.paymentSchedule, Days.addDays(day, -7), Days.addDays(day, 7), calendar).filter((o) => o.actual === day).length

// ── What's recorded ─────────────────────────────────────────────────────────────────────────────────────────────────

const inAccount = (rows: ReadonlyArray<RegisterRow>, account: AccountId): ReadonlyArray<RegisterRow> =>
  rows.filter((r) => r.account === account)

/** Tells an extra payment among what's been paid into the mortgage: by what it was for, or by what the bank calls it. */
const extrasAmong = (m: Mortgage, rows: ReadonlyArray<RegisterRow>): ((r: RegisterRow) => boolean) => {
  // What a move was for can be on the side that was sent.
  const sent = new Map(inAccount(rows, m.payFromAccountID).map((r) => [r.entry, r]))
  const extraItems = new Set<ScheduledItemId>(m.extras.map((p) => p.id))
  const isForExtra = (r: RegisterRow | undefined): boolean => {
    const s = r?.posting.settles
    // A plan deleted since still counts: anything it was paid for but the regular payment.
    return s !== undefined && (extraItems.has(s.item) || (s.nominal !== undefined && s.item !== m.paymentRuleID))
  }
  return (r) => r.payee.toLowerCase().includes("principal payment") || isForExtra(r) || isForExtra(sent.get(r.entry))
}

/** By the day a payment was printed. Without a figure, what was printed can't say. */
type BankInterest = ReadonlyMap<Day, Cents | undefined>

/**
 * The interest the bank charged on each regular payment, from the balances it printed: payment − tax − drop in what's
 * owed. A payment with another one due between it and the balance before it gets no figure: that drop covers both. Neither do two
 * on one day: a figure is found by its day.
 */
const bankInterest = (m: Mortgage, rows: ReadonlyArray<RegisterRow>, calendar: BusinessCalendar): BankInterest => {
  const known = inAccount(rows, m.accountID)
    .flatMap((row) => (row.posting.bank?.balance === undefined ? [] : [{ row, owed: Math.abs(row.posting.bank.balance) }]))
    .toSorted((a, b) => a.row.day - b.row.day || b.owed - a.owed)
  const first = known[0], last = known.at(-1)
  if (!first || !last) return new Map()
  const due = occurrences(m.paymentSchedule, first.row.day, last.row.day, calendar).map((o) => o.actual)
  const isExtra = extrasAmong(m, rows)
  const regular = known.filter(({ row }) => !isExtra(row)).map(({ row }) => row.day)
  const figure = ({ owed, row }: (typeof known)[number], i: number): Cents | undefined => {
    const before = known[i - 1]
    if (!before || before.row.day < m.paymentSchedule.start || regular.filter((day) => day === row.day).length > 1) return undefined
    // A payment can go through a few days off its due date, so only one due well inside the two counts.
    const from = isExtra(before.row) ? before.row.day : before.row.day + 3
    if (due.some((d) => d > from && d < row.day - 3)) return undefined
    const tax = paymentOn(m, row.day)?.taxPortion ?? 0
    return Money.cents(row.amount - tax - (before.owed - owed))
  }
  return new Map(known.flatMap((k, i) => (isExtra(k.row) || k.row.amount <= 0 ? [] : [[k.row.day, figure(k, i)] as const])))
}

/** What was paid into the mortgage, in order, each with the interest the bank charged with it where its balances say. */
export const paidIn = (m: Mortgage, rows: ReadonlyArray<RegisterRow>, calendar: BusinessCalendar): ReadonlyArray<{ readonly row: RegisterRow; readonly isExtra: boolean; readonly charged: Cents | undefined }> => {
  const isExtra = extrasAmong(m, rows), bank = bankInterest(m, rows, calendar), owed = ({ posting: { bank } }: RegisterRow) => Math.abs(bank?.balance ?? 0)
  return inAccount(rows, m.accountID).toSorted((a, b) => a.day - b.day || owed(b) - owed(a))
    .map((row) => ({ row, isExtra: isExtra(row), charged: isExtra(row) ? undefined : bank.get(row.day) }))
}

const history = (m: Mortgage, rows: ReadonlyArray<RegisterRow>, calendar: BusinessCalendar): History => {
  const plans = new Set<ScheduledItemId>(m.extras.map((p) => p.id))
  const intoMortgage = new Set<EntryId>(inAccount(rows, m.accountID).map((r) => r.entry))
  const paid = inAccount(rows, m.payFromAccountID).flatMap((r) => {
    const s = r.posting.settles
    return s?.nominal === undefined ? [] : [{ item: s.item, nominal: s.nominal, day: r.day, amount: -r.amount, entry: r.entry }]
  })
  return {
    regular: paid.filter((p) => p.item === m.paymentRuleID && p.amount > 0),
    // A plan deleted since still went through: what was paid into the mortgage for it counts.
    extras: paid
      .filter((p) => p.item !== m.paymentRuleID && (plans.has(p.item) || intoMortgage.has(p.entry)))
      .map((p) => ({ ...p, plan: p.item })),
    bank: bankInterest(m, rows, calendar)
  }
}

// ── Working back from the balance ───────────────────────────────────────────────────────────────────────────────────

/** A regular payment made by the balance's day: on the day it went through when recorded, else on the schedule's. */
interface Placed {
  readonly day: Day
  readonly scheduled: Day
  readonly nominal: Day
  readonly turn: number
  readonly paid: PaidRegular | undefined
}

const placePayments = (
  m: Mortgage, { regular }: History, from: Day, through: Day, calendar: BusinessCalendar
): ReadonlyArray<Placed> => {
  const order = (p: Placed): number => (p.paid ? regular.indexOf(p.paid) : regular.length)
  return occurrences(m.paymentSchedule, from, through, calendar).map((o): Placed => {
    const recorded = regular.filter((p) => p.nominal === o.nominal)[o.turn - 1]
    const paid = recorded && recorded.day <= m.balanceDate ? recorded : undefined
    return { day: paid?.day ?? o.actual, scheduled: o.actual, nominal: o.nominal, turn: o.turn, paid }
  })
    .filter((p) => p.day <= m.balanceDate)
    .toSorted((a, b) => a.day - b.day || order(a) - order(b) || a.nominal - b.nominal || a.turn - b.turn)
}

/** The furthest a plan's new day is from the one a payment was recorded for, in days, to be the same payment. */
const sameTurn = 31

/** What's due and not recorded, after a plan got other days: each payment recorded for an old day stands for the nearest new one. */
const withoutThose = <A extends { readonly nominal: Day }>(due: ReadonlyArray<A>, paid: ReadonlyArray<PaidExtra>): ReadonlyArray<A> =>
  paid.toSorted((a, b) => a.nominal - b.nominal).reduce((left, e) => {
    const off = (o: A): number => Math.abs(o.nominal - e.nominal)
    const nearest = maxBy(left.filter((o) => off(o) <= sameTurn), (o) => -off(o))
    return left.filter((o) => o !== nearest)
  }, due)

/** Each extra payment as it went through by the balance's day, or as planned when it wasn't recorded by then. */
const placeExtras = (
  m: Mortgage, { extras }: History, from: Day, through: Day, calendar: BusinessCalendar
): ReadonlyArray<Extra> => {
  const recorded = extras.filter((e) => e.day <= m.balanceDate)
  const parts = (of: ReadonlyArray<PaidExtra>): ReadonlyArray<Extra> =>
    of.map(({ amount, day }) => ({ amount, day, isRecorded: true }))
  const inTime = recorded.filter((e) => e.nominal >= from && e.nominal <= through)
  const ofPlans = m.extras.flatMap((plan) => {
    const due = occurrences(plan.schedule, from, through, calendar)
    const mine = inTime.filter((e) => e.plan === plan.id)
    // A plan switched off only stops what was planned.
    const unrecorded = due.filter((o) => plan.enabled && o.actual <= m.balanceDate && mine.filter((e) => e.nominal === o.nominal).length < o.turn)
    const onOtherDays = mine.filter((e) => !due.some((o) => o.nominal === e.nominal))
    return [
      ...parts(mine),
      ...withoutThose(unrecorded, onOtherDays).map((o): Extra => ({ day: o.actual, amount: amountOn(plan.amount, o.nominal), isRecorded: false }))
    ]
  })
  const plans = new Set(m.extras.map((p) => p.id))
  // One whose plan was deleted since still went through.
  return [...ofPlans, ...parts(inTime.filter((e) => !plans.has(e.plan)))]
}

/** Where working back starts: a payment, and what was owed right after it. */
interface Start {
  readonly at: number
  readonly after: number
  readonly extras: ReadonlyArray<Extra>
  /** What that payment took, when the recording says better than the schedule. */
  readonly took?: number
}

const maxBy = <T>(all: ReadonlyArray<T>, of: (x: T) => number): T | undefined =>
  all.reduce<T | undefined>((best, x) => (best === undefined || of(x) > of(best) ? x : best), undefined)

/** Nothing owed says nothing of what was owed before, so start from the recorded payment that paid it off. */
const startFromPayoff = (
  m: Mortgage, h: History, placed: ReadonlyArray<Placed>, extras: ReadonlyArray<Extra>, mine: number, calendar: BusinessCalendar
): Start | undefined => {
  const from = placed[mine]!.day
  if (extras.some((e) => e.day >= from)) {
    // An extra paid it off. What it took had the interest since the last regular payment in it.
    const off = maxBy(extras.filter((e) => e.isRecorded && e.day >= from), (e) => e.day)
    const at = off ? placed.findLastIndex((p) => p.day <= off.day) : -1
    if (!off || at < mine) return undefined
    const regular = placed[at]!.day
    const others = extras.filter((e) => e !== off)
    const between = others.filter((e) => e.day > regular && e.day <= off.day)
    const rate = dailyRate(m)
    const after = (off.amount + sum(between, (e) => e.amount) + rate * sum(between, (e) => e.amount * (off.day - e.day))) /
      (1 + rate * (off.day - regular))
    return { at, after, extras: others.filter((e) => e.day <= regular) }
  }
  // A regular payment did: payments due after it never went through. Property tax paid on its own afterwards pays
  // nothing off. Two recorded on one day are in the order they were recorded.
  const could = h.regular.filter((p) =>
    p.day <= m.balanceDate && p.amount > (paymentOn(m, scheduledDay(m, p.nominal, calendar))?.taxPortion ?? 0))
  const latest = maxBy(could, (p) => p.day)?.day
  const off = could.findLast((p) => p.day === latest)
  if (!off) return undefined
  const turn = h.regular.slice(0, h.regular.indexOf(off) + 1).filter((p) => p.nominal === off.nominal).length
  const at = placedAt(placed, off.nominal, turn)
  return at < mine ? undefined : { at, after: 0, extras, took: off.amount }
}

const placedAt = (placed: ReadonlyArray<Placed>, nominal: Day, turn: number): number => {
  const exact = placed.findIndex((p) => p.nominal === nominal && p.turn === turn)
  return exact >= 0 ? exact : placed.findLastIndex((p) => p.nominal === nominal)
}

/**
 * The interest in a payment before the known balance, a month at a time back from it. With X owed after the month's last
 * extra payment: X = after + payment − tax − interest, and interest = rate × (X × days + Σ extra × days up to it).
 */
const workedBack = (
  m: Mortgage, h: History, payment: { nominal: Day; turn: number; scheduled: Day; amount: number; tax: number },
  calendar: BusinessCalendar
): number | undefined => {
  const from = Days.addMonths(payment.scheduled, -2), through = Days.addMonths(m.balanceDate, 1)
  const placed = placePayments(m, h, from, through, calendar)
  const extras = placeExtras(m, h, from, through, calendar)
  const mine = placedAt(placed, payment.nominal, payment.turn)
  const last = placed.length - 1
  if (mine < 0) return 0
  const start: Start | undefined = m.balance === 0
    ? startFromPayoff(m, h, placed, extras, mine, calendar)
    : { at: last, after: m.balance + sum(extras.filter((e) => e.day > placed[last]!.day), (e) => e.amount), extras }
  if (!start) return undefined
  const rate = dailyRate(m)
  const step = (after: number, i: number): number => {
    const p = placed[i]!
    const since = placed[i - 1]?.day ?? Days.addMonths(p.day, -1)
    // An extra on the payment's own day counts in the month that payment ends: their order doesn't change the interest.
    const during = start.extras.filter((e) => e.day > since && e.day <= p.day)
    const terms = paymentOn(m, p.scheduled)
    const recorded = i === start.at ? start.took ?? p.paid?.amount : p.paid?.amount
    const paid = recorded ?? (i === mine ? payment.amount : terms?.amount ?? 0)
    const tax = i === mine ? payment.tax : Math.min(Math.max(terms?.taxPortion ?? 0, 0), paid)
    const weighted = sum(during, (e) => e.amount * (e.day - since))
    const owed = (after + paid - tax - rate * weighted) / (1 + rate * (p.day - since))
    return i === mine
      ? rate * (owed * (p.day - since) + weighted)
      : step(owed + sum(during, (e) => e.amount), i - 1)
  }
  return Math.round(step(start.after, start.at))
}

// ── Splitting ───────────────────────────────────────────────────────────────────────────────────────────────────────

export interface RegularPaymentMade {
  readonly nominal: Day
  /** Which of that date's payments it is. */
  readonly turn?: number
  /** What went through. */
  readonly amount: Cents
  /** The day it did. */
  readonly day?: Day
}

/** A payment can clear a few days off its date: the nearest day first. */
const near = [0, -1, 1, -2, 2, -3, 3]

const taxIn = (m: Mortgage, { amount, nominal }: RegularPaymentMade, calendar: BusinessCalendar): number =>
  Math.min(Math.max(paymentOn(m, scheduledDay(m, nominal, calendar))?.taxPortion ?? 0, 0), amount)

/** The interest due with a regular payment, which can be more than the payment. Undefined when nothing says what was owed. */
const interestDue = (m: Mortgage, h: History, calendar: BusinessCalendar, through: Day) => {
  const years = Math.min(mostYears, Math.max(1, Days.civil(through).year - Days.civil(m.balanceDate).year + 1))
  const schedule = payoffSchedule(m, calendar, { years })
  return (payment: RegularPaymentMade): number | undefined => {
    const { amount, day, nominal, turn = 1 } = payment, scheduled = scheduledDay(m, nominal, calendar)
    // The bank has one figure for a day, so it can't say what each of two payments was made of.
    // The nearest payment it printed is this one, also when it says nothing of that one: the next one's is no guess at it.
    const printed = [day ?? scheduled, scheduled].flatMap((d) => near.map((off) => Days.addDays(d, off))).find((d) => h.bank.has(d))
    const bank = printed === undefined || dueOn(m, scheduled, calendar) > 1 ? undefined : h.bank.get(printed)
    if (bank !== undefined) return bank
    const recorded = h.regular.filter((p) => p.nominal === nominal)[turn - 1]
    if (scheduled > m.balanceDate && !(recorded && recorded.day <= m.balanceDate)) {
      return regularRow(schedule, { nominal, turn })?.interest ?? 0
    }
    return workedBack(m, h, { nominal, turn, scheduled, amount, tax: taxIn(m, payment, calendar) }, calendar)
  }
}

/**
 * What each regular payment was made of, the best way the ledger allows: the bank's own figures, else the schedule for
 * payments after the known balance, else worked back from it. Undefined when nothing says what was owed.
 */
export const splitter = (m: Mortgage, rows: ReadonlyArray<RegisterRow>, calendar: BusinessCalendar, through: Day = m.balanceDate) => {
  const due = interestDue(m, history(m, rows, calendar), calendar, through)
  return (payment: RegularPaymentMade): MortgageSplit | undefined => {
    const owed = due(payment), tax = taxIn(m, payment, calendar), interest = Math.max(0, Math.min(owed ?? 0, payment.amount - tax))
    return owed === undefined ? undefined : { interest: Money.cents(interest), principal: Money.cents(payment.amount - tax - interest), tax: Money.cents(tax) }
  }
}

/** The interest each regular payment should have had in it by the loan's terms alone, to hold what the bank charged against. */
export const interestByTerms = (m: Mortgage, rows: ReadonlyArray<RegisterRow>, calendar: BusinessCalendar, through: Day) => {
  const due = interestDue(m, { ...history(m, rows, calendar), bank: new Map() }, calendar, through)
  return (payment: RegularPaymentMade): Cents | undefined => {
    const owed = due(payment)
    return owed === undefined ? undefined : Money.cents(Math.max(owed, 0))
  }
}

/** The date of the regular payment that one made on a day is, when it's due within some days of it. */
export const regularDateNear = (m: Mortgage, day: Day, within: number, calendar: BusinessCalendar): Day | undefined =>
  maxBy(occurrences(m.paymentSchedule, Days.addDays(day, -within), Days.addDays(day, within), calendar), (o) => -Math.abs(o.actual - day))?.nominal

/** What each extra payment took that went through, and when. One whose plan was turned off or deleted since still did. */
export const extrasPaid = (m: Mortgage, rows: ReadonlyArray<RegisterRow>, calendar: BusinessCalendar): ReadonlyArray<{ readonly plan: ScheduledItemId; readonly nominal: Day; readonly day: Day; readonly amount: Cents }> =>
  history(m, rows, calendar).extras.map(({ amount, day, nominal, plan }) => ({ plan, nominal, day, amount: Money.cents(amount) }))
