import { Result } from "effect"
import { canMark, type ForecastItem, verbOf } from "../../../contexts/forecast/index.ts"
import { change, type Household } from "../../../contexts/household/index.ts"
import { balanceOn, findAccount, register } from "../../../contexts/ledger/index.ts"
import { type Cents, type Day, Money, nameKey } from "../../../shared-kernel/index.ts"
import { dontSkip, markAsDone, NotDealt, refuse, skipThisOne } from "../../dealing.ts"
import { outlook } from "../../household-forecast.ts"
import { day, flag, type Given, money, text } from "../arguments.ts"
import { type Asked, did, mayRead, tool } from "../tool.ts"
import { formatMoney, heldAlready, keysOf, mediumDate, shownMove } from "../words.ts"

/* What the forecast expects, dealt with by an assistant as the person would on screen: it happened, or not this one. */

const which = { id: text("The movement's id from get_calendar."), name: text("The scheduled item's name as the app has it, e.g. \"Telus\". Without `due`, its next occurrence (an overdue one first).") }
const marking = {
  ...which,
  due: day("yyyy-mm-dd, the date it's expected, to pick another occurrence."),
  amount: money("Dollars actually paid or received, positive. Leave out to use the expected amount."),
  date: day("yyyy-mm-dd it happened, today or earlier. Leave out for today (or its due date, if overdue).")
}
const skipping = { ...which, due: day("yyyy-mm-dd, the date it's expected, to pick another occurrence than the next."), restore: flag("Put a skipped occurrence back.") }

/** The expected payment that's meant, or the skipped one when it's to be put back. */
const meant = ({ due, id, name }: { readonly id: string | undefined; readonly name: string | undefined; readonly due: Day | undefined }, { household: h, today }: Asked, isSkipped: boolean): Result.Result<ForecastItem, NotDealt> => {
  const { items, skipped } = outlook(h, today), all = isSkipped ? skipped : items, what = isSkipped ? "skipped" : "expected"
  if (id !== undefined) {
    const it = all.find((i) => i.id === id)
    if (it) return Result.succeed(it)
    return refuse(register(h.ledger).some((r) => r.row === id) ? "That id is a transaction that's already recorded, not something expected."
      : !isSkipped && skipped.some((i) => i.id === id) ? "That occurrence is skipped. Put it back first (skip_occurrence with restore)."
      : `Nothing ${what} has that id. It may have been recorded or changed since; look again with get_calendar.`)
  }
  if (name === undefined) return refuse("It needs an `id` from get_calendar, or the item's `name`.")
  const want = nameKey(name), could = all.filter(canMark), same = could.filter((i) => keysOf(i.name).includes(want))
  const fits = same.length > 0 ? same : could.filter((i) => keysOf(i.name).some((k) => k.includes(want))), names = [...new Set(fits.map((i) => i.name))].toSorted()
  if (names.length === 0) return refuse(`Nothing ${what} is called “${name}”. Use the name as it is in the app's Scheduled list.`)
  if (names.length > 1) return refuse(`More than one item matches: ${names.slice(0, 8).join(", ")}. Use the full name.`)
  const isOne = (some: ReadonlyArray<ForecastItem>): boolean => new Set(some.map((i) => (i.source.kind === "scheduled" ? i.source.item : i.source.kind === "cardPayment" ? i.source.card : i.source.kind))).size <= 1
  const inTurn = fits.toSorted((a, b) => a.day - b.day), it = due === undefined ? inTurn[0] : inTurn.find((i) => i.nominal === due || i.day === due)
  if (!isOne(due === undefined ? fits : fits.filter((i) => i.nominal === due || i.day === due))) {
    return refuse(`More than one item is called “${names[0]}”. Say which occurrence with its \`id\` from get_calendar, or with \`due\` when only one of them is ${what} that day. The person can also give one another name.`)
  }
  return it ? Result.succeed(it) : refuse(`${names[0]} isn't ${what} on ${mediumDate(due!)}. Next: ${inTurn.slice(0, 3).map((i) => mediumDate(i.day)).join("; ")}.`)
}

const where = ({ household }: Asked, { account, to }: ForecastItem, amount: Cents, isShown: boolean): string => shownMove(household, amount, account, to, isShown)

