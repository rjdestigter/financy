import { Result } from "effect"
import { adjusted, businessCalendar } from "../../../contexts/calendar/index.ts"
import { change, type Household } from "../../../contexts/household/index.ts"
import { findAccount } from "../../../contexts/ledger/index.ts"
import {
  type ExtraPlan, heldBalance, interestPerPayment, knownDay, type Mortgage, type MortgageCommand, newExtra, nextPaymentDay, paymentDayFor, paymentOn, uncoveredPayment
} from "../../../contexts/mortgage/index.ts"
import { placedOn, type Recurrence, type Schedule } from "../../../contexts/scheduling/index.ts"
import { type Day, Days, type EntryId, nameKey, type PartId, type ScheduledItemId } from "../../../shared-kernel/index.ts"
import { NotDealt, refuse } from "../../dealing.ts"
import { changeMortgage } from "../../mortgage/changing.ts"
import { day, elsewhere, flag, type Given, group, money, oneOf, percent, text } from "../arguments.ts"
import { oftens, repeatingOften } from "../how-often.ts"
import { answers, type Asked, did, mayRead, tool } from "../tool.ts"
import { formatMoney, mediumDate } from "../words.ts"

/* The mortgage after a renewal, a new payment, or when someone decides to pay extra. */

type Found<T> = Result.Result<T, NotDealt>
const { shortDate } = Days

export const rates = { least: 0.25, most: 25 } as const
const staysAsItIs = elsewhere("How often the payment is made and the account it comes from stay as they are: the Mortgage screen doesn't change them either.")
const isNotDeleted = elsewhere("An extra schedule isn't deleted here; give it `enabled` false to switch it off.")

const extraTakes = {
  name: text("Needed for a repeating one. A one-time one without it is called \"Extra payment, <its day>\"."), amount: money("Dollars each time; needed for a new one."),
  frequency: oneOf(["once", ...oftens], "\"once\" for a one-time extra payment; monthly if left out."), startDate: day("yyyy-mm-dd of the first one, or of the one-time one: today or earlier is fine."),
  endDate: day("yyyy-mm-dd of the last one."), enabled: flag("false switches it off; it isn't deleted.")
}
const changing = {
  balance: money("What's owed, dollars, as of `asOf`."), asOf: day("yyyy-mm-dd the balance is as of, today or earlier."), rate: percent("Yearly rate in percent, 4.29 for 4.29%. Only with `balance` and `asOf`."),
  termName: text("e.g. \"5-year fixed\"."), renewalDate: day("yyyy-mm-dd the term ends."), prepaymentLimit: money("Dollars a year that can be paid extra without a penalty."),
  payment: money("The whole regular payment leaving the bank account, property tax included."), paymentFrom: day("yyyy-mm-dd of the first payment of that amount; the next payment day if left out."),
  propertyTax: money("With `payment`: the part of it that goes to property tax."), extra: group(extraTakes, "An extra payment straight to principal: one-time (`frequency` \"once\") or repeating."),
  frequency: staysAsItIs, paymentDate: staysAsItIs, payFrom: staysAsItIs, account: staysAsItIs, delete: isNotDeleted, remove: isNotDeleted
}
type Changing = Given<typeof changing>

/** One thing that changes, and what to say of it. */
interface One { readonly command: MortgageCommand; readonly says: string; /** Says it whole, as something new. */ readonly isNew?: true }

const problem = ({ asOf, balance, payment, paymentFrom, prepaymentLimit, propertyTax: tax, rate }: Changing, today: Day): string | undefined =>
  (balance === undefined) !== (asOf === undefined) ? "`balance` and `asOf` go together: what's owed, and the day it's as of."
    : balance !== undefined && balance <= 0 ? "`balance` should be dollars, more than zero."
    : asOf !== undefined && asOf > today ? "`asOf` is after today; a new balance or rate is given once it's in force."
    : rate !== undefined && balance === undefined ? "A new rate needs the `balance` and `asOf` it starts from: the app holds one rate, and it would otherwise apply to the past."
    : rate !== undefined && !(rate >= rates.least && rate <= rates.most) ? `A rate of ${rate}% doesn't look like a mortgage's. Give it in percent as printed: 4.29 for 4.29%.`
    : prepaymentLimit !== undefined && prepaymentLimit < 0 ? "`prepaymentLimit` should be dollars, zero or more."
    : payment === undefined && (paymentFrom !== undefined || tax !== undefined) ? "`paymentFrom` and `propertyTax` go with `payment`."
    : payment !== undefined && payment <= 0 ? "`payment` should be dollars, more than zero."
    : payment !== undefined && tax !== undefined && (tax < 0 || tax >= payment) ? "`propertyTax` is the part of each payment that goes to property tax: zero or more, and less than the payment."
    : undefined

