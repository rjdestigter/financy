import { Result } from "effect"
import { change, type Household, type HouseholdCommand, schedulingFacts } from "../../../contexts/household/index.ts"
import { amountFrom, type Edit, isOneTime, itemOccurrences, type MonthDay, monthDayLabel, periodDays, placedOn, type Recurrence, scheduledAmount, type Schedule, type ScheduledItem } from "../../../contexts/scheduling/index.ts"
import { type Day, Days, Money, nameKey, type ScheduledItemId } from "../../../shared-kernel/index.ts"
import { comesFromBills } from "../../bills/expected-bills.ts"
import { choicesFor, doing, moveThisOne, type NotDealt, refuse, together } from "../../dealing.ts"
import { outlook } from "../../household-forecast.ts"
import { inflationOf } from "../../looking-ahead.ts"
import { firstAccount, isOfMortgage, itemOf, jobOf, takenAlong } from "../../scheduled.ts"
import { day, dayOfMonth, dayOrNone, flag, type Given, group, money, needed, oneOf, phrases, text } from "../arguments.ts"
import { accountNamed, categoryNamed, isIncomeCategory, maybe, scheduledNamed } from "../finding.ts"
import { oftens, oftenOf, oftenWords, repeatingOften, shiftWords } from "../how-often.ts"
import { answers, type Asked, type Answering, did, mayRead, tool } from "../tool.ts"
import { formatMoney, iso, listed, mediumDate, moveWords, pathOf } from "../words.ts"
import { cardMoves, cardPayment } from "./expected.ts"

/* What's scheduled, added and changed by an assistant as the Scheduled screen would. */

/** A first date further off than this is a slip. */
const mostYears = 50
/** How far ahead the next date is looked for. */
const lookAhead = 13

// ── When ────────────────────────────────────────────────────────────────────────────────────────────────────────────

const often = [...oftens, "twiceMonthly"] as const
const when = {
  secondDay: dayOfMonth("For twiceMonthly: the other day of the month, 1 to 31, or \"last\" for the last day of the month. `startDate` gives the first."),
  shift: oneOf(["keep", "before", "after"], "When a date falls on a weekend or holiday: keep it (the default), or move it to the business day before or after."),
  calendar: oneOf(["bank", "payroll"], "Whose holidays `shift` goes by: bank (the default) or payroll, which closes on different days.")
}
type When = Given<typeof when>

const isTooFar = (start: Day, today: Day): boolean => start > Days.addMonths(today, mostYears * 12) || start < Days.addMonths(today, -mostYears * 12)
const tooFar = refuse(`\`startDate\` is more than ${mostYears} years from today.`)
/** Where in the month it is: the 31st and the last day are the same one. */
const placeOf = (d: MonthDay): number => (d.kind === "day" ? d.day : 31)
/** On both days, the earlier one first. */
const twiceMonthly = (first: MonthDay, second: number | "last"): Result.Result<Recurrence, NotDealt> => {
  const other: MonthDay = second === "last" ? { kind: "last" } : { kind: "day", day: second }
  return placeOf(first) === placeOf(other) ? refuse("`secondDay` is the same day of the month as the other one; give a different day.")
    : Result.succeed(placeOf(first) < placeOf(other) ? { kind: "twiceMonthly", first, second: other } : { kind: "twiceMonthly", first: other, second: first })
}
const recurrenceFrom = (how: (typeof often)[number], start: Day, second: number | "last" | undefined): Result.Result<Recurrence, NotDealt> =>
  how !== "twiceMonthly" ? (second === undefined ? Result.succeed(repeatingOften(how, start)) : refuse("`secondDay` is only for twiceMonthly."))
    : second === undefined ? refuse("Twice a month needs `secondDay`, the other day of the month: `startDate` gives the first.")
    : twiceMonthly({ kind: "day", day: Days.civil(start).day }, second)

