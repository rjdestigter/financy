import { Result } from "effect"
import { businessCalendar } from "../../../contexts/calendar/index.ts"
import type { Household } from "../../../contexts/household/index.ts"
import { type Account, findAccount } from "../../../contexts/ledger/index.ts"
import { mostYears, payoffSchedule } from "../../../contexts/mortgage/index.ts"
import { ordinal } from "../../../contexts/scheduling/index.ts"
import { type Day, Days, Money, nameKey } from "../../../shared-kernel/index.ts"
import { type NotDealt, refuse } from "../../dealing.ts"
import { frequencies, type MortgageRead, type MortgageSetUp, setUpMortgage, uncoveredInterest } from "../../mortgage/setting-up.ts"
import { day, type Given, money, needed, oneOf, percent, saying, text, whole } from "../arguments.ts"
import { type Asked, did, mayRead, tool, turnedOff } from "../tool.ts"
import { kindWords } from "../which-account.ts"
import { counted, formatMoney, iso, mediumDate } from "../words.ts"
import { rates } from "./mortgage-changes.ts"

/*
 * A mortgage from the statement an assistant read. What was misread is held to one thing that a real mortgage always does: its payment
 * covers its own interest.
 */

type Found<T> = Result.Result<T, NotDealt>

const wrong = {
  balance: "It needs what's owed, in `balance`: dollars, more than zero.",
  rate: "It needs the yearly rate in percent, in `interestRate`: 4.29 for 4.29%.",
  payment: "It needs the regular payment, in `payment`: the whole amount that leaves the bank account each time.",
  tax: "`propertyTax` is the part of each payment that goes to property tax: zero or more, and less than the payment.",
  second: "A payment made twice a month needs the other day of the month it's made on, in `secondDayOfMonth` (1 to 31): `paymentDate` gives the first."
}
const takes = {
  balance: saying(needed(money("What's owed, in dollars, as printed: the principal balance, positive.")), wrong.balance),
  balanceDate: needed(day("yyyy-mm-dd: the day that balance is as of."), "It needs the day the balance is as of, in `balanceDate`."),
  interestRate: saying(needed(percent("The yearly rate in percent, as printed: 4.29 for 4.29%.")), wrong.rate),
  rateType: oneOf(["fixed", "variable"], "Fixed when the statement doesn't say. It decides how interest compounds: twice a year on a fixed rate, monthly on a variable one."),
  payment: saying(needed(money("The regular payment, in dollars: the whole amount that leaves the bank account each time, with property tax when the lender collects it.")), wrong.payment),
  propertyTax: saying(money("The part of each payment the lender collects for property tax, when the statement shows one. Leave it out when there's none."), wrong.tax),
  frequency: saying(needed(oneOf(frequencies, "How often the regular payment is made. everyTwoWeeks is biweekly, accelerated or not; weekly likewise.")), `\`frequency\` should be one of ${frequencies.join(", ")}.`),
  paymentDate: needed(day("yyyy-mm-dd: the date of a regular payment, the last one made or the next one due. It gives the day of the month, or the weekday and which weeks."), "It needs the date of a regular payment, in `paymentDate`: the last one made or the next one due."),
  secondDayOfMonth: saying(whole("For twiceMonthly: the other day of the month a payment is made on. paymentDate gives the first.", 1, 31), wrong.second),
  payFrom: text("The bank account the payment comes out of, by its name in the app (get_setup_status lists the accounts). Needed when there's more than one chequing account."),
  paymentDescription: text("How the payment reads on that bank account's statement, as printed (e.g. “MORTGAGE PAYMENT”), when you've seen it there. Later statements are matched to the mortgage by it."),
  name: text("What to call the mortgage's account, or its name when the app has one already. “Mortgage” when left out."),
  originalAmount: money("What was first borrowed, in dollars, when the statement shows it."),
  term: text("The term as printed, e.g. “5-year fixed closed”."),
  termStart: day("yyyy-mm-dd: the day the current term began."),
  renewalDate: day("yyyy-mm-dd: the day the term ends (the maturity or renewal date).")
}
type Sent = Given<typeof takes>