// ── What's owed, the terms and the payment ──────────────────────────────────────────────────────────────────────────

const balanceSent = (h: Household, m: Mortgage, { asOf: known, balance: owed }: Changing, { fresh, today }: Asked): Found<ReadonlyArray<One>> => {
  if (owed === undefined || known === undefined) return Result.succeed([])
  // By the day it's known, not the payment day it's held as of, which is earlier.
  if (known < knownDay(m, businessCalendar(h.daysOff))) return refuse(`The app has a newer balance than ${mediumDate(known)} already. Give one as of then or later.`)
  const command: MortgageCommand = { kind: "setBalance", owed, known, today, setAt: fresh.now, adjustment: fresh.id() as EntryId }
  const shown = (of: Household) => {
    const a = of.mortgage && findAccount(of.ledger, of.mortgage.accountID)
    return JSON.stringify([of.mortgage && heldBalance(of.mortgage), a?.known.amount, a?.known.day])
  }
  return Result.mapBoth(change(h, { domain: "mortgage", command }), {
    onFailure: ({ message }) => new NotDealt({ message }), onSuccess: (after) => (shown(after) === shown(h) ? [] : [{ command, says: `balance ${formatMoney(owed)} as of ${mediumDate(known)}` }])
  })
}
const termsSent = (m: Mortgage, { prepaymentLimit: limit, rate, renewalDate, termName }: Changing): Found<ReadonlyArray<One>> => {
  const one = (details: Extract<MortgageCommand, { kind: "editTerms" }>["details"], says: string): One => ({ command: { kind: "editTerms", details }, says })
  if (renewalDate !== undefined && renewalDate <= m.balanceDate) return refuse(`\`renewalDate\` is the day the term ends, so it comes after the balance's date (${mediumDate(m.balanceDate)}).`)
  return Result.succeed([
    ...(rate !== undefined && rate / 100 !== m.annualRate ? [one({ annualRate: rate / 100 }, `rate ${rate}%`)] : []), ...(termName !== undefined && termName !== m.termName ? [one({ termName }, `term “${termName}”`)] : []),
    ...(renewalDate !== undefined && renewalDate !== m.renewalDate ? [one({ renewalDate }, `renews ${mediumDate(renewalDate)}`)] : []),
    ...(limit !== undefined && limit !== m.prepaymentLimitPerYear ? [one({ prepaymentLimitPerYear: limit }, `prepayment limit ${formatMoney(limit)} a year`)] : [])
  ])
}
/** `from` is the day the payment sent starts. */
const paymentSent = (h: Household, m: Mortgage, { payment: amount, paymentFrom, propertyTax: tax }: Changing, { fresh, today }: Asked): Found<{ readonly all: ReadonlyArray<One>; readonly from?: Day }> => {
  if (amount === undefined) return Result.succeed({ all: [] })
  const calendar = businessCalendar(h.daysOff), from = paymentFrom === undefined ? nextPaymentDay(m, today, calendar) : paymentDayFor(m, paymentFrom, calendar)
  if (from === undefined) return refuse("The payment has no day coming up to start from; give `paymentFrom`.")
  if (from < m.balanceDate) return refuse(`\`paymentFrom\` (${mediumDate(from)}) is before the balance's date (${mediumDate(m.balanceDate)}), which already counts every payment up to then.`)
  const taxPortion = tax ?? paymentOn(m, from)?.taxPortion
  if (taxPortion !== undefined && taxPortion >= amount) return refuse("The payment is less than its property tax part; give `propertyTax` too.")
  // One that was set from the day it's due moves to the day it's paid, or it would win again later.
  const was = m.payments.findLast((p) => p.from === paymentFrom) ?? m.payments.findLast((p) => p.from === from), next = { from, amount, taxPortion: taxPortion ?? 0 as typeof amount }
  return Result.succeed({ from, all: was && was.from === from && was.amount === amount && was.taxPortion === next.taxPortion ? [] : [{
    command: { kind: "setPayment", payment: { id: was?.id ?? (fresh.id() as PartId), note: was?.note ?? "", ...next } },
    says: `payment ${formatMoney(amount)} from ${mediumDate(from)}${tax === undefined ? "" : ` (property tax ${formatMoney(tax)})`}`
  }] })
}