const followsDaysOff = ({ recurrence: r }: Pick<Schedule, "recurrence">): boolean =>
  (r.kind === "monthly" && r.on.kind === "lastBusinessDay") || (r.kind === "yearly" && r.on.kind === "lastBusinessDay") || (r.kind === "twiceMonthly" && [r.first, r.second].some((d) => d.kind === "lastBusinessDay"))
/** What's left out stays as it is. Holidays matter only to a date that moves. */
const withShift = (s: Schedule, { calendar = s.calendar, shift = s.shift }: Pick<When, "calendar" | "shift">, isSent: boolean): Result.Result<Schedule, NotDealt> =>
  isSent && shift === "keep" && !followsDaysOff(s) ? refuse("`calendar` says whose holidays move a date, and this one keeps its dates: give `shift` before or after too.")
    : Result.succeed({ ...s, shift, calendar })

// ── Adding ──────────────────────────────────────────────────────────────────────────────────────────────────────────

const adding = {
  name: needed(text("What to call it, e.g. \"Car insurance\""), "It needs a `name`."), amount: needed(money("Dollars each time, positive."), "`amount` should be dollars each time, more than zero."),
  kind: oneOf(["payment", "income", "transfer"], "Money going out (payment, the default), coming in (income), or moved between two of the person's accounts (transfer, with `toAccount`)."),
  account: needed(text("The account it's paid from or into, or a transfer comes from, by name."), "It needs the `account`'s name."), toAccount: text("For a transfer: the account it goes to, by name."),
  category: text("A category path, e.g. \"Irregular › Insurance\"; an income category for income. Needed for a payment or income; a transfer takes none."),
  frequency: needed(oneOf(often, "How often. biweekly is every two weeks; semiannual twice a year; twiceMonthly on two days of each month, with `secondDay`.")),
  startDate: needed(day("yyyy-mm-dd of the first one. It repeats on that weekday (weekly, biweekly) or day of the month."), "It needs `startDate`, yyyy-mm-dd of the first one."), ...when,
  endDate: day("yyyy-mm-dd after which it stops. Leave out if it carries on."),
  matchText: phrases("Words in the bank statement's description that mark it, e.g. [\"prairie shield\"]. Defaults to the name.")
}

const quoted = (words: ReadonlyArray<string>): string => listed(words.map((w) => `“${w}”`), "or")
const matching = (words: ReadonlyArray<string>): ReadonlyArray<string> => words.map((w) => w.toLowerCase())