/** A payment day further than this from the balance's is a year that was misread, in days. */
const nearTheBalance = 366

/** What was sent, held to each other. */
const problem = ({ balance, balanceDate, frequency, interestRate, originalAmount, payment, paymentDate, propertyTax: tax = Money.zero, renewalDate, secondDayOfMonth: second, termStart }: Sent, today: Day): string | undefined =>
  balance <= 0 ? wrong.balance
    : balanceDate > today ? `The balance is as of ${mediumDate(balanceDate)}, which hasn't come yet (today is ${mediumDate(today)}). Check the year.`
    : !(interestRate >= rates.least && interestRate <= rates.most) ? `A rate of ${interestRate}% doesn't look like a mortgage's. Give it in percent as printed: 4.29 for 4.29%.`
    : payment <= 0 ? wrong.payment
    : tax < 0 || tax >= payment ? wrong.tax
    : Math.abs(Days.daysBetween(balanceDate, paymentDate)) > nearTheBalance ? `\`paymentDate\` (${iso(paymentDate)}) is more than a year from the balance's date (${iso(balanceDate)}). Check the year.`
    : frequency === "twiceMonthly" && (second === undefined || second === Days.civil(paymentDate).day) ? wrong.second
    : originalAmount !== undefined && originalAmount < balance ? "`originalAmount` is what was first borrowed, so it can't be less than what's owed now. Check which figure is which, or leave it out."
    : termStart !== undefined && termStart > balanceDate ? `\`termStart\` (${iso(termStart)}) is after the balance's date (${iso(balanceDate)}). Check the year, or leave it out.`
    : renewalDate !== undefined && renewalDate <= (termStart ?? balanceDate)
      ? `\`renewalDate\` (${iso(renewalDate)}) is the day the term ends, so it comes after ${termStart === undefined ? "the balance's date" : "the term's start"}. Check the year, or leave it out.`
    : undefined

// ── Its accounts ────────────────────────────────────────────────────────────────────────────────────────────────────

const namesOf = (all: ReadonlyArray<Account>): string => all.map((a) => a.name).join(", ")

/** The bank account that's named, or the only one it can be. */
const paidFrom = ({ ledger: { accounts } }: Household, name: string | undefined): Found<Account> => {
  const banks = accounts.filter((a) => a.kind === "chequing" || a.kind === "savings"), chequing = banks.filter((a) => a.kind === "chequing")
  if (banks.length === 0) {
    return refuse("The app has no bank account for the payment to come out of yet. Add that account's statement first (add_statement, or the person drops the bank's file on the app), then set the mortgage up.")
  }
  if (name === undefined) {
    const [only] = chequing.length === 1 ? chequing : banks.length === 1 ? banks : []
    return only ? Result.succeed(only) : refuse(`Say which account the payment comes out of, in \`payFrom\`: ${namesOf(banks)}.`)
  }
  const exact = banks.filter((a) => nameKey(a.name) === nameKey(name)), fit = exact.length > 0 ? exact : banks.filter((a) => a.name.toLowerCase().includes(name.toLowerCase()))
  return fit[0] && fit.length === 1 ? Result.succeed(fit[0])
    : refuse(`${fit.length === 0 ? "No bank account is" : "More than one bank account is"} called “${name}”. The payment can come out of: ${namesOf(banks)}.`)
}
/** The mortgage account with its name, or the only one when no name is given. Undefined when one is to be made. */
const heldOn = ({ ledger: { accounts } }: Household, name: string | undefined): Found<Account | undefined> => {
  const held = accounts.filter((a) => a.kind === "mortgage")
  if (name === undefined) return held.length <= 1 ? Result.succeed(held[0]) : refuse(`The app has ${held.length} mortgage accounts: ${namesOf(held)}. Say which this is, in \`name\`.`)
  const isNamed = (a: Account): boolean => nameKey(a.name) === nameKey(name), fit = held.filter(isNamed), other = accounts.find(isNamed)
  return fit.length > 1 ? refuse(`${fit.length} mortgage accounts are called ${fit[0]!.name} in the app. The person can rename one.`)
    : fit.length === 0 && other ? refuse(`${other.name} is ${kindWords(other.kind)} in the app, not a mortgage. Give the mortgage another name.`)
    : Result.succeed(fit[0])
}

