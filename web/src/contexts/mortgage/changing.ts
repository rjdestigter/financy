import { Match, Result, Schema } from "effect"
import { type Cents, type Day, Days, type EntryId, type Moment, Money, type PartId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import { occurrences, problemWithAmount, problemWithDates, timesAYear } from "../scheduling/index.ts"
import { type HeldBalance, heldDay, knownDay, withBalance } from "./balance.ts"
import { payoffSchedule } from "./payoff-schedule.ts"
import { dailyRate, type ExtraPlan, interestOwedAtBalance, type Mortgage, paymentOn, type RegularPayment } from "./terms.ts"

/* What can be changed of a mortgage: a balance, its terms, the regular payment from a day on, and the extra payments. */

/** The terms that are changed one by one. An undefined one is taken away. */
export type TermDetails = {
  readonly [K in "annualRate" | "compounding" | "daysPerYear" | "originalAmount" | "prepaymentLimitPerYear" | "renewalDate" | "termName"]?: Mortgage[K] | undefined
}
export type ExtraDetails = Partial<Omit<ExtraPlan, "id">>

export type MortgageCommand =
  /** A mortgage where there's none. A household has one. */
  | { readonly kind: "setUp"; readonly mortgage: Mortgage }
  /** What's owed, as known on a day. Its account is told the same, which is what the rest is for. */
  | {
    readonly kind: "setBalance"; readonly owed: Cents; readonly known: Day; readonly since?: HeldBalance | undefined
    /** Someone puts the day right, so it can be before the one that's known. From anywhere else, an older balance isn't news. */
    readonly isCorrection?: true
    readonly today: Day; readonly setAt: Moment; readonly adjustment: EntryId
  }
  | { readonly kind: "editTerms"; readonly details: TermDetails }
  /** The regular payment from a day on. One that's from that day already is corrected, and so is the one with its id, which stays in its place among the others. */
  | { readonly kind: "setPayment"; readonly payment: RegularPayment }
  | { readonly kind: "removePayment"; readonly payment: PartId }
  | { readonly kind: "addExtra"; readonly extra: ExtraPlan }
  | { readonly kind: "editExtra"; readonly extra: ScheduledItemId; readonly details: ExtraDetails }
  | { readonly kind: "removeExtra"; readonly extra: ScheduledItemId }

export class MortgageRefusal extends Schema.TaggedError<MortgageRefusal>()("MortgageRefusal", {
  reason: Schema.Literals(["noMortgage", "alreadySetUp", "newerBalance", "badFigure", "badDates", "unknownPayment", "unknownExtra", "noName"]),
  message: Schema.String
}) {}
type Decided<A> = Result.Result<A, MortgageRefusal>
const refuse = (reason: MortgageRefusal["reason"], message: string) => Result.fail(new MortgageRefusal({ reason, message }))

// ── Whether a payment covers its interest ───────────────────────────────────────────────────────────────────────────

/** About what one regular payment has of interest in it, at today's balance and rate. */
export const interestPerPayment = (m: Pick<Mortgage, "annualRate" | "balance" | "compounding" | "daysPerYear" | "paymentSchedule">): Cents | undefined => {
  const times = timesAYear(m.paymentSchedule)
  return times === undefined ? undefined : Money.rounded(m.balance * dailyRate(m) * 365 / times)
}

/**
 * A payment ahead that pays off nothing, since it doesn't cover its own interest on what's owed by the time it starts. A figure was
 * misread, or it never ends. The one the balance counts already, and a change that no payment day before the payoff uses, don't matter.
 */
export const uncoveredPayment = (m: Mortgage, calendar: BusinessCalendar): { readonly payment: RegularPayment; readonly interest: Cents } | undefined => {
  const { rows } = payoffSchedule(m, calendar)
  const started = rows.flatMap((r, i) => {
    const payment = r.kind === "regular" ? paymentOn(m, r.day) : undefined, interest = interestPerPayment({ ...m, balance: rows[i - 1]?.balance ?? m.balance })
    return payment && interest !== undefined ? [{ payment, interest }] : []
  }).filter(({ payment }, i, all) => all[i - 1]?.payment !== payment)
  return started.find(({ interest, payment }) => payment.amount - payment.taxPortion <= interest)
}

/** How far ahead the next regular payment is looked for: a yearly one, moved for a holiday. */
const nextPaymentMonths = 13

/**
 * The first regular payment day on or after a day. One that's made earlier for a holiday is made, and counted, on the earlier day, so a new
 * amount for it starts then.
 */
export const nextPaymentDay = (m: Mortgage, from: Day, calendar: BusinessCalendar): Day | undefined => {
  const next = occurrences(m.paymentSchedule, from, Days.addMonths(from, nextPaymentMonths), calendar)[0]
  return next && Days.earliest(next.nominal, next.actual)
}
/** The day a new amount starts for the payment that's due, or made, on a day. */
export const paymentDayFor = (m: Mortgage, due: Day, calendar: BusinessCalendar): Day => {
  const its = occurrences(m.paymentSchedule, Days.addMonths(due, -1), Days.addMonths(due, 1), calendar), at = its.find((o) => o.nominal === due) ?? its.find((o) => o.actual === due)
  return at ? Days.earliest(at.nominal, at.actual) : due
}

// ── Extra payments ──────────────────────────────────────────────────────────────────────────────────────────────────

/** How an extra payment reads on a statement, until the person says otherwise. */
const usualMatchText = ["phone req", "mortgage", "mtg", "princ"]

/** One to start from: $1,000 on the 15th of each month from the next one, or the business day before. */
export const newExtra = (today: Day, id: ScheduledItemId): ExtraPlan => {
  const { month, year } = Days.civil(today)
  return {
    id, name: "New schedule", enabled: true, matchText: usualMatchText, amount: { kind: "fixed", amount: Money.cents(100_000) },
    schedule: { recurrence: { kind: "monthly", on: { kind: "day", day: 15 } }, shift: "before", calendar: "bank", start: Days.addMonths(Days.day(year, month, 1), 1), end: { kind: "never" } }
  }
}

const checkedExtra = (x: ExtraPlan): Decided<ExtraPlan> => {
  const amount = problemWithAmount(x.amount), dates = problemWithDates(x.schedule)
  return x.name.trim() === "" ? refuse("noName", "Give it a name.")
    : amount !== undefined ? refuse("badFigure", amount)
    : dates !== undefined ? refuse("badDates", dates)
    : Result.succeed({ ...x, name: x.name.trim() })
}

// ── Changing it ─────────────────────────────────────────────────────────────────────────────────────────────────────

const checkedTerms = (m: Mortgage): Decided<Mortgage> =>
  !(m.annualRate >= 0 && m.annualRate <= 0.25) ? refuse("badFigure", "A mortgage's rate is between 0% and 25%.")
    : !Number.isInteger(m.daysPerYear) || m.daysPerYear < 360 || m.daysPerYear > 366 ? refuse("badFigure", "A year has 360 to 366 days here.")
    : m.originalAmount < 0 || (m.prepaymentLimitPerYear ?? 0) < 0 ? refuse("badFigure", "The amount can't be less than zero.")
    : Result.succeed({ ...m, termName: m.termName.trim() })

const checkedPayment = (p: RegularPayment): Decided<RegularPayment> =>
  p.amount <= 0 ? refuse("badFigure", "The payment should be more than zero.")
    : p.taxPortion < 0 || p.taxPortion >= p.amount ? refuse("badFigure", "The property tax part is zero or more, and less than the payment.")
    : Result.succeed(p)

/** The changed terms over its own, without what's undefined. */
const edited = (m: Mortgage, details: TermDetails): Mortgage =>
  Object.fromEntries(Object.entries({ ...m, ...details }).filter(([, value]) => value !== undefined)) as Mortgage

/** Other extra payments. The interest that had built up by the balance's day is a fact about that day, so what it was taken for stays. */
const withExtras = (m: Mortgage, extras: Mortgage["extras"], calendar: BusinessCalendar): Mortgage => {
  const now = { ...m, extras }, owed = interestOwedAtBalance(m, calendar)
  return interestOwedAtBalance(now, calendar) === owed ? now : { ...now, balanceInterest: { owed, balance: m.balance, day: m.balanceDate } }
}

const noExtra = () => refuse("unknownExtra", "That extra payment isn't there any more.")

const setUp = (m: Mortgage): Decided<Mortgage> =>
  m.balance <= 0 ? refuse("badFigure", "What's owed should be more than zero.")
    : m.payments.length === 0 ? refuse("unknownPayment", "A mortgage needs its regular payment.")
    : Result.flatMap(Result.all(m.payments.map(checkedPayment)), (payments) => checkedTerms({ ...m, payments }))

export const handle = (m: Mortgage | undefined, command: MortgageCommand, calendar: BusinessCalendar): Decided<Mortgage> => {
  if (command.kind === "setUp") return m ? refuse("alreadySetUp", "A mortgage is set up already.") : setUp(command.mortgage)
  if (!m) return refuse("noMortgage", "There's no mortgage set up.")
  return Match.value(command).pipe(Match.discriminatorsExhaustive("kind")({
    setBalance: ({ isCorrection, known, owed, since, today }): Decided<Mortgage> => {
      const newest = knownDay(m)
      return owed < 0 ? refuse("badFigure", "What's owed can't be less than zero.")
        : known > today ? refuse("badDates", "Pick today or an earlier day: a balance is one the mortgage has had.")
        : known < newest && !isCorrection ? refuse("newerBalance", `There's a newer balance already, from ${Days.mediumDate(newest)}. Pick that day or a later one.`)
        : Result.succeed(withBalance(m, { balance: owed, day: heldDay(m, known, calendar), known }, calendar, since))
    },
    editTerms: ({ details }) => checkedTerms(edited(m, details)),
    setPayment: ({ payment }): Decided<Mortgage> => {
      const at = m.payments.findIndex((x) => x.id === payment.id), same = at >= 0 ? at : m.payments.findLastIndex((x) => x.from === payment.from), was = m.payments[same]
      // One that's moved onto or past another would leave two for the same time, or change what was paid before.
      const passed = was && m.payments.find((x) => x.from !== was.from && Math.sign(x.from - was.from) !== Math.sign(x.from - payment.from))
      return passed ? refuse("badDates", `Another payment starts on ${Days.mediumDate(passed.from)}. Pick a day that's ${passed.from < was.from ? "after" : "before"} it.`)
        : Result.map(checkedPayment(payment), (p) => ({ ...m, payments: was ? m.payments.with(same, { ...p, id: was.id }) : [...m.payments, p] }))
    },
    removePayment: ({ payment }): Decided<Mortgage> =>
      !m.payments.some((p) => p.id === payment) ? refuse("unknownPayment", "That payment isn't there any more.")
        : m.payments.length === 1 ? refuse("unknownPayment", "A mortgage needs its regular payment.")
        : Result.succeed({ ...m, payments: m.payments.filter((p) => p.id !== payment) }),
    addExtra: ({ extra }) => Result.map(checkedExtra(extra), (x) => withExtras(m, [...m.extras, x], calendar)),
    editExtra: ({ details, extra }): Decided<Mortgage> => {
      const at = m.extras.findIndex((x) => x.id === extra), was = m.extras[at]
      return was ? Result.map(checkedExtra({ ...was, ...details }), (x) => withExtras(m, m.extras.with(at, x), calendar)) : noExtra()
    },
    removeExtra: ({ extra }): Decided<Mortgage> =>
      m.extras.some((x) => x.id === extra) ? Result.succeed(withExtras(m, m.extras.filter((x) => x.id !== extra), calendar)) : noExtra()
  }))
}