const add = (given: Given<typeof adding>, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, { amount, endDate, kind = "payment", name, startDate: start, toAccount } = given, isTransfer = kind === "transfer", isIncome = kind === "income"
  const same = h.scheduling.items.find((i) => nameKey(i.name) === nameKey(name))
  if (same) return yield* refuse(`An item called ${same.name} is already scheduled. Give this one another name, or change that one in the app.`)
  if (amount <= 0) return yield* refuse("`amount` should be dollars each time, more than zero.")
  const account = yield* accountNamed(h, given.account)
  if (isTransfer && toAccount === undefined) return yield* refuse("A transfer needs `toAccount`, the account it goes to.")
  if (!isTransfer && toAccount !== undefined) return yield* refuse("`toAccount` is only for a transfer; give kind: transfer to move money between accounts.")
  const to = yield* maybe(toAccount, (n) => accountNamed(h, n))
  if (to?.id === account.id) return yield* refuse("A transfer can't go to the account it comes from.")
  if (isTransfer && given.category !== undefined) return yield* refuse("A transfer moves money between accounts, so it takes no `category`.")
  if (!isTransfer && given.category === undefined) return yield* refuse("It needs a `category`, a path from get_finance_context.")
  const category = yield* maybe(given.category, (n) => categoryNamed(h, "category", n))
  if (category !== undefined && isIncomeCategory(h, category) !== isIncome) {
    return yield* refuse(`${pathOf(h, category)} is ${isIncome ? "a spending" : "an income"} category; ${isIncome ? "income needs an income category." : "for money coming in, give kind: income."}`)
  }
  if (isTooFar(start, today)) return yield* tooFar
  const recurrence = yield* recurrenceFrom(given.frequency, start, given.secondDay)
  if (endDate !== undefined && endDate < start) return yield* refuse("`endDate` is before `startDate`.")
  const schedule = yield* withShift({ recurrence, start, end: endDate === undefined ? { kind: "never" } : { kind: "on", day: endDate }, shift: "keep", calendar: "bank" }, given, given.calendar !== undefined)
  const matchText = matching(given.matchText?.length ? given.matchText : [name])
  const item: ScheduledItem = {
    id: fresh.id() as ScheduledItemId, name, detail: "", note: "", amount: { kind: "fixed", amount }, schedule, matchText, isEstimate: false, isActive: true,
    flow: to ? { kind: "transfer", from: account.id, to: to.id } : { kind: isIncome ? "income" : "expense", account: account.id }, ...(category === undefined ? {} : { category })
  }
  const { command } = yield* doing(h, { domain: "scheduling", command: { kind: "addItem", item } }, ""), move = moveWords(h, isIncome ? amount : Money.negate(amount), account.id, to?.id)
  // From today: a first date that's moved off a holiday can come before the start.
  const [next] = itemOccurrences(item, today, Days.addMonths(Days.latest(today, start), lookAhead), schedulingFacts(h).calendar).toSorted((a, b) => a.actual - b.actual), why = next?.movedReason
  return yield* did(command, `Scheduled ${name}: ${move}, ${oftenWords(schedule)} from ${mediumDate(start)}${endDate === undefined ? "" : ` until ${mediumDate(endDate)}`}${
    category === undefined ? "" : `, under ${pathOf(h, category)}`}.${shiftWords(schedule)} ${next ? `Next: ${mediumDate(next.actual)}${why ? ` (${why.charAt(0).toLowerCase()}${why.slice(1)})` : ""}.` : "It has no dates left."} Bank transactions with ${
    quoted(matchText)} in their description are matched to it when they're imported.`, `scheduled ${name} (${move}, ${schedule.recurrence.kind === "twiceMonthly" ? "twice a month" : oftenWords(schedule)}).`)
})

// ── Changing one ────────────────────────────────────────────────────────────────────────────────────────────────────

const changing = {
  name: needed(text("The item's name as the Scheduled list has it, e.g. \"Rent\"."), "It needs the item's `name`."), newName: text("A new name for it."), amount: money("Dollars each time, positive."),
  amountFrom: day("yyyy-mm-dd the new amount starts. Leave out to change the amount outright."),
  frequency: oneOf(often, "How often it repeats, from `startDate`, which it needs too; twiceMonthly needs `secondDay` as well."),
  startDate: day("yyyy-mm-dd of the first payment on the new dates. It repeats on that weekday or day of the month."), ...when,
  endDate: dayOrNone("yyyy-mm-dd after which it stops, or \"none\" to let it carry on."), account: text("The account it's paid from or into (a transfer's from), by name."),
  toAccount: text("Where a transfer goes, by name."), category: text("A category path; an income category for income."),
  estimate: flag("true: a spending estimate (an allowance, not a bill)."), active: flag("false pauses it (off the forecast); true starts it again."),
  matchText: phrases("Words in the bank statement's description that mark it. Replaces the ones it has."),
  moveOne: group({ due: needed(day("yyyy-mm-dd it's due now.")), to: needed(day("yyyy-mm-dd it goes out instead.")) },
    "Moves one payment, just that once: not into the past, and not past the item's payment before or after it. Not a pay, an estimate or a transfer worked out on its day. `to` set to its planned day puts it back.")
}
type Changing = Given<typeof changing>