// ── What there is to say ────────────────────────────────────────────────────────────────────────────────────────────

/** "monthly on the 1st" */
const howOften = ({ frequency, paid, secondDay }: MortgageRead): string => {
  const { day } = Days.civil(paid), weekday = `${Days.wholeWeekdayNames[Days.weekday(paid) - 1]}s`
  switch (frequency) {
    case "monthly": return `monthly on the ${ordinal(day)}`
    case "twiceMonthly": return `twice a month, on the ${[day, secondDay ?? day].toSorted((a, b) => a - b).map(ordinal).join(" and the ")}`
    case "everyTwoWeeks": return `every two weeks on ${weekday}`
    case "weekly": return `weekly on ${weekday}`
  }
}

/** What the app makes of it, to hold against the statement. */
const payoffWords = ({ household: { daysOff, mortgage } }: MortgageSetUp, today: Day): string => {
  const { payoffDay: end, rows } = payoffSchedule(mortgage, businessCalendar(daysOff)), regular = rows.filter((r) => r.kind === "regular"), next = regular.find((r) => r.day >= today) ?? regular[0]
  return `At that payment and rate ${end === undefined ? `it isn't paid off within ${mostYears} years. If the statement says otherwise, check the payment, the rate and how often it's paid.`
    : `it's paid off in ${Days.wholeMonthYear(end)}. Hold that against the time left on the statement, if it shows one.`}${
    next ? ` The payment on ${mediumDate(next.day)} works out to ${formatMoney(next.interest)} interest and ${formatMoney(next.principal)} principal${next.tax > 0 ? `, with ${formatMoney(next.tax)} property tax` : ""}.` : ""}`
}

const answerFor = (done: MortgageSetUp, read: MortgageRead, rate: number, payFrom: Account, asked: Asked): string => {
  const { account, household: { mortgage: m }, isNewAccount, keptNewerBalance, replaced, tied } = done
  // A balance the app had already isn't the assistant's to see with reading off, nor is what's worked out from it. One it sent is its own.
  const isShown = !keptNewerBalance || mayRead(asked)
  const missing = [
    ...(read.originalAmount === undefined ? ["the original amount (what's owed now stands in for it)"] : []), ...(read.renewalDate === undefined ? ["the renewal date"] : []),
    ...(m.paymentMatchText.length === 0 ? ["how the payment reads on the bank statement"] : [])
  ]
  return [
    `Set up the mortgage: ${isShown ? `${formatMoney(m.balance)} owed as of ${mediumDate(m.balanceDate)}, ` : ""}at ${rate}% ${read.isVariable ? "variable (compounded monthly)" : "fixed (compounded twice a year)"}, with a payment of ${
      formatMoney(read.payment)}${read.tax > 0 ? ` (${formatMoney(read.tax)} of it property tax)` : ""}, ${howOften(read)}, from ${payFrom.name}.${
      keptNewerBalance ? ` ${account.name} already showed a newer balance than the statement's, as of ${mediumDate(account.known.day)}, and that one was kept: what's owed isn't the statement's figure.`
        : m.balanceDate !== read.known ? " The balance is held as of the last payment before the statement's date, since interest is counted from a payment day." : ""}`,
    isShown ? payoffWords(done, asked.today)
      : `What's owed, the month it's paid off and how a payment splits aren't given here. ${turnedOff(asked.household, "reading")} The person sees them on the Mortgage screen.`,
    [
      isNewAccount ? `Made the account ${account.name} for it.` : `It's on the account ${account.name}, which was already there.`,
      ...(replaced.length === 0 ? [] : [`${replaced.join(", ")}, scheduled for the same amount from ${payFrom.name}, ${replaced.length === 1 ? "was this payment: it's" : "were this payment: they're"} replaced by the mortgage's own, so it isn't counted twice.`]),
      ...(tied === 0 ? [] : [`${counted(tied, "payment")} already in the statements ${tied === 1 ? "is" : "are"} tied to it and split into interest, principal and property tax.`])
    ].join(" "),
    `The person can change any of it on the app's Mortgage screen, and plan extra payments there.${missing.length === 0 ? "" : ` Not given, and theirs to fill in there: ${missing.join("; ")}.`}`
  ].join("\n")
}

