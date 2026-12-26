import { type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import { amountOn, type Occurrence, occurrences } from "../scheduling/index.ts"
import { dailyRate, type ExtraPlan, interestOwedAtBalance, type Mortgage, paymentOn } from "./terms.ts"

/** One payment on the way to paying the mortgage off, and what it does. */
export interface PayoffRow {
  readonly day: Day
  readonly nominal: Day
  readonly kind: "regular" | "extra"
  /** The extra-payment plan it belongs to. */
  readonly plan: ScheduledItemId | undefined
  /** What leaves the paying account: interest, tax and principal. */
  readonly payment: Cents
  readonly interest: Cents
  readonly tax: Cents
  readonly principal: Cents
  /** What's owed after it. */
  readonly balance: Cents
  /** Interest built up and not yet charged after it, in cents with decimals. */
  readonly interestOwed: number
}

export interface PayoffSchedule {
  readonly rows: ReadonlyArray<PayoffRow>
  /** The day nothing's owed any more: the balance's own when that's already so. Undefined if it isn't paid off in time. */
  readonly payoffDay: Day | undefined
  readonly totalInterest: Cents
}

/** The furthest a schedule goes, paid off or not. */
export const mostYears = 30

interface Due {
  readonly day: Day
  readonly nominal: Day
  readonly amount: Cents
  readonly plan: ScheduledItemId | undefined
}

/** Everything due, in order. On one day the regular payment goes before an extra one. */
const paymentsDue = (m: Mortgage, calendar: BusinessCalendar, years: number, extras: boolean): ReadonlyArray<Due> => {
  const from = Days.addDays(m.balanceDate, 1), through = Days.addMonths(from, years * 12)
  const regular = occurrences(m.paymentSchedule, from, through, calendar).map((o): Due => ({
    day: o.actual, nominal: o.nominal, amount: paymentOn(m, o.actual)?.amount ?? Money.zero, plan: undefined
  }))
  const extra = m.extras.filter((p) => extras && p.enabled).flatMap((p) =>
    occurrences(p.schedule, from, through, calendar).map((o): Due => ({
      day: o.actual, nominal: o.nominal, amount: amountOn(p.amount, o.nominal), plan: p.id
    }))
  )
  return [...regular, ...extra]
    .toSorted((a, b) => a.day - b.day || Number(a.plan !== undefined) - Number(b.plan !== undefined))
}

/** What's owed as the schedule goes along. */
interface Owed {
  readonly day: Day
  readonly balance: number
  readonly interest: number
}

/** An extra payment goes to principal. One that pays everything off settles the interest built up first. */
const payExtra = (due: Due, owed: Owed): PayoffRow => {
  const balance = Math.round(owed.balance)
  const paysOff = due.amount >= balance
  const charged = paysOff ? Math.round(owed.interest) : 0
  const interest = Math.min(charged, due.amount)
  const principal = Math.min(due.amount - interest, balance)
  return {
    ...rowFor(due, interest, 0, principal, owed),
    interestOwed: !paysOff ? owed.interest : interest === charged ? 0 : owed.interest - interest
  }
}

/** A regular payment is property tax, the interest built up, and principal with the rest. */
const payRegular = (m: Mortgage, due: Due, owed: Owed): PayoffRow => {
  const interest = Math.round(owed.interest)
  const tax = paymentOn(m, due.day)?.taxPortion ?? 0
  const principal = Math.min(due.amount - tax - interest, Math.round(owed.balance))
  return rowFor(due, interest, tax, principal, owed)
}

const rowFor = (due: Due, interest: number, tax: number, principal: number, owed: Owed): PayoffRow => ({
  day: due.day,
  nominal: due.nominal,
  kind: due.plan === undefined ? "regular" : "extra",
  plan: due.plan,
  payment: Money.cents(interest + tax + principal),
  interest: Money.cents(interest),
  tax: Money.cents(tax),
  principal: Money.cents(principal),
  balance: Money.cents(Math.round(owed.balance) - principal),
  interestOwed: 0
})

/**
 * The mortgage from its known balance on. Interest builds up daily on what's owed and is charged with each regular
 * payment, and in an extra payment that pays it all off, as a Canadian lender does it.
 */
export const payoffSchedule = (
  m: Mortgage,
  calendar: BusinessCalendar,
  { extras = true, years = mostYears }: { readonly extras?: boolean; readonly years?: number } = {}
): PayoffSchedule => {
  const rate = dailyRate(m)
  const rows: Array<PayoffRow> = []
  let owed: Owed = { day: m.balanceDate, balance: m.balance, interest: interestOwedAtBalance(m, calendar) }
  for (const due of paymentsDue(m, calendar, years, extras)) {
    if (owed.balance <= 0) break
    const now = { ...owed, day: due.day, interest: owed.interest + owed.balance * rate * (due.day - owed.day) }
    const row = due.plan === undefined ? payRegular(m, due, now) : payExtra(due, now)
    rows.push(row)
    owed = { day: due.day, balance: row.balance, interest: row.interestOwed }
  }
  return {
    rows,
    payoffDay: owed.balance <= 0 ? owed.day : undefined,
    totalInterest: Money.sum(rows.map((r) => r.interest))
  }
}

/** What's owed on a day from the balance's own on: after that day's payments, with the interest built up since. */
export const owedOn = (
  m: Mortgage,
  day: Day,
  calendar: BusinessCalendar
): { readonly balance: Cents; readonly interest: number } => {
  const start = { day: m.balanceDate, balance: m.balance, interestOwed: interestOwedAtBalance(m, calendar) }
  if (day <= m.balanceDate) return { balance: start.balance, interest: start.interestOwed }
  const years = Days.civil(day).year - Days.civil(m.balanceDate).year + 1
  const last = payoffSchedule(m, calendar, { years }).rows.findLast((r) => r.day <= day) ?? start
  return { balance: last.balance, interest: last.interestOwed + last.balance * dailyRate(m) * (day - last.day) }
}

/** The schedule's own row for a payment on its payoff day, when `usual` is what's paid until then. */
const until = (
  { payoffDay }: PayoffSchedule,
  o: Occurrence,
  usual: Cents,
  own: () => PayoffRow | undefined
): Cents | undefined =>
  payoffDay === undefined || o.actual < payoffDay ? usual : o.actual === payoffDay ? own()?.payment : undefined

/** The schedule's regular payment due on a date: the second of two with turn 2. */
export const regularRow = (s: PayoffSchedule, { nominal, turn }: Pick<Occurrence, "nominal" | "turn">) =>
  s.rows.filter((r) => r.kind === "regular" && r.nominal === nominal)[turn - 1]

/** The same for an extra payment. */
export const extraRow = (plan: ExtraPlan, s: PayoffSchedule, { nominal, turn }: Pick<Occurrence, "nominal" | "turn">) =>
  s.rows.filter((r) => r.plan === plan.id && r.nominal === nominal)[turn - 1]

/** What leaves the paying account for a regular payment, or undefined once there's none to make. */
export const regularPaid = (m: Mortgage, s: PayoffSchedule, o: Occurrence): Cents | undefined =>
  until(s, o, paymentOn(m, o.actual)?.amount ?? Money.zero, () => regularRow(s, o))

/** What leaves the paying account for an extra payment, or undefined once nothing's left to pay. */
export const extraPaid = (plan: ExtraPlan, s: PayoffSchedule, o: Occurrence): Cents | undefined =>
  until(s, o, amountOn(plan.amount, o.nominal), () => extraRow(plan, s, o))