/** The item that's meant. What the app works out itself is on the forecast without one. */
const meant = (h: Household, name: string, today: Day): Result.Result<ScheduledItem, NotDealt> => Result.gen(function*() {
  const cannot = (what: string): string => `${what}, not a scheduled item, so it can't be changed here.`, ofMortgage = (called: string) => cannot(`${called} is worked out by the app (a card payment, the mortgage or the retirement plan)`)
  const found = scheduledNamed(h, name)
  if (found) {
    const item = yield* found
    return isOfMortgage(h, item) ? yield* refuse(ofMortgage(item.name)) : item
  }
  const it = outlook(h, today).items.find((i) => nameKey(i.name).includes(nameKey(name)) && i.source.kind !== "scheduled"), card = it && cardPayment(h, it)
  return yield* refuse(card !== undefined ? `${cannot(`The ${card} is worked out by the app from what's on the card`)} ${cardMoves}`
    : it ? ofMortgage(it.name) : `Nothing scheduled is called “${name}”. Use the name as it is in the app's Scheduled list.`)
})

/** One thing that changes: what of it, and what to say of it. */
interface One { readonly what: string; readonly says?: string | undefined; readonly edit?: Edit }
type Maybe = Result.Result<One | undefined, NotDealt>
const same: Maybe = Result.succeed(undefined)
const one = (what: string, edit: Edit, says: string): Maybe => Result.succeed({ what, edit, says })

const nameSaid = (h: Household, item: ScheduledItem, name: string | undefined): Maybe => {
  const other = name === undefined ? undefined : h.scheduling.items.find((i) => i.id !== item.id && nameKey(i.name) === nameKey(name))
  return other ? refuse(`An item called ${other.name} is already scheduled.`) : name === undefined || name === item.name ? same : one("name", { name }, `Renamed it ${name}.`)
}
/** `item` starts on its new day, when it's given one in the same go: the amount before is from there on. */
const amountSaid = (asked: Asked, item: ScheduledItem, { amount, amountFrom: from, estimate, startDate }: Changing): Maybe => {
  const { household: h, today } = asked, what = `${item.name}'s amount`, job = jobOf(h, item)
  if (from !== undefined && amount === undefined) return refuse("`amountFrom` needs the `amount` that starts then.")
  if (amount === undefined && estimate === undefined) return same
  if (job) return refuse(`${what} is its pay from ${job.employer}, worked out on Pay: record a raise there instead.`)
  if (comesFromBills(h, item)) return refuse(`${what} is worked out from its bills; add_bill updates it.`)
  if (amount === undefined) return same
  if (item.sizing !== undefined) return refuse(`${item.name} moves ${item.sizing === "asNeeded" ? "what's needed" : "the whole balance"} each time, which the forecast works out. The user can give it a fixed amount in the app.`)
  if (amount <= 0) return refuse("`amount` should be dollars each time, more than zero.")
  const was = (on: Day): string => (mayRead(asked) ? ` (it was ${formatMoney(scheduledAmount(item, on, inflationOf(h)))})` : "")
  if (from === undefined) {
    if (item.amount.kind !== "fixed") {
      return refuse(`${what} ${item.amount.kind === "seasonal" ? "differs by month of the year" : "changes on set dates"}; give \`amountFrom\` for when the new one starts, or the user can change it in the app.`)
    }
    // Said again, one that rises counts from today.
    return item.amount.amount === amount && item.rises === undefined ? same : one("amount", { amount: { kind: "fixed", amount } }, `It's ${formatMoney(amount)} each time${was(today)}.`)
  }
  // A rise counts from one day for every amount, so the payments before would change too.
  if (item.rises) return refuse(`${item.name} rises each year, so an amount from a later date would change the payments before it too. Change the amount outright, or the user can change it in the app.`)
  const next = amountFrom(item.amount, startDate ?? item.schedule.start, from, amount)
  return !next ? refuse(`${what} differs by month of the year, so it can't change from a date here. The user can change it in the app.`)
    : one("amount", { amount: next }, `It's ${formatMoney(amount)} each time from ${mediumDate(from)}${was(from)}.`)
}
const estimateSaid = ({ isEstimate }: ScheduledItem, estimate: boolean | undefined): Maybe => estimate === undefined || estimate === isEstimate ? same
  : one("estimate", { isEstimate: estimate, ...(estimate ? { amountVaries: undefined } : {}) }, estimate ? "It's a spending estimate now." : "It's no longer a spending estimate.")