const markPaid = ({ amount, date, ...of }: Given<typeof marking>, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, item = yield* meant(of, asked, false), { source } = item
  if (source.kind === "alongside") return yield* refuse(`${item.name} comes with the pay (${nameOfPay(h, item)}): mark or skip the pay itself.`)
  if (item.hasLeft) return yield* refuse(`${item.name} has left its account already, and arrives by itself.`)
  if (!canMark(item)) {
    return yield* refuse(source.kind === "growth" ? `${item.name} is interest or growth: it arrives with the statement and can't be marked.` : `${item.name} is worked out by the app, so it can't be marked.`)
  }
  if (amount !== undefined && amount <= 0) return yield* refuse("`amount` should be dollars, more than zero.")
  if (date !== undefined && date > today) return yield* refuse("`date` is after today. Something that hasn't happened yet can't be marked.")
  const { command, says } = yield* markAsDone(h, item, today, fresh, { ...(amount === undefined ? {} : { amount }), ...(date === undefined ? {} : { day: date }) })
  const paid = amount === undefined ? item.amount : item.amount > 0 ? amount : Money.negate(amount), reads = mayRead(asked), isOther = paid !== item.amount
  const from = findAccount(h.ledger, item.account)!, after = yield* Result.mapError(change(h, command), ({ message }) => new NotDealt({ message })), moves = balanceOn(after.ledger, from.id, today) !== balanceOn(h.ledger, from.id, today)
  return yield* did(command, [
    `Marked ${item.name} as ${verbOf(h.ledger, item)}: ${where(asked, item, paid, reads || amount !== undefined)}${date === undefined ? "" : `, dated ${mediumDate(date)}`}.`,
    `It was expected ${item.isLate ? `${mediumDate(item.lateSince ?? item.nominal)} and was overdue` : mediumDate(item.day)}.`,
    ...(isOther && reads ? [`The expected amount was ${formatMoney(Money.cents(Math.abs(item.amount)))}.`] : []), moves ? "It now counts in the balance and is off the forecast." : `It's off the forecast. ${heldAlready(from)}`
  ].join(" "), `m${says.slice(1)}`)
})
const nameOfPay = (h: Household, { source }: ForecastItem): string => (source.kind === "alongside" ? h.scheduling.items.find((i) => i.id === source.item)?.name : undefined) ?? "its pay"

/** What a card's payment is of, as an assistant is told. */
export const cardPayment = (h: Household, { slot, source }: ForecastItem): string | undefined => {
  if (source.kind !== "cardPayment") return undefined
  const key = slot?.key, name = findAccount(h.ledger, source.card)?.name ?? "card's"
  return `${name} payment${!key ? "" : key.kind === "charge" ? ` covering ${h.scheduling.items.find((i) => i.id === key.item)?.name ?? "a charge"}` : " for its statement"}`
}
export const cardMoves = "The user can move it to another day in Cash flow, with “Move this one…” on it."
/** Why something in the forecast isn't a scheduled item. Undefined for one that is. */
export const notScheduled = (h: Household, item: ForecastItem): string | undefined => {
  const card = cardPayment(h, item)
  return card !== undefined ? `The ${card} is worked out by the app from what's on the card. ${cardMoves}`
    : item.source.kind === "scheduled" ? undefined : `${item.name} is worked out by the app (the mortgage, the budget or the retirement plan).`
}

const skip = ({ restore = false, ...of }: Given<typeof skipping>, asked: Asked) => Result.gen(function*() {
  const { household: h, today } = asked, item = yield* meant(of, asked, restore)
  if (item.source.kind === "alongside") return yield* refuse(`${item.name} comes with the pay (${nameOfPay(h, item)}): mark or skip the pay itself.`)
  const why = notScheduled(h, item), on = `${item.name} on ${mediumDate(item.day)}`, what = `${on} (${where(asked, item, item.amount, mayRead(asked))})`
  if (why !== undefined) return yield* refuse(`Only scheduled items can be skipped. ${why}`)
  if (restore) return yield* did((yield* dontSkip(item)).command, `Put back ${what}. It's on the forecast again.`, `put back ${on}.`)
  if (item.isLate) {
    return yield* refuse(`${item.name} was due ${mediumDate(item.lateSince ?? item.nominal)} and is overdue, so it can't be skipped here. If it was paid, mark it as paid; otherwise the user can change it in the app.`)
  }
  return yield* did((yield* skipThisOne(h, item, today)).command, `Skipped ${what}. It's off the forecast; the rest of its schedule is unchanged. skip_occurrence with restore puts it back.`, `skipped ${on}.`)
})

const byIdOrName = "Pick it out with `id` (from get_calendar), or with `name` and, when it isn't the next one, `due`."
export const dealingWithPayments = {
  mark_paid: tool(`Records something the app expects (a bill, a payment, a transfer, pay coming in) as having happened, so it counts in the balance and comes off the forecast: the app's "Mark as paid". ${byIdOrName} Give \`amount\` only if it differed from what was expected, and \`date\` only if it wasn't today. Interest and growth can't be marked.`, marking, markPaid),
  skip_occurrence: tool(`Skips one occurrence of a scheduled item (this month's payment isn't happening), taking it off the forecast: the app's "Skip this one". ${byIdOrName} With \`restore\` true, puts a skipped one back. Only scheduled items, and not one that's overdue.`, skipping, skip)
}
