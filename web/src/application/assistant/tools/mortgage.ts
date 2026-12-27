import { monthsBetween } from "../../../contexts/budgeting/index.ts"
import { businessCalendar } from "../../../contexts/calendar/index.ts"
import type { Household } from "../../../contexts/household/index.ts"
import { findAccount, register, type RegisterRow } from "../../../contexts/ledger/index.ts"
import { effectiveRate, type ExtraPlan, type Mortgage, mostYears, paymentOn, type PayoffRow } from "../../../contexts/mortgage/index.ts"
import { occurrences, typicalAmount } from "../../../contexts/scheduling/index.ts"
import { type Day, Days, Money } from "../../../shared-kernel/index.ts"
import { extraNextYear, owedToday, type Payoff, payoffOf } from "../../mortgage/payoff.ts"
import { howOften } from "../how-often.ts"
import { type Asked, dollars, nothing, shows, tool } from "../tool.ts"
import { accountName, iso } from "../words.ts"

/* The mortgage as its screen shows it, from the same schedule. */

/** The payments ahead that are listed. */
const nextListed = 12

const yearOf = (d: Day): number => Days.civil(d).year
const compoundingWords: Readonly<Record<Mortgage["compounding"], string>> = { semiAnnual: "Twice a year", monthly: "Monthly", daily: "Daily" }

const rowOf = ({ extras }: Mortgage) => (r: PayoffRow) => ({
  date: iso(r.day), kind: r.kind, payment: dollars(r.payment), interest: dollars(r.interest), principal: dollars(r.principal), owedAfter: dollars(r.balance),
  propertyTax: r.tax === 0 ? undefined : dollars(r.tax), extraPayment: r.plan && extras.find((x) => x.id === r.plan)?.name,
  moved: r.day === r.nominal ? undefined : `Moved from ${Days.shortDate(r.nominal)}`
})

const regularPayment = ({ household: h, today }: Asked, m: Mortgage, ahead: ReadonlyArray<PayoffRow>) => {
  const now = paymentOn(m, today), next = ahead.find((r) => r.kind === "regular")
  return {
    from: accountName(h, m.payFromAccountID), frequency: howOften(m.paymentSchedule), ...(now ? { amount: dollars(now.amount), propertyTax: dollars(now.taxPortion) } : {}),
    next: next && rowOf(m)(next),
    changes: m.payments.toSorted((a, b) => a.from - b.from).map((p) => ({ from: iso(p.from), amount: dollars(p.amount), propertyTax: dollars(p.taxPortion), note: p.note || undefined }))
  }
}

const payoffWords = ({ mortgage: { renewalDate }, planned, regularOnly }: Payoff, ahead: ReadonlyArray<PayoffRow>) => {
  const end = planned.payoffDay, alone = regularOnly.payoffDay
  return {
    ...(end === undefined ? { note: `Not paid off within the ${mostYears} years the forecast runs, at this payment.` }
      : { date: iso(end), beforeRenewal: renewalDate === undefined ? undefined : end <= renewalDate, interestStillToPay: dollars(Money.sum(ahead.map((r) => r.interest))) }),
    ...(alone === undefined ? {} : {
      regularPaymentsAlone: iso(alone),
      ...(end === undefined ? {} : { monthsEarly: Math.max(0, monthsBetween(end, alone)), interestSavedByExtras: dollars(Money.cents(Math.max(0, regularOnly.totalInterest - planned.totalInterest))) })
    })
  }
}

/** An extra payment, one-time or repeating: its name and when it's due. */
export const extraInShort = ({ daysOff }: Household, today: Day) => (x: ExtraPlan) => {
  const { end, recurrence, start } = x.schedule, next = x.enabled ? occurrences(x.schedule, today, Days.addMonths(today, 24), businessCalendar(daysOff))[0] : undefined
  return {
    name: x.name, enabled: x.enabled, ...(recurrence.kind === "once" ? { frequency: "once", date: iso(recurrence.on) }
      : { frequency: howOften(x.schedule), startDate: iso(start), endDate: end.kind === "on" ? iso(end.day) : undefined, nextDue: next && iso(next.actual) })
  }
}