const accountsSaid = (h: Household, item: ScheduledItem, { account: from, toAccount }: Changing): Maybe => Result.gen(function*() {
  const { flow } = item, account = yield* maybe(from, (n) => accountNamed(h, n))
  if (toAccount !== undefined && flow.kind !== "transfer") return yield* refuse(`${item.name} isn't a transfer, so it doesn't go to another account.`)
  const to = yield* maybe(toAccount, (n) => accountNamed(h, n)), isFrom = account !== undefined && account.id !== firstAccount(flow), isTo = to !== undefined && flow.kind === "transfer" && to.id !== flow.to
  if (!isFrom && !isTo) return undefined
  const next = flow.kind === "transfer" ? { ...flow, from: account?.id ?? flow.from, ...(to ? { to: to.id } : {}) } : { ...flow, account: account!.id }
  if (next.kind === "transfer" && next.to === next.from) return yield* refuse("A transfer can't go to the account it comes from.")
  const how = { income: "paid into", transfer: "moved from", expense: "paid from" }[flow.kind]
  return {
    what: listed([...(isFrom ? ["account"] : []), ...(isTo ? ["where it goes"] : [])]), edit: { flow: next },
    says: [...(isFrom ? [`It's ${how} ${account.name}.`] : []), ...(isTo ? [`It goes to ${to.name}.`] : [])].join(" ")
  }
})
const categorySaid = (h: Household, item: ScheduledItem, name: string | undefined): Maybe => Result.gen(function*() {
  const category = yield* maybe(name, (n) => categoryNamed(h, "category", n)), isIncome = item.flow.kind === "income"
  if (category === undefined || category === item.category) return undefined
  if (item.flow.kind !== "transfer" && isIncomeCategory(h, category) !== isIncome) {
    return yield* refuse(`${pathOf(h, category)} is ${isIncome ? "a spending" : "an income"} category, and ${item.name} is ${isIncome ? "income" : "money going out"}.`)
  }
  return { what: "category", edit: { category }, says: `It's filed under ${pathOf(h, category)}.` }
})
const wordsSaid = ({ matchText }: ScheduledItem, sent: ReadonlyArray<string> | undefined): Maybe => {
  const words = matching(sent ?? matchText)
  return words.join("\n") === matchText.join("\n") ? same : one("matching words", { matchText: words }, words.length === 0 ? "It has no matching words now: bank transactions are matched to it by amount and date."
    : `Bank transactions with ${quoted(words)} in their description are matched to it.`)
}
const activeSaid = ({ isActive }: ScheduledItem, active: boolean | undefined): Maybe => active === undefined || active === isActive ? same
  : one(active ? "started again" : "paused", { isActive: active }, active ? "It's active again." : "It's paused: off the forecast until it's started again. Nothing about it is deleted.")

