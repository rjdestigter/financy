import { monthsBetween } from "../../contexts/budgeting/index.ts"
import { businessCalendar } from "../../contexts/calendar/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { type CategoryRole, register, type RegisterRow } from "../../contexts/ledger/index.ts"
import {
  dailyRate, effectiveRate, interestByTerms, type Mortgage, mostYears, owedOn, paidIn, paymentOn, type PayoffSchedule, payoffSchedule, regularDateNear, uncoveredPayment, usualPrepaymentLimit
} from "../../contexts/mortgage/index.ts"
import { type Cents, type Day, Days, Money, remembered } from "../../shared-kernel/index.ts"

/* What the Mortgage screen tells: when it's gone, what the extra payments do, and what was paid and is still to be. */

const money = Money.formatMoney, whole = (c: Cents): string => money(c, { decimals: false })
const monthOf = (d: Day): string => `${Days.monthName(d)} ${Days.civil(d).year}`
const percent = (rate: number, places: number): string => `${(rate * 100).toFixed(places)}%`

/** "5 years 2 months" */
export const yearsAndMonths = (months: number): string => {
  const count = (n: number, one: string) => (n === 0 ? [] : [`${n} ${one}${n === 1 ? "" : "s"}`])
  return [...count(Math.floor(months / 12), "year"), ...count(months % 12, "month")].join(" ")
}

/** With the extra payments, and as it would go without them. */
export interface Payoff {
  readonly mortgage: Mortgage
  readonly planned: PayoffSchedule
  readonly regularOnly: PayoffSchedule
}
export const payoffOf = remembered((h: Household): Payoff | undefined => {
  const { daysOff, mortgage } = h, calendar = businessCalendar(daysOff)
  return mortgage && { mortgage, planned: payoffSchedule(mortgage, calendar), regularOnly: payoffSchedule(mortgage, calendar, { extras: false }) }
})

// ── When it's gone ──────────────────────────────────────────────────────────────────────────────────────────────────

export const subtitleOf = ({ renewalDate, termName }: Mortgage): string =>
  [...(termName === "" ? [] : [termName]), ...(renewalDate === undefined ? [] : [`renews ${Days.mediumDate(renewalDate)}`])].join(", ")

/** A payment that doesn't cover its interest never ends the mortgage: a figure isn't right, or it's what a renewal brought. */
const uncoveredWords = (h: Household, m: Mortgage): string | undefined => {
  const short = uncoveredPayment(m, businessCalendar(h.daysOff))
  return short && `The payment of ${money(short.payment.amount)} doesn't cover its interest, about ${money(short.interest)} each time, so nothing gets paid off. Check the rate, the balance and the payment.`
}

export interface Headline {
  /** "June 2041" */
  readonly month: string | undefined
  /** "5 years 2 months early" */
  readonly early: string | undefined
  readonly words: ReadonlyArray<string>
  readonly warning: string | undefined
}

export const headline = (h: Household, { mortgage: m, planned, regularOnly }: Payoff): Headline => {
  const end = planned.payoffDay, alone = regularOnly.payoffDay, warning = uncoveredWords(h, m)
  if (m.balance <= 0) return { month: monthOf(m.balanceDate), early: undefined, warning: undefined, words: ["Nothing is owed any more."] }
  if (end === undefined) return { month: undefined, early: undefined, warning, words: warning === undefined ? [`It isn't paid off within ${mostYears} years at this rate and payment.`] : [] }
  const saved = alone === undefined ? 0 : regularOnly.totalInterest - planned.totalInterest, early = alone === undefined ? 0 : monthsBetween(end, alone)
  return {
    month: monthOf(end), early: early > 0 ? `${yearsAndMonths(early)} early` : undefined, warning,
    words: [
      ...(alone === undefined ? [`Regular payments alone wouldn't finish within ${mostYears} years.`]
        : saved > 0 ? [`Regular payments alone would finish in ${monthOf(alone)}. The extra payments save ${whole(Money.cents(saved))} in interest.`] : []),
      ...(m.renewalDate === undefined ? []
        : [end <= m.renewalDate ? `That's before your term renews on ${Days.mediumDate(m.renewalDate)}, so there's no renewal to negotiate.` : `Your term renews on ${Days.mediumDate(m.renewalDate)}, before it's paid off.`])
    ]
  }
}

export interface Figure { readonly label: string; readonly value: string; readonly note: string }

export const owedToday = (h: Household, m: Mortgage, today: Day): Cents => owedOn(m, today, businessCalendar(h.daysOff)).balance