const setUp = (sent: Sent, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, { balance, interestRate, payment, propertyTax: tax = Money.zero } = sent, why = problem(sent, today)
  if (h.mortgage) {
    return yield* refuse(`A mortgage is already set up in the app (${findAccount(h.ledger, h.mortgage.accountID)?.name ?? "Mortgage"}), and it holds one. The person changes its balance, rate and payment on the app's Mortgage screen, or update_mortgage does. Nothing was changed.`)
  }
  if (why !== undefined) return yield* refuse(why)
  const read: MortgageRead = {
    balance, known: sent.balanceDate, annualRate: interestRate / 100, isVariable: sent.rateType === "variable", payment, tax, frequency: sent.frequency, paid: sent.paymentDate, secondDay: sent.secondDayOfMonth,
    words: sent.paymentDescription, originalAmount: sent.originalAmount, termName: sent.term, termStart: sent.termStart, renewalDate: sent.renewalDate
  }
  const interest = uncoveredInterest(read)
  if (interest !== undefined) {
    return yield* refuse(`It doesn't work out: at ${interestRate}% on ${formatMoney(balance)} owed, each payment has about ${formatMoney(interest)} of interest in it, and the payment of ${formatMoney(payment)}${
      tax > 0 ? `, less ${formatMoney(tax)} of property tax,` : ""} doesn't cover that, so nothing would ever be paid off. Check the rate, the balance, the payment and how often it's made.`)
  }
  const payFrom = yield* paidFrom(h, sent.payFrom), account = yield* heldOn(h, sent.name)
  const done = yield* setUpMortgage(h, read, { account, name: sent.name ?? "Mortgage", payFrom }, today, fresh)
  return yield* did(done.command, answerFor(done, read, interestRate, payFrom, asked),
    `set up your mortgage from its statement: ${formatMoney(done.household.mortgage.balance)} owed, ${formatMoney(payment)} ${howOften(read)} from ${payFrom.name}${
      done.replaced.length === 0 ? "" : `, in place of the scheduled ${done.replaced.join(", ")}`}.`)
})

export const settingUpTheMortgage = { set_up_mortgage: tool("Sets up the person's mortgage from its statement (the lender's yearly statement, a renewal letter, or the mortgage's page from their bank's website): what's owed, the rate, the regular payment and when it's made. The app then works out each payment's interest and principal, puts the payments in the forecast, and shows when it's paid off. A scheduled item that was the same payment (found in the bank statements before) is replaced by the mortgage's own, so it isn't counted twice. Refused, changing nothing, when the payment wouldn't cover its own interest at that rate and balance: something was misread. The answer gives the month it's paid off and the next payment's interest and principal, to hold against the statement. The app holds one mortgage: when it has one already it says so and changes nothing. A car loan or line of credit isn't set up this way: add its statement with add_statement, and its payment is found with find_regular_items like any other.", takes, setUp) }