/** The whole of one: also how much, what's been paid of it, and what's to come. */
const extraPayment = ({ household: h, today }: Asked, m: Mortgage, ahead: ReadonlyArray<PayoffRow>, rows: ReadonlyArray<RegisterRow>) => (x: ExtraPlan) => {
  const made = rows.filter((r) => r.account === m.payFromAccountID && r.amount < 0 && r.posting.settles?.item === x.id).toSorted((a, b) => a.day - b.day), toCome = ahead.filter((r) => r.plan === x.id)
  // A one-time payment is due on its day as it's moved off a weekend or holiday, as the forecast has it.
  const isMissed = x.schedule.recurrence.kind === "once" && made.length === 0 && toCome.length === 0 && occurrences(x.schedule, m.balanceDate, today, businessCalendar(h.daysOff)).length > 0
  return {
    ...extraInShort(h, today)(x), amount: dollars(typicalAmount(x.amount)), made: made.length === 0 ? undefined : made.map((r) => ({ date: iso(r.day), amount: dollars(Money.negate(r.amount)) })),
    stillToCome: toCome[0] && { count: toCome.length, total: dollars(Money.sum(toCome.map((r) => r.payment))), next: rowOf(m)(toCome[0]) },
    note: isMissed ? "Its day has passed and no payment was recorded for it." : undefined
  }
}

const mortgage = (asked: Asked) => {
  const { household: h, today } = asked, payoff = payoffOf(h)
  if (!payoff) return shows({ today: iso(today), mortgage: null, note: "No mortgage set up. An assistant can set one up from the mortgage statement with set_up_mortgage." })
  const { mortgage: m, planned } = payoff, ahead = planned.rows.filter((r) => r.day > today), next = extraNextYear(payoff, today), end = planned.payoffDay
  const yearEnds = [...Map.groupBy(planned.rows, (r) => yearOf(r.day))].filter(([year]) => year >= yearOf(today)).map(([year, rows]) => ({ year, owed: dollars(rows.at(-1)!.balance) }))
  return shows({
    today: iso(today), account: findAccount(h.ledger, m.accountID)?.name ?? "Mortgage", paidOff: m.balance <= 0 || (end !== undefined && end <= today) || undefined,
    owedToday: dollars(owedToday(h, m, today)), lastBalance: { owed: dollars(m.balance), asOf: iso(m.balanceDate) },
    rate: { yearly: m.annualRate, effectiveYearly: Number(effectiveRate(m).toFixed(6)), compounding: compoundingWords[m.compounding] },
    term: { name: m.termName, originalAmount: dollars(m.originalAmount), start: m.termStart === undefined ? undefined : iso(m.termStart), renews: m.renewalDate === undefined ? undefined : iso(m.renewalDate) },
    regularPayment: regularPayment(asked, m, ahead), payoff: payoffWords(payoff, ahead), owedAtYearEnd: yearEnds,
    nextPayments: ahead.slice(0, nextListed).map(rowOf(m)), extraPayments: m.extras.map(extraPayment(asked, m, ahead, register(h.ledger))),
    prepayments: {
      year: next.year, extrasPlanned: dollars(next.planned), limit: dollars(next.limit), limitFrom: next.isUsual ? "the usual 20% of the original amount" : "the agreement",
      overBy: next.over > 0 ? dollars(next.over) : undefined
    },
    notes: [
      "Rates are fractions: 0.0429 is 4.29%. Each regular payment includes its property tax part, which goes to the property tax account, not the mortgage.",
      "Interest builds up daily and is charged with each regular payment; extra payments go straight to principal. Figures after today are the app's forecast from the last balance, an estimate rather than the lender's numbers.",
      "The person changes the mortgage on Financy's Mortgage screen, or an assistant with update_mortgage."
    ]
  })
}

export const seeingTheMortgage = { get_mortgage: tool("The mortgage as the app's Mortgage screen shows it, to answer \"how's my mortgage?\" or \"when will it be paid off?\": what's owed today and on the last statement, the interest rate and how it compounds, the term and when it renews, the regular payment (with its property tax part) and how often it's made, the next payments split into interest and principal, the payoff date with the extra payments and with regular payments alone and the interest the extras save, what's owed at the end of each year, and each extra payment, one-time or repeating: its amount, when it's due, the ones already made and those still to come, with next year's extras against the prepayment limit.", nothing, (_, asked) => mortgage(asked)) }