/** The dates as sent, on top of what they are. */
const datesSaid = ({ name, schedule: was }: ScheduledItem, sent: Changing, today: Day): Result.Result<Schedule, NotDealt> => Result.gen(function*() {
  const { endDate, frequency, secondDay, startDate } = sent, start = startDate ?? was.start
  if (startDate !== undefined && isTooFar(startDate, today)) return yield* tooFar
  if (frequency !== undefined && startDate === undefined) return yield* refuse("A new `frequency` needs the `startDate` it repeats from.")
  const how = oftenOf(was.recurrence)
  // The same rhythm from a new first date, on its day. One that isn't simply weekly, monthly and so on keeps its days.
  const kept: Recurrence = startDate === undefined ? was.recurrence : isOneTime(was) ? { kind: "once", on: startDate } : how === undefined || how === "twiceMonthly" ? was.recurrence : repeatingOften(how, startDate)
  const recurrence = frequency !== undefined ? yield* recurrenceFrom(frequency, start, secondDay) : secondDay === undefined ? kept : yield* Result.gen(function*() {
    if (kept.kind !== "twiceMonthly") return yield* refuse(`\`secondDay\` is for an item paid twice a month; give \`frequency\`: twiceMonthly with \`startDate\` to make ${name} one.`)
    const on = Days.civil(start).day, first = [kept.first, kept.second].find((d) => d.kind === "day" && d.day === on)
    return first ? yield* twiceMonthly(first, secondDay)
      : yield* refuse(`${name} is paid the ${monthDayLabel(kept.first)} and the ${monthDayLabel(kept.second)}, and neither is the day it started on, so which to keep isn't clear: give \`frequency\`: twiceMonthly with \`startDate\` and \`secondDay\`.`)
  })
  const next = yield* withShift({ ...was, recurrence, start, end: endDate === undefined ? was.end : endDate === "none" ? { kind: "never" } : { kind: "on", day: endDate } }, sent, sent.calendar !== undefined)
  return next.end.kind === "on" && next.end.day < next.start ? yield* refuse(`\`endDate\` is before the start, ${mediumDate(next.start)}.`) : next
})
const datesWords = (h: Household, item: ScheduledItem, now: Schedule, today: Day): string => {
  const { schedule: was } = item, isAsBefore = JSON.stringify(now.recurrence) === JSON.stringify(was.recurrence)
  return [
    `${isOneTime(now) ? `Once, on ${mediumDate(placedOn(now))}` : `From ${mediumDate(now.start)}`}${now.end.kind === "on" ? ` until ${mediumDate(now.end.day)}` : ""}.`,
    ...(isOneTime(now) || isAsBefore ? [] : [`It repeats ${oftenWords(now)}.`]),
    ...(now.shift === was.shift && now.calendar === was.calendar ? [] : [now.shift === "keep" ? "A date on a weekend or holiday stays where it is." : shiftWords(now).trim()]),
    ...takenAlong(h, item, now, today)
  ].join(" ")
}