// ── Extra payments ──────────────────────────────────────────────────────────────────────────────────────────────────

const usualDay = 15
const when = (how: NonNullable<Given<typeof extraTakes>["frequency"]>, first: Day): Recurrence => (how === "once" ? { kind: "once", on: first } : repeatingOften(how, first))

/** One without a name is named by its day, with a number when another has that name. */
const unusedName = ({ extras }: Mortgage, on: Day): string => {
  const base = `Extra payment, ${mediumDate(on)}`, taken = new Set(extras.map((x) => nameKey(x.name)))
  const next = (n: number): string => (taken.has(nameKey(`${base} (${n})`)) ? next(n + 1) : `${base} (${n})`)
  return taken.has(nameKey(base)) ? next(2) : base
}

const extraSent = (h: Household, m: Mortgage, { extra: sent }: Changing, { fresh, today }: Asked): Found<ReadonlyArray<One>> => Result.gen(function*() {
  if (!sent) return []
  const { amount, enabled, endDate, frequency: how, startDate } = sent, usual = newExtra(today, fresh.id() as ScheduledItemId), start = startDate ?? Days.addDays(usual.schedule.start, usualDay - 1)
  if (sent.name === undefined && how !== "once") return yield* refuse("`extra` needs a `name`, unless it's a one-time extra payment (`frequency` \"once\"), which is named by its day.")
  if (amount !== undefined && amount <= 0) return yield* refuse("`extra.amount` should be dollars, more than zero.")
  const name = sent.name ?? unusedName(m, start), named = sent.name === undefined ? [] : m.extras.filter((x) => nameKey(x.name) === nameKey(name)), [was] = named
  if (named.length > 1) return yield* refuse(`${named.length} extra schedules are called “${name}”. The user tells them apart on the Mortgage screen.`)
  // Both together: a schedule's start isn't always a day it's paid on.
  if (was && (startDate === undefined) !== (how === undefined)) return yield* refuse(`To change when “${was.name}” is paid, give \`frequency\` with \`startDate\`.`)
  if (!was && amount === undefined) return yield* refuse("A new extra payment needs its `amount`.")
  const base: ExtraPlan = was ?? { ...usual, name }, isTimed = !was || how !== undefined, first = isTimed ? start : base.schedule.start
  const schedule: Schedule = { ...base.schedule, ...(isTimed ? { recurrence: when(how ?? "monthly", start), start } : {}), ...(endDate === undefined ? {} : { end: { kind: "on", day: endDate } }) }
  if (endDate !== undefined && endDate < first) return yield* refuse(`\`extra.endDate\` is before its start (${mediumDate(first)}).`)
  if (schedule.end.kind === "on" && schedule.end.day < first) return yield* refuse(`“${base.name}” ends ${mediumDate(schedule.end.day)}, before its new start (${mediumDate(first)}). Give \`endDate\` too.`)
  const isAmount = amount !== undefined && !(base.amount.kind === "fixed" && base.amount.amount === amount), isEnd = endDate !== undefined && !(base.schedule.end.kind === "on" && base.schedule.end.day === endDate)
  const isSwitched = enabled !== undefined && enabled !== base.enabled, plan: ExtraPlan = { ...base, schedule, amount: isAmount ? { kind: "fixed", amount } : base.amount, enabled: enabled ?? base.enabled }
  const more = [...(isEnd ? [`until ${mediumDate(endDate)}`] : []), ...(isSwitched ? [enabled ? "switched on" : "switched off"] : [])]
  if (was) {
    const { id: _, ...details } = plan, isMoved = JSON.stringify([schedule.recurrence, schedule.start]) !== JSON.stringify([was.schedule.recurrence, was.schedule.start])
    const said = [...(isAmount ? [formatMoney(amount)] : []), ...(isMoved ? [`${how} from ${mediumDate(first)}`] : []), ...more]
    return said.length === 0 ? [] : [{ command: { kind: "editExtra", extra: was.id, details }, says: `extra “${was.name}”: ${said.join(", ")}` }]
  }
  // It's said by the day it's paid: a weekend or holiday moves it to the business day before.
  const paid = adjusted(businessCalendar(h.daysOff), placedOn(schedule), schedule.shift, schedule.calendar), on = `${shortDate(paid)}, ${Days.civil(paid).year}${paid === first ? "" : ` (the business day before ${shortDate(first)})`}`
  const counted = paid <= m.balanceDate ? `; the balance, as of ${mediumDate(m.balanceDate)}, already counts it` : ""
  return [{ isNew: true, command: { kind: "addExtra", extra: plan }, says: `${[how === "once" ? `added a one-time extra payment of ${formatMoney(amount!)} on ${on}` : `added an extra payment of ${formatMoney(amount!)} ${how ?? "monthly"} from ${on}`, ...more].join(", ")
    }, straight to principal, called “${name}”${counted}` }]
})

