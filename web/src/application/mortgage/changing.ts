import { Result } from "effect"
import { businessCalendar } from "../../contexts/calendar/index.ts"
import { change, type Household, type HouseholdCommand } from "../../contexts/household/index.ts"
import { findAccount } from "../../contexts/ledger/index.ts"
import {
  type ExtraDetails, type ExtraPlan, type HeldBalance, knownDay, type Mortgage, type MortgageCommand, newExtra, paymentOn, type RegularPayment, type TermDetails
} from "../../contexts/mortgage/index.ts"
import { amountOn, occurrences } from "../../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, type EntryId, Money, type PartId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { type Dealing, doing, type Fresh, refuse, together } from "../dealing.ts"
import type { ComingDate } from "../scheduled.ts"
import { splitAgain } from "../statement-entries.ts"

/* What the Mortgage screen changes. The payments that are here already are split again by what it says then, all with one Undo. */

const money = Money.formatMoney
/** Several changes at once, with what's recorded split again after the last. */
export const changeMortgage = (h: Household, commands: ReadonlyArray<MortgageCommand>, fresh: Fresh, says: string | ((after: Household) => string)): Dealing => {
  const changes = commands.map((command): HouseholdCommand => ({ domain: "mortgage", command }))
  const split = Result.match(change(h, together(changes)), { onFailure: () => undefined, onSuccess: (after) => splitAgain(after, fresh) })
  return doing(h, together([...changes, ...(split ? [split] : [])]), says)
}
const mortgage = (h: Household, command: MortgageCommand, fresh: Fresh, says: string | ((after: Household) => string)): Dealing => changeMortgage(h, [command], fresh, says)
const withMortgage = (h: Household, deal: (m: Mortgage) => Dealing): Dealing => (h.mortgage ? deal(h.mortgage) : refuse("There's no mortgage set up."))

// ── What's owed ─────────────────────────────────────────────────────────────────────────────────────────────────────

const setBalance = (h: Household, owed: Cents, known: Day, since: HeldBalance | undefined, today: Day, fresh: Fresh): Dealing =>
  mortgage(h, { kind: "setBalance", owed, known, since, isCorrection: true, today, setAt: fresh.now, adjustment: fresh.id() as EntryId }, fresh, ({ mortgage: m }) => `The mortgage is ${money(owed)} owed as of ${Days.mediumDate(m?.balanceDate ?? known)}.`)

/** A new amount corrects what's owed on the day it was known for. `since` is the balance from before the first change of a visit. */
export const setOwed = (h: Household, owed: Cents, since: HeldBalance | undefined, today: Day, fresh: Fresh): Dealing =>
  withMortgage(h, (m) => setBalance(h, owed, Days.earliest(knownDay(m, businessCalendar(h.daysOff)), today), since, today, fresh))
export const setOwedOn = (h: Household, day: Day, since: HeldBalance | undefined, today: Day, fresh: Fresh): Dealing =>
  withMortgage(h, (m) => setBalance(h, m.balance, day, since, today, fresh))

/** Said when a balance is held as of an earlier day than the one that was picked. */
export const heldWords = (held: Day): string => `Dated ${Days.mediumDate(held)}, your last payment day. Your balance hasn't changed since then.`

// ── Its terms and its payment ───────────────────────────────────────────────────────────────────────────────────────

export const compoundings: ReadonlyArray<{ readonly id: Mortgage["compounding"]; readonly name: string }> = [
  { id: "semiAnnual", name: "Semi-annual (Canadian fixed)" }, { id: "monthly", name: "Monthly (variable)" }, { id: "daily", name: "Daily" }
]

const termWords = (d: TermDetails): string =>
  d.annualRate !== undefined ? `The mortgage's rate is ${Number((d.annualRate * 100).toFixed(3))}%.`
    : d.compounding !== undefined ? `The mortgage's interest compounds ${d.compounding === "semiAnnual" ? "twice a year" : d.compounding}.`
    : d.daysPerYear !== undefined ? `The mortgage's interest counts ${d.daysPerYear} days a year.`
    : d.originalAmount !== undefined ? `The mortgage was ${money(d.originalAmount)} to start with.`
    : "termName" in d ? "Changed the mortgage's term."
    : "renewalDate" in d ? (d.renewalDate === undefined ? "The mortgage has no renewal date." : `The mortgage renews on ${Days.mediumDate(d.renewalDate)}.`)
    : d.prepaymentLimitPerYear === undefined ? "The usual 20% prepayment limit is used." : `The prepayment limit is ${money(d.prepaymentLimitPerYear)} a year.`