export const figures = (h: Household, m: Mortgage, today: Day): ReadonlyArray<Figure> => {
  const pays = paymentOn(m, today), isMonthly = m.paymentSchedule.recurrence.kind === "monthly"
  return [
    { label: "Balance today", value: whole(owedToday(h, m, today)), note: `Statement ${Days.mediumDate(m.balanceDate)}` },
    { label: "Rate", value: percent(m.annualRate, 2), note: `${percent(effectiveRate(m), 2)} effective` },
    { label: isMonthly ? "Monthly payment" : "Regular payment", value: money(pays?.amount ?? Money.zero), note: pays && pays.taxPortion > 0 ? `Incl. ${money(pays.taxPortion)} property tax` : "No property tax in it" },
    { label: "Original amount", value: Money.compactMoney(m.originalAmount), note: m.termName }
  ]
}

/** What the interest is worked out from. */
export const rateRows = (m: Mortgage): ReadonlyArray<{ readonly label: string; readonly value: string }> => [
  { label: "Daily rate", value: percent(dailyRate(m), 6) }, { label: "Effective annual", value: percent(effectiveRate(m), 4) }
]

// ── The balance over time ───────────────────────────────────────────────────────────────────────────────────────────

export interface OwedAt { readonly day: Day; readonly balance: Cents }
export interface BalanceOverTime {
  /** From the balances on its statements. */
  readonly statements: ReadonlyArray<OwedAt>
  readonly planned: ReadonlyArray<OwedAt>
  /** None when there are no extra payments to compare with. */
  readonly regularOnly: ReadonlyArray<OwedAt>
  readonly payoffDay: Day | undefined
}

/** What's owed at the end of each month, through the one it's paid off in. */
const monthEnds = (m: Mortgage, { payoffDay, rows }: PayoffSchedule): ReadonlyArray<OwedAt> => {
  const ends = [...Map.groupBy(rows, (r) => Days.lastOfMonth(Days.civil(r.day).year, Days.civil(r.day).month))].map(([day, of]): OwedAt => ({ day: day > (payoffDay ?? day) ? payoffDay ?? day : day, balance: of.at(-1)!.balance }))
  return [{ day: m.balanceDate, balance: m.balance }, ...ends.filter((e) => e.day > m.balanceDate)]
}

export const balanceOverTime = (h: Household, { mortgage: m, planned, regularOnly }: Payoff): BalanceOverTime => ({
  statements: paidIn(m, register(h.ledger), businessCalendar(h.daysOff)).flatMap(({ row: { day, posting: { bank } } }) => (bank?.balance === undefined ? [] : [{ day, balance: Money.cents(Math.abs(bank.balance)) }])),
  planned: monthEnds(m, planned), regularOnly: planned.rows.some((r) => r.kind === "extra") ? monthEnds(m, regularOnly) : [], payoffDay: planned.payoffDay
})

// ── Extra payments against the limit ────────────────────────────────────────────────────────────────────────────────

export interface ExtraInYear {
  readonly year: number
  readonly planned: Cents
  readonly limit: Cents
  readonly over: Cents
  /** The limit is the usual one: none was given. */
  readonly isUsual: boolean
  /** "Within the usual 20% limit" */
  readonly says: string
  /** "$5,000 of $74,400 (20%) in 2027" */
  readonly of: string
}

export const extraNextYear = ({ mortgage: m, planned: { rows } }: Payoff, today: Day): ExtraInYear => {
  const year = Days.civil(today).year + 1, planned = Money.sum(rows.filter((r) => r.kind === "extra" && Days.civil(r.day).year === year).map((r) => r.principal))
  const isUsual = m.prepaymentLimitPerYear === undefined, limit = m.prepaymentLimitPerYear ?? usualPrepaymentLimit(m), over = Money.cents(Math.max(planned - limit, 0)), name = isUsual ? "the usual 20% limit" : "your prepayment limit"
  return { year, planned, limit, over, isUsual, says: over > 0 ? `${whole(over)} over ${name}` : `Within ${name}`, of: `${whole(planned)} of ${whole(limit)}${isUsual ? " (20%)" : ""} in ${year}` }
}

// ── What was paid, and what's still to be ───────────────────────────────────────────────────────────────────────────

export interface PaymentRow {
  readonly key: string
  readonly day: Day
  /** "Payment" or "Extra". */
  readonly isExtra: boolean
  readonly payment: Cents
  /** As the loan's terms have it, to hold the bank's figure against. */
  readonly interest?: Cents | undefined
  /** What the bank's own balances say it charged. */
  readonly charged?: Cents | undefined
  readonly principal?: Cents | undefined
  readonly balance?: Cents | undefined
  readonly movedReason?: string | undefined
}

/** How far back payments that were made are shown, and how far off a side of one can be, in days. */
const monthsBack = 3, daysOffAtMost = 5

type Arrived = ReturnType<typeof paidIn>[number]
/**
 * What arrived with what was sent for it, each once: of one move, else of one amount and within days of each other, the oldest first
 * and rather one that's for the same kind of payment.
 */
