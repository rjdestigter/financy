import { Result } from "effect"
import { businessCalendar } from "../../contexts/calendar/index.ts"
import { change, type Household, type HouseholdCommand } from "../../contexts/household/index.ts"
import type { Account, LedgerCommand } from "../../contexts/ledger/index.ts"
import { heldDay, interestPerPayment, type Mortgage } from "../../contexts/mortgage/index.ts"
import { amountOn, type Recurrence, type Schedule, type ScheduledItem, timesAYear } from "../../contexts/scheduling/index.ts"
import { type AccountId, type Cents, type Day, Days, type EntryId, Money, type PartId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { withRole } from "../category-roles.ts"
import { type Fresh, NotDealt, refuse, together } from "../dealing.ts"
import { tiedToMortgage } from "../statement-entries.ts"

/* A household's mortgage from what its statement says, with its account and in place of whatever stood for its payment until now. */

export const frequencies = ["monthly", "twiceMonthly", "everyTwoWeeks", "weekly"] as const

/** A mortgage's terms, as its statement has them. */
export interface MortgageRead {
  readonly balance: Cents
  /** The day the balance is as of. */
  readonly known: Day
  /** 0.0429 for 4.29%. */
  readonly annualRate: number
  readonly isVariable: boolean
  /** All that leaves the bank account each time, property tax included. */
  readonly payment: Cents
  readonly tax: Cents
  readonly frequency: (typeof frequencies)[number]
  /** A day that a regular payment was or will be made. */
  readonly paid: Day
  /** For twice a month: the other day of the month. */
  readonly secondDay?: number | undefined
  /** How the payment reads on the bank account's statement. */
  readonly words?: string | undefined
  readonly originalAmount?: Cents | undefined
  readonly termName?: string | undefined
  readonly termStart?: Day | undefined
  readonly renewalDate?: Day | undefined
}

/** Payments from up to a year before the balance are looked for in the statements that are here. */
const lookBackMonths = 12

const recurrenceOf = ({ frequency, paid, secondDay }: MortgageRead, start: Day): Recurrence => {
  const { day } = Days.civil(paid), on = (n: number) => ({ kind: "day", day: n }) as const
  switch (frequency) {
    case "monthly": return { kind: "monthly", on: on(day) }
    case "twiceMonthly": return { kind: "twiceMonthly", first: on(Math.min(day, secondDay ?? day)), second: on(Math.max(day, secondDay ?? day)) }
    default: {
      // Weeks count forward from their first day, so that goes back to before the start.
      const weeks = frequency === "weekly" ? 1 : 2, step = 7 * weeks
      return { kind: "weekly", weeks, anchor: Days.addDays(paid, -Math.max(0, Math.ceil(Days.daysBetween(start, paid) / step)) * step) }
    }
  }
}
export const paymentSchedule = (read: MortgageRead): Schedule => {
  const { known, termStart } = read, start = Days.earliest(termStart ?? known, Days.addMonths(known, -lookBackMonths))
  return { recurrence: recurrenceOf(read, start), shift: "keep", calendar: "bank", start, end: { kind: "never" } }
}

const compounds = (isVariable: boolean) => ({ compounding: isVariable ? "monthly" : "semiAnnual", daysPerYear: 365 }) as const

const mortgageFrom = (read: MortgageRead, { account, payFrom }: { readonly account: AccountId; readonly payFrom: AccountId }, { id }: Fresh): Mortgage => {
  const schedule = paymentSchedule(read), { annualRate, balance, isVariable, known, originalAmount, payment, renewalDate, tax, termName = "", termStart, words } = read
  return {
    accountID: account, payFromAccountID: payFrom, paymentRuleID: id() as ScheduledItemId, balance, balanceDate: known, annualRate, ...compounds(isVariable),
    payments: [{ id: id() as PartId, from: schedule.start, amount: payment, taxPortion: tax, note: "From your statement" }], paymentSchedule: schedule, originalAmount: originalAmount ?? balance, termName,
    ...(termStart === undefined ? {} : { termStart }), ...(renewalDate === undefined ? {} : { renewalDate }), extras: [], paymentMatchText: words === undefined ? [] : [words.toLowerCase()]
  }
}

/** What each payment has of interest in it when that's more than it pays, so that nothing would ever be paid off. */
export const uncoveredInterest = (read: MortgageRead): Cents | undefined => {
  const { annualRate, balance, isVariable, payment, tax } = read
  const interest = interestPerPayment({ annualRate, balance, ...compounds(isVariable), paymentSchedule: paymentSchedule(read) }) ?? Money.zero
  return payment - tax > interest ? undefined : interest
}

/**
 * Scheduled items that are this payment, found in the statements before the mortgage was here: as much, as often, from the same account.
 * When both say how it reads on a statement those agree, since rent can be the same amount.
 */
const standsForIt = ({ billing, scheduling: { items } }: Household, m: Mortgage, today: Day): ReadonlyArray<ScheduledItem> => {
  const [said] = m.paymentMatchText, billers = new Set(billing.map((b) => b.item))
  return items.filter(({ amount, flow, id, isActive, matchText, schedule }) => {
    const texts = matchText.filter((t) => t !== "").map((t) => t.toLowerCase()), from = flow.kind === "income" ? undefined : flow.kind === "transfer" ? flow.from : flow.account
    return isActive && from === m.payFromAccountID && !billers.has(id) && timesAYear(schedule) === timesAYear(m.paymentSchedule) && amountOn(amount, today) === m.payments[0]!.amount
      && (said === undefined || texts.length === 0 || texts.some((t) => t.includes(said) || said.includes(t)))
  })
}

const partsOfAPayment = [["mortgageInterest", "Interest"], ["mortgagePrincipal", "Principal"], ["propertyTax", "Property tax"]] as const
const categoriesForIt = ({ ledger: { categories } }: Household, { id }: Fresh): ReadonlyArray<HouseholdCommand> => {
  const group = categories.find((c) => c.role === "mortgage")
  return group ? partsOfAPayment.flatMap(([role, name]) => withRole(categories, group.id, role, name, id)) : []
}

export interface MortgageSetUp {
  readonly command: HouseholdCommand
  readonly household: Household & { readonly mortgage: Mortgage }
  readonly account: Account
  readonly isNewAccount: boolean
  /** Its account had a balance from a later day, which was kept. */
  readonly keptNewerBalance: boolean
  /** What was scheduled for the same payment, and gave way. */
  readonly replaced: ReadonlyArray<string>
  /** How many payments that were here already are the mortgage's now. */
  readonly tied: number
}

/** Sets it up on the account it's given, or on one of its own by the name. */
export const setUpMortgage = (
  h: Household, read: MortgageRead, { account: there, name, payFrom }: { readonly account: Account | undefined; readonly name: string; readonly payFrom: Account }, today: Day, fresh: Fresh
): Result.Result<MortgageSetUp, NotDealt> => {
  const keptNewerBalance = there !== undefined && there.known.day > read.known && !there.waitingForBalance
  if (keptNewerBalance && there.known.amount >= 0) {
    return refuse(`${there.name} already shows a newer balance than the statement's, as of ${Days.mediumDate(there.known.day)}, and by that one there's no mortgage to set up. The person checks that account's balance in the app, or hands over a newer statement.`)
  }
  const { balance, known } = keptNewerBalance ? { balance: Money.negate(there.known.amount), known: there.known.day } : read
  const said = mortgageFrom({ ...read, balance, known: read.known, originalAmount: read.originalAmount ?? balance }, { account: there?.id ?? fresh.id() as AccountId, payFrom: payFrom.id }, fresh)
  if (uncoveredInterest({ ...read, balance }) !== undefined) {
    return refuse(keptNewerBalance
      ? `${there.name} already shows a newer balance than the statement's, as of ${Days.mediumDate(known)}, and that's what the app would go by. At that balance the payment doesn't cover its interest, so nothing would ever be paid off. The person checks that account's balance in the app, or hands over a newer statement.`
      : "The payment doesn't cover its interest, so nothing would ever be paid off.")
  }
  const same = standsForIt(h, said, today), matchText = said.paymentMatchText.length > 0 ? said.paymentMatchText : same.flatMap((i) => i.matchText.filter((t) => t !== ""))
  // Interest counts from a payment, so the balance is held as of the last one up to the day it's known for.
  const held = heldDay(said, known, businessCalendar(h.daysOff)), mortgage: Mortgage = { ...said, balanceDate: held, balanceKnown: known, paymentMatchText: matchText }
  const owed = { amount: Money.negate(balance), day: held, setAt: fresh.now }
  const account: Account = there ? (keptNewerBalance ? there : { ...there, known: owed }) : { id: said.accountID, name, kind: "mortgage", known: owed, includeInCash: false }
  const itsAccount: LedgerCommand | undefined = keptNewerBalance ? undefined
    : there ? { kind: "setKnownBalance", account: there.id, known: owed, adjustment: fresh.id() as EntryId, today } : { kind: "openAccount", account, entry: fresh.id() as EntryId }
  const commands: ReadonlyArray<HouseholdCommand> = [
    ...(same.length === 0 ? [] : [{ domain: "scheduling", command: { kind: "removeItems", items: same.map((i) => i.id) } } as const]), ...categoriesForIt(h, fresh),
    ...(itsAccount ? [{ domain: "ledger", command: itsAccount } as const] : []), { domain: "mortgage", command: { kind: "setUp", mortgage } }
  ]
  return Result.mapBoth(Result.gen(function*() {
    const tied = tiedToMortgage(yield* change(h, together(commands)), fresh), command = together([...commands, ...(tied ? [tied.command] : [])])
    const household = yield* change(h, command)
    return { command, household: { ...household, mortgage: household.mortgage! }, account, isNewAccount: !there, keptNewerBalance, replaced: same.map((i) => i.name), tied: tied?.count ?? 0 }
  }), { onFailure: ({ message }) => new NotDealt({ message }), onSuccess: (done) => done })
}