export const editTerms = (h: Household, details: TermDetails, fresh: Fresh): Dealing => mortgage(h, { kind: "editTerms", details }, fresh, termWords(details))

/** What can be paid extra in a year. Nothing, or zero, goes by the usual limit. */
export const setPrepaymentLimit = (h: Household, limit: Cents | undefined, fresh: Fresh): Dealing => editTerms(h, { prepaymentLimitPerYear: limit !== undefined && limit > 0 ? limit : undefined }, fresh)

/** The payments, the newest first, and which one is paid now. */
export const paymentsOf = (m: Mortgage, today: Day): ReadonlyArray<{ readonly payment: RegularPayment; readonly when: "past" | "now" | "ahead" }> => {
  const now = paymentOn(m, today)
  return m.payments.toSorted((a, b) => b.from - a.from).map((payment) => ({ payment, when: payment === now ? "now" : payment.from > today ? "ahead" : "past" }))
}
export const editPayment = (h: Household, payment: RegularPayment, fresh: Fresh): Dealing =>
  mortgage(h, { kind: "setPayment", payment }, fresh, `The mortgage payment is ${money(payment.amount)} from ${Days.mediumDate(payment.from)}.`)
/** Another amount from the first of next month, the same as now until it's typed. */
export const addPayment = (h: Household, today: Day, fresh: Fresh): Dealing => withMortgage(h, (m) => {
  const { month, year } = Days.civil(today), last = m.payments.map((p) => p.from).reduce(Days.latest, today), next = Days.addMonths(Days.day(year, month, 1), 1), from = last < next ? next : Days.addMonths(last, 1), now = paymentOn(m, from)
  return now ? editPayment(h, { id: fresh.id() as PartId, from, amount: now.amount, taxPortion: now.taxPortion, note: "" }, fresh) : refuse("The mortgage has no regular payment to change.")
})
export const removePayment = (h: Household, { from, id }: RegularPayment, fresh: Fresh): Dealing =>
  mortgage(h, { kind: "removePayment", payment: id }, fresh, `Took out the payment from ${Days.mediumDate(from)}.`)

export const paidFrom = (h: Household, m: Mortgage): string => findAccount(h.ledger, m.payFromAccountID)?.name ?? "an account"

// ── Extra payments ──────────────────────────────────────────────────────────────────────────────────────────────────

/** A new schedule, and the id it got: it's opened to be changed. */
export const addExtra = (h: Household, today: Day, fresh: Fresh): { readonly id: ScheduledItemId; readonly dealt: Dealing } => {
  const extra = newExtra(today, fresh.id() as ScheduledItemId)
  return { id: extra.id, dealt: mortgage(h, { kind: "addExtra", extra }, fresh, "Added an extra payment of $1,000 on the 15th of each month.") }
}
export const editExtra = (h: Household, { id, name }: ExtraPlan, details: ExtraDetails, fresh: Fresh): Dealing =>
  mortgage(h, { kind: "editExtra", extra: id, details }, fresh,
    details.enabled !== undefined ? `“${name}” is ${details.enabled ? "in" : "left out of"} the projection.` : details.name !== undefined ? `Renamed “${name}” to “${details.name.trim()}”.` : `Changed “${name}”.`)
/** What was paid by it stays, and still counts. */
export const removeExtra = (h: Household, { id, name }: ExtraPlan, fresh: Fresh): Dealing => mortgage(h, { kind: "removeExtra", extra: id }, fresh, `Deleted “${name}”.`)

const datesShown = 6
export const nextExtras = (h: Household, { amount, schedule }: ExtraPlan, today: Day): ReadonlyArray<ComingDate> =>
  occurrences(schedule, today, Days.addMonths(today, 24), businessCalendar(h.daysOff)).slice(0, datesShown).map((o) => ({ ...o, amount: amountOn(amount, o.nominal) }))