const sidesTogether = (arrived: ReadonlyArray<Arrived>, sent: ReadonlyArray<RegisterRow>, forRegular: (r: RegisterRow) => boolean): ReadonlyArray<Arrived & { readonly sent: RegisterRow | undefined }> => {
  const oldestFirst = sent.toSorted((a, b) => a.day - b.day)
  const near = (a: Arrived, s: RegisterRow): boolean => s.amount === -a.row.amount && Math.abs(s.day - a.row.day) <= daysOffAtMost
  const ways = [(a: Arrived, s: RegisterRow) => s.entry === a.row.entry, (a: Arrived, s: RegisterRow) => near(a, s) && forRegular(s) !== a.isExtra, near]
  const sides = ways.reduce<ReadonlyMap<Arrived, RegisterRow>>((found, fits) => arrived.reduce((now, a) => {
    const taken = new Set(now.values()), side = now.has(a) ? undefined : oldestFirst.find((s) => !taken.has(s) && fits(a, s))
    return side ? new Map([...now, [a, side]]) : now
  }, found), new Map())
  return arrived.map((a) => ({ ...a, sent: sides.get(a) }))
}

/** What was paid lately. A payment is on its own account's statement, on the mortgage's, or on both; it's here once. */
export const paidLately = (h: Household, m: Mortgage, today: Day): ReadonlyArray<PaymentRow> => {
  const rows = register(h.ledger), calendar = businessCalendar(h.daysOff), from = Days.addMonths(today, -monthsBack), plans = new Set(m.extras.map((x) => x.id))
  const roleOf = new Map(h.ledger.categories.map((c) => [c.id, c.role])), part = (r: RegisterRow | undefined, role: CategoryRole): Cents | undefined => {
    const mine = r?.parts.filter((p) => p.line?.workedOut && p.category !== undefined && roleOf.get(p.category) === role) ?? []
    return mine.length === 0 ? undefined : Money.negate(Money.sum(mine.map((p) => p.amount)))
  }
  // One whose schedule was deleted since still went to the mortgage: it's filed as an extra payment.
  const isFiledAsExtra = (r: RegisterRow): boolean => r.parts.some((p) => p.category !== undefined && roleOf.get(p.category) === "extraMortgage")
  const forRegular = (r: RegisterRow): boolean => r.posting.settles?.item === m.paymentRuleID
  const sent = rows.filter((r) => r.account === m.payFromAccountID && r.amount < 0 && (forRegular(r) || (r.posting.settles && plans.has(r.posting.settles.item)) || isFiledAsExtra(r)))
  const arrived = paidIn(m, rows, calendar).filter(({ row }) => row.amount > 0)
  const both = sidesTogether(arrived, sent, forRegular), seen = new Set(both.map((b) => b.sent)), byTerms = interestByTerms(m, rows, calendar, today)
  // Two for one date keep their turns by the order recorded.
  const regular = sent.filter(forRegular)
  // What's recorded goes by what the bank charged, where that's known.
  const estimated = (row: RegisterRow, sent: RegisterRow | undefined): Cents | undefined => {
    const nominal = sent?.posting.settles?.nominal ?? regularDateNear(m, row.day, daysOffAtMost, calendar)
    const turn = sent ? regular.filter((s) => s.posting.settles?.nominal === nominal).indexOf(sent) + 1 : 1
    return nominal === undefined ? undefined : byTerms({ nominal, turn: Math.max(turn, 1), amount: row.amount, day: sent?.day ?? row.day })
  }
  return [
    ...both.map(({ charged, isExtra, row, sent }): PaymentRow => ({
      key: row.row, day: row.day, isExtra, payment: row.amount, charged, interest: (charged === undefined ? part(sent, "mortgageInterest") : undefined) ?? (isExtra ? undefined : estimated(row, sent)), principal: part(sent, "mortgagePrincipal"),
      balance: row.posting.bank?.balance === undefined ? undefined : Money.cents(Math.abs(row.posting.bank.balance))
    })),
    ...sent.filter((s) => !seen.has(s)).map((s): PaymentRow => ({
      key: s.row, day: s.day, isExtra: !forRegular(s), payment: Money.negate(s.amount), interest: part(s, "mortgageInterest"), principal: part(s, "mortgagePrincipal")
    }))
  ].filter((r) => r.day >= from && r.day <= today).toSorted((a, b) => a.day - b.day || Number(a.isExtra) - Number(b.isExtra))
}

/** The most payments ahead that are listed. */
export const mostListed = 400

/** The payments still to come: what's owed today has the ones by then in it. */
export const paidAhead = ({ planned }: Payoff, today: Day): ReadonlyArray<PaymentRow> => planned.rows.filter((r) => r.day > today).slice(0, mostListed).map((r, i): PaymentRow => ({
  key: `${i}|${r.day}`, day: r.day, isExtra: r.kind === "extra", payment: r.payment, principal: r.principal, balance: r.balance,
  ...(r.kind === "extra" && r.interest === 0 ? {} : { interest: r.interest })
}))