// ── All of it ───────────────────────────────────────────────────────────────────────────────────────────────────────

const goByIt = "The Mortgage screen and the forecast go by it now."

const update = (given: Changing, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, { mortgage: was } = h, wrong = problem(given, today)
  if (!was) return yield* refuse("No mortgage is set up yet; set_up_mortgage makes it from a statement.")
  if (wrong !== undefined) return yield* refuse(wrong)
  const after = (all: ReadonlyArray<One>): Found<Household & { readonly mortgage: Mortgage }> => all.length === 0 ? Result.succeed({ ...h, mortgage: was })
    : Result.map(Result.flatMap(changeMortgage(h, all.map((o) => o.command), fresh, ""), ({ command }) => Result.mapError(change(h, command), ({ message }) => new NotDealt({ message }))), (now) => ({ ...now, mortgage: now.mortgage! }))
  const balance = yield* balanceSent(h, was, given, asked), owed = yield* after(balance), terms = yield* termsSent(owed.mortgage, given)
  const { all: payments, from } = yield* paymentSent(owed, owed.mortgage, given, asked), extras = yield* extraSent(owed, owed.mortgage, given, asked)
  const all = [...balance, ...terms, ...payments, ...extras], { mortgage: now } = yield* after(all)

  // One that doesn't cover its interest never pays anything off: a figure was misread.
  const short = given.balance === undefined && given.payment === undefined ? undefined : uncoveredPayment(now, businessCalendar(h.daysOff)), interest = interestPerPayment(now)
  if (short && interest !== undefined) {
    // The interest is told only of a balance and a rate that were both sent, as with one of them it gives away the other, and a payment only when it's the one that was, or with reading on.
    const isSent = short.from === from && short.amount === given.payment
    return yield* refuse(`It doesn't work out${given.balance === undefined || !(mayRead(asked) || given.rate !== undefined) ? "" : `: each payment has about ${formatMoney(interest)} of interest in it`}, and ${
      mayRead(asked) || isSent ? `the payment of ${formatMoney(short.amount)} from ${mediumDate(short.from)}` : "a regular payment the app has"} doesn't cover it, so nothing would be paid off. Check the rate, the balance and the payment.`)
  }
  const [only] = all, list = all.map((o) => o.says).join(", ")
  if (!only) return yield* answers("The mortgage already is as asked. Nothing changed.")
  const { command } = yield* changeMortgage(h, all.map((o) => o.command), fresh, "")
  return yield* all.length === 1 && only.isNew ? did(command, `${only.says.charAt(0).toUpperCase()}${only.says.slice(1)}. ${goByIt}`, `${only.says}.`)
    : did(command, `Changed the mortgage: ${list}. ${goByIt}`, `updated the mortgage: ${list}.`)
})

export const changingTheMortgage = { update_mortgage: tool("Changes the mortgage that's set up, as the app's Mortgage screen does: after a renewal (`rate` with the `balance` and `asOf` it starts from, `termName`, `renewalDate`), a new regular payment from a day on (`payment`, `paymentFrom`, `propertyTax`), the yearly prepayment limit, or an extra payment straight to principal (`extra`): a one-time extra payment (`frequency` \"once\", `startDate` the day it's paid, today or earlier too; `name` can be left out) or a repeating one. An `extra` with the name of one already there changes it (get_finance_context lists them); `enabled` false switches it off. How often the payment is made and the account it comes from stay as they are. Refused when a payment wouldn't cover its interest.", changing, update) }
