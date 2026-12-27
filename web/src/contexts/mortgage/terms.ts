import { Schema } from "effect"
import { AccountId, Cents, Day, Days, Money, PartId, ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import { Amount, amountOn, occurrences, Schedule } from "../scheduling/index.ts"

const opt = Schema.optionalKey

/** `schedule` and `amount` are parameters only so a version 5 file can be read with the words it used. */
export const mortgage = <S extends Schema.Constraint, A extends Schema.Constraint>(schedule: S, amount: A) =>
  Schema.Struct({
    accountID: AccountId,
    payFromAccountID: AccountId,
    /** What its regular payments settle. */
    paymentRuleID: ScheduledItemId,
    /** What's owed, as a **positive** figure. The ledger's account is negative. */
    balance: Cents,
    balanceDate: Day,
    balanceKnown: opt(Day),
    balanceInterest: opt(Schema.Struct({ owed: Schema.Finite, balance: Cents, day: Day })),
    annualRate: Schema.Finite,
    compounding: Schema.Literals(["semiAnnual", "monthly", "daily"]),
    daysPerYear: Schema.Finite,
    payments: Schema.Array(
      Schema.Struct({ id: PartId, from: Day, amount: Cents, taxPortion: Cents, note: Schema.String })
    ),
    paymentSchedule: schedule,
    originalAmount: Cents,
    termName: Schema.String,
    termStart: opt(Day),
    renewalDate: opt(Day),
    prepaymentLimitPerYear: opt(Cents),
    extras: Schema.Array(
      Schema.Struct({
        id: ScheduledItemId,
        name: Schema.String,
        amount,
        schedule,
        enabled: Schema.Boolean,
        matchText: Schema.Array(Schema.String)
      })
    ),
    paymentMatchText: Schema.Array(Schema.String)
  })
export const Mortgage = mortgage(Schedule, Amount)
export type Mortgage = typeof Mortgage.Type
export type ExtraPlan = Mortgage["extras"][number]
export type RegularPayment = Mortgage["payments"][number]

/** Interest for one day. A Canadian fixed mortgage compounds twice a year, so its days are worked back from that. */
export const dailyRate = ({ annualRate: r, compounding, daysPerYear: n }: Pick<Mortgage, "annualRate" | "compounding" | "daysPerYear">): number =>
  compounding === "semiAnnual"
    ? Math.pow(1 + r / 2, 2 / n) - 1
    : compounding === "monthly"
    ? Math.pow(1 + r / 12, 12 / n) - 1
    : r / n

/** What a year at the rate comes to, with its compounding. */
export const effectiveRate = (m: Mortgage): number => Math.pow(1 + dailyRate(m), m.daysPerYear) - 1

/** What a closed mortgage usually lets someone pay extra in a year: a fifth of what was borrowed. */
export const usualPrepaymentLimit = ({ originalAmount }: Pick<Mortgage, "originalAmount">): Cents => Money.rounded(originalAmount / 5)

/** The regular payment in force on a day. */
export const paymentOn = (m: Mortgage, day: Day): RegularPayment | undefined =>
  m.payments.toSorted((a, b) => a.from - b.from).findLast((p) => p.from <= day) ?? m.payments[0]

/** How many months back the last regular payment is looked for. */
const lookBackMonths = 13

/**
 * The interest built up on the balance's own day since the last regular payment, in cents with decimals. It's the figure
 * kept with the balance when that still stands, else worked out from the balance and the extra payments since.
 */
export const interestOwedAtBalance = (m: Mortgage, calendar: BusinessCalendar): number => {
  const on = m.balanceDate
  const regular = occurrences(m.paymentSchedule, Days.addMonths(on, -lookBackMonths), on, calendar)
    .reduce<Day | undefined>((last, o) => (last === undefined ? o.actual : Days.latest(last, o.actual)), undefined)
  if (regular === undefined || regular >= on) return 0
  // A fact about that day: an extra switched off since, or a new rate, doesn't change it.
  const kept = m.balanceInterest
  if (kept && kept.balance === m.balance && kept.day === on && kept.owed >= 0) return kept.owed

  const rate = dailyRate(m)
  const extras = m.extras.filter((p) => p.enabled).flatMap((p) =>
    occurrences(p.schedule, Days.addDays(regular, 1), on, calendar)
      .map((o) => ({ day: o.actual, amount: amountOn(p.amount, o.nominal) as number }))
  ).toSorted((a, b) => a.day - b.day)
  const total = (some: typeof extras): number => some.reduce((n, e) => n + e.amount, 0)
  const weighted = (from: Day, some: typeof extras): number => some.reduce((n, e) => n + e.amount * (e.day - from), 0)
  const owedSince = (from: Day, some: typeof extras): number => rate * (m.balance * (on - from) + weighted(from, some))

  // An extra that could pay off everything owed settled the interest up to it, so it's counted from the last such one.
  const settled = extras.findLastIndex((e, i) => {
    const after = m.balance + total(extras.slice(i + 1))
    const days = e.day - regular
    const took = rate * ((after + e.amount) * days + weighted(regular, extras.slice(0, i))) / (1 + rate * days)
    return took <= e.amount && after <= Math.round(took)
  })
  const last = extras[settled]
  return last ? owedSince(last.day, extras.slice(settled + 1)) : owedSince(regular, extras)
}