const moveOne = (h: Household, { id, name }: ScheduledItem, { due, to }: { readonly due: Day; readonly to: Day }, today: Day): Answering => Result.gen(function*() {
  const its = outlook(h, today).items.filter((i) => itemOf(h, i) === id), planned = (i: (typeof its)[number]) => choicesFor(h, i, today).move?.planned
  const pay = its.find((i) => i.day === due) ?? its.find((i) => i.nominal === due || planned(i) === due)
  if (!pay) return yield* refuse(`${name} has no payment due ${mediumDate(due)}.`)
  const { command, says } = yield* moveThisOne(h, pay, to, today), was = planned(pay), isBack = was === to
  return yield* did(command, `${says} The rest of its schedule is unchanged.${isBack || was === undefined ? "" : ` moveOne with \`to\` ${iso(was)} puts it back.`}`,
    isBack ? `put ${name} back on ${mediumDate(to)}.` : `moved ${name} to ${mediumDate(to)}.`)
})

const edit = (given: Changing, asked: Asked) => Result.gen(function*() {
  const { household: h, today } = asked, { moveOne: moved, name, ...others } = given, item = yield* meant(h, name, today)
  if (moved) {
    const also = Object.entries(others).filter(([, v]) => v !== undefined).map(([k]) => k).toSorted()
    return yield* also.length > 0 ? refuse(`\`moveOne\` goes on its own, with only \`name\`; this had ${also.join(", ")}.`) : moveOne(h, item, moved, today)
  }
  const said = (yield* Result.all([
    nameSaid(h, item, given.newName), amountSaid(asked, item, given), estimateSaid(item, given.estimate), accountsSaid(h, item, given), categorySaid(h, item, given.category)
  ])).filter((x) => x !== undefined)
  const schedule = yield* datesSaid(item, given, today), isMoved = JSON.stringify(schedule) !== JSON.stringify(item.schedule)
  const last = (yield* Result.all([wordsSaid(item, given.matchText), activeSaid(item, given.active)])).filter((x) => x !== undefined), edits = [...said, ...last]
  const all: ReadonlyArray<One> = [...said, ...(isMoved ? [{ what: "dates", says: datesWords(h, item, schedule, today) }] : []), ...last]
  if (all.length === 0) return yield* answers(`${item.name} already is as asked. Nothing changed.`)
  const commands: ReadonlyArray<HouseholdCommand> = [
    ...(edits.length === 0 ? [] : [{ domain: "scheduling", command: { kind: "editItem", item: item.id, edit: Object.assign({}, ...edits.map((e) => e.edit)) as Edit, today } } as const]),
    ...(isMoved ? [{ domain: "scheduling", command: { kind: "changeDates", item: item.id, schedule, today } } as const] : [])
  ]
  const { command } = yield* doing(h, together(commands), ""), after = Result.getOrElse(change(h, command), () => h), now = after.scheduling.items.find((i) => i.id === item.id)!
  // A payment already dealt with this period isn't expected again, so the forecast says which is next.
  const next = now.isActive ? outlook(after, today).items.find((i) => itemOf(after, i) === item.id && i.day <= Days.addMonths(today, lookAhead)) : undefined, each = next && Math.abs(next.amount)
  const first = isMoved && next ? outlook(h, today).items.find((i) => itemOf(h, i) === item.id) : undefined
  // Dates that skip over one that wasn't paid leave it out, which is easily missed.
  const dropped = first && next && next.day - first.day > periodDays(schedule) / 2 ? [`The payment that was expected ${mediumDate(first.day)} isn't any more: if it's still to be paid, start from its date instead.`] : []
  return yield* did(command, [
    `Changed ${item.name}:`, ...all.flatMap((x) => x.says ?? []), ...dropped,
    ...(next && each !== undefined ? [`Next: ${mediumDate(next.day)}${mayRead(asked) || each === given.amount ? `, ${formatMoney(Money.cents(each))}` : ""}.`] : now.isActive ? [`Nothing is due in the next ${lookAhead} months.`] : [])
  ].join(" "), `changed ${now.name}: ${all.map((x) => x.what).join(", ")}.`)
})

export const schedulingByHand = {
  add_scheduled_item: tool("Adds a repeating scheduled payment, income or transfer between two of the person's accounts to the app's Scheduled list, for something the person names that no bill or statement sets up (insurance paid once a year, a gym membership, rent, $750 to savings on the 1st and the 15th): it shows in the forecast on each date, and a bank transaction with matchText in its description is matched to it when it's imported. A bill whose lines should be tracked is better set up with set_up_biller. `account`, `toAccount` and `category` are names from get_finance_context. Dates on a weekend or holiday stay put unless `shift` says otherwise. Refused when an item with that name is already scheduled.", adding, add),
  edit_scheduled_item: tool("Changes a scheduled item on the app's Scheduled list, as its editor does: its name, amount (outright, or from a date with `amountFrom`), how often and when (twice a month too), what's done with a date on a weekend or holiday, the account, where a transfer goes, the category, whether it's a spending estimate, whether it's active (false pauses it), and the words that match its bank transactions. Give `name` and only what changes. New dates keep payments already made this period as paid. Card payments, the mortgage and the retirement plan's moves are worked out by the app and can't be changed here; neither can a job's pay amount (that's a raise) or an amount worked out from its bills; nor can a payment become a transfer or income here. Nothing is deleted. With `moveOne` (and only `name`), moves one payment to another day, just that once: the app's \"Move this one\".", changing, edit)
}
