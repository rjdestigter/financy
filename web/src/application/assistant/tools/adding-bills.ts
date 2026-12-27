import { Result } from "effect"
import { asBill, type Biller, type BillFile, type BillTemplate, type BillTemplateLine, checkedBill, estimate, hasTemplate, isPaidForATerm, type Meter, paymentDays, totalOfBill, totalOfCharges } from "../../../contexts/billing/index.ts"
import { change, type Household, type HouseholdCommand, schedulingFacts } from "../../../contexts/household/index.ts"
import { itemOccurrences, monthDayLabel, type Recurrence, type ScheduledItem } from "../../../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, Money, nameKey, type PartId, type ScheduledItemId } from "../../../shared-kernel/index.ts"
import { breakingDown, wasRemoved } from "../../bills/changing.ts"
import { filing } from "../../bills/file-bill.ts"
import { rateWords } from "../../bills/history.ts"
import { type Fresh, NotDealt, refuse, together } from "../../dealing.ts"
import { type Keeping, keptAs } from "../../documents.ts"
import { asSent, day, dayOfMonth, flag, type Given, group, listOf, money, needed, number, oneOf, phrases, saying, text } from "../arguments.ts"
import { accountTyped, categoryNamed, isIncomeCategory, maybe } from "../finding.ts"
import { oftenWords, repeatingOften } from "../how-often.ts"
import { type Asked, did, dollars, mayRead, nameOfCopy, tool } from "../tool.ts"
import { counted, formatMoney, mediumDate, pathOf, withoutNumbers } from "../words.ts"

/* A bill an assistant read, and a biller it sets up from one. */

const failed = Result.mapError(({ message }: { readonly message: string }) => new NotDealt({ message }))

const onBill = {
  date: needed(day("Statement date, yyyy-mm-dd")), from: day("First day the bill covers, yyyy-mm-dd"), to: day("Last day the bill covers, yyyy-mm-dd"),
  readings: listOf(needed(group({ meter: text("The meter's name"), amount: needed(number()), unit: text() })), "Use on each meter for the period, e.g. 640 kWh"),
  lines: needed(listOf(needed(group({
    name: needed(text("Use the template line's name when it's that charge")),
    line: text("The template line, when the name differs; \"Meter › Line\" when two meters have a line of that name"),
    amount: needed(money("Dollars; negative for a credit")), quantity: number(), unit: text()
  })), "This bill's charges and credits only (not a balance carried forward or a payment received).")),
  total: needed(money("This bill's new charges. The lines must add up to it to the cent.")),
  note: text(),
  document: text("Optional: the full path of the bill's PDF on this computer, so the app keeps a copy you can open from the bill. Leave it out if you don't have the file on disk.")
}
type OnBill = Given<typeof onBill>

const billOf = (biller: string, { date, document: _, lines, readings, total, ...more }: OnBill & { readonly source?: string | undefined }): BillFile => asBill({
  biller, date, total: dollars(total), ...asSent(more),
  lines: lines.map(({ amount, name, ...line }) => ({ name, amount: dollars(amount), ...asSent(line) })),
  ...(readings ? { readings: readings.map(({ amount, ...of }) => ({ amount, ...asSent(of) })) } : {})
})

// ── Filing one ──────────────────────────────────────────────────────────────────────────────────────────────────────

const billerOf = (h: Household, item: ScheduledItemId): Biller | undefined => h.billing.find((b) => b.item === item)
const itemIn = (h: Household, id: ScheduledItemId): ScheduledItem => h.scheduling.items.find((i) => i.id === id)!

/** The payment a bill that's filed is for, and the one after it. */
const paysOn = (h: Household, item: ScheduledItem, bill: PartId): { readonly due: Day; readonly next: Day | undefined } | undefined => {
  const { calendar } = schedulingFacts(h), due = paymentDays(billerOf(h, item.id)?.received ?? [], item.schedule, calendar).get(bill)
  if (due === undefined) return undefined
  const dates = itemOccurrences(item, due, Days.addMonths(due, 13), calendar).map((o) => o.nominal).filter((d) => d > due)
  return { due, next: dates.length === 0 ? undefined : dates.reduce(Days.earliest) }
}

interface Filed {
  readonly item: ScheduledItem
  readonly template: BillTemplate
  /** Which payment it's for, when that's for a whole term. */
  readonly term: string | undefined
  /** What the one after it is likely to be, and what that was before it came. */
  readonly next: Cents
  readonly before: Cents | undefined
}
/** What a bill that's been filed makes of the ones to come. */
const looking = (h: Household, before: Household, id: ScheduledItemId, bill: { readonly id: PartId; readonly date: Day }): Filed | undefined => {
  const item = itemIn(h, id), biller = billerOf(h, id), was = billerOf(before, id), pays = isPaidForATerm(item.schedule) ? paysOn(h, item, bill.id) : undefined
  if (!hasTemplate(biller)) return undefined
  const on = pays?.next ?? Days.addMonths(bill.date, 1), estimated = (t: BillTemplate) => totalOfCharges(estimate(t, on))
  return {
    item, template: biller.template, next: estimated(biller.template), before: hasTemplate(was) ? estimated(was.template) : undefined,
    term: pays && `this bill is due ${mediumDate(pays.due)}${pays.next === undefined ? "" : `; the next ${mediumDate(pays.next)}`}`
  }
}

const ratesOf = (t: BillTemplate): ReadonlyMap<PartId, string> => new Map(t.lines.map((l) => [l.id, rateWords(l, t)]))
const ratesChanged = (before: BillTemplate, now: BillTemplate): ReadonlyArray<string> => {
  const was = ratesOf(before), is = ratesOf(now)
  return now.lines.flatMap(({ id, name }) => (was.has(id) && was.get(id) !== is.get(id) ? [`${name}: ${was.get(id)} → ${is.get(id)}`] : [])).toSorted()
}

const adding = { biller: needed(text("The biller's name from get_finance_context, e.g. \"Enmax\"")), ...onBill, source: text("e.g. the PDF's file name") }

/** What's scheduled by a name as it's told here, without its account number. */
const toldAs = (h: Household, name: string): ReadonlyArray<ScheduledItem> => h.scheduling.items.filter((i) => nameKey(withoutNumbers(i.name)) === nameKey(name))

const add = ({ biller, ...sent }: Given<typeof adding>, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, called = toldAs(h, biller), [one] = called
  // It may be told by a name without its account number, which the app has with it.
  const file = yield* failed(checkedBill(billOf(one && called.length === 1 ? one.name : biller, sent)))
  const plain = yield* failed(filing(h, file, today, fresh)), { of } = plain.filed
  // By the name it has in the app, which the assistant's may only be part of.
  const keeps = yield* maybe(sent.document, (path): Result.Result<Keeping, NotDealt> => keptAs(path, of.name, file.date))
  const { command, filed: { bill, isReplaced, unlinked }, paid } = keeps ? yield* failed(filing(h, file, today, fresh, nameOfCopy(asked, keeps))) : plain
  const after = yield* failed(change(h, command)), then = looking(after, h, of.item, bill), was = billerOf(h, of.item)
  const total = formatMoney(totalOfBill(bill)), filed = `the ${of.name} bill dated ${mediumDate(bill.date)}`
  const { from, to } = bill, term = from === undefined ? "a term" : to === undefined ? `the term from ${mediumDate(from)}` : `the term ${mediumDate(from)} to ${mediumDate(to)}`
  const changes = then && hasTemplate(was) ? ratesChanged(was.template, then.template) : []
  return yield* did(command, [
    `Filed ${filed}: ${total}${isReplaced ? ", replacing the copy with that date" : ""}.${then?.term === undefined ? "" : ` It pays for ${term}: ${then.term}.`}${keeps ? " Kept a copy of the document with it." : ""}`,
    ...(paid ? [mayRead(asked) ? paid.full : paid.withoutAmounts] : []),
    ...(unlinked.length === 0 ? [] : [`Not on the template, so kept on this bill but left out of estimates: ${unlinked.join(", ")}. If one is a regular charge, it needs a line on the template (Bills screen) or the template line's name.`]),
    ...(changes.length === 0 ? [] : [`Rates refitted from this bill: ${changes.join("; ")}.`]),
    ...(then ? [`Estimate for the next bill: ${formatMoney(then.next)}${then.before === undefined || then.before === then.next ? "" : ` (was ${formatMoney(then.before)})`}.`] : [])
  ].join("\n"), `filed ${filed} (${total}).${paid ? ` ${paid.full}` : ""}`, keeps)
})

// ── Setting up who sends them ───────────────────────────────────────────────────────────────────────────────────────

/** A first payment further off than this is a slip. */
const mostYears = 50
const bases = ["usage", "daily", "dailyAndUsage", "fixed", "tax"] as const
const needsBoth = "Each meter needs a name and a unit."

const settingUp = {
  name: needed(text("What to call it, e.g. \"Telus\" or \"FortisAlberta\""), "It needs a name."),
  account: text("For a new item: the account it's paid from, by name from get_finance_context"),
  category: text("An existing category path for it, e.g. \"Utilities › Internet\""),
  frequency: oneOf(["monthly", "quarterly", "semiannual", "yearly"], "How often it's paid. Default monthly. quarterly, semiannual or yearly: a bill that pays for a term, such as insurance; give paymentDate instead of paymentDay."),
  paymentDay: saying(dayOfMonth("For a new monthly item: day of the month the payment comes out (1–31), or \"last\". A bill is paid by the first payment on or after its statement date."), "paymentDay should be a day of the month (1–31) or \"last\"."),
  paymentDate: day("For a new quarterly, semiannual or yearly item: yyyy-mm-dd of the first payment, usually the day its term starts. It repeats on that day each quarter, half year or year. A bill is paid by the payment nearest the start of its term (from), or without one the first on or after its date."),
  matchText: phrases("Words in the bank statement's description that mark the payment, e.g. [\"telus\"]. Defaults to the name."),
  meters: listOf(needed(group({ name: needed(text(), needsBoth), unit: needed(text(), needsBoth) })), "What's metered, if anything, e.g. Electricity in kWh"),
  lines: needed(listOf(needed(group({
    name: needed(text(), "A line has no name."),
    charged: needed(oneOf(bases, "usage: per unit used. daily: per day of the period. dailyAndUsage: both (delivery charges). fixed: the same each bill (a plan, a promotion). tax: a percentage of the other lines (GST).")),
    meter: text("For usage lines, the meter; for others, the meter whose section of the bill it's in. A tax with a meter applies to that meter's lines only."),
    untaxed: flag("Taxes on the bill don't apply to it (e.g. a phone payment that carries its own GST)"),
    ends: day("yyyy-mm-dd, for a promotion or payment plan that ends")
  })), "How the bill is worked out: one entry per regular charge or credit, in the bill's order. Rates are worked out from firstBill (and refined with each later bill).")),
  firstBill: needed(group(onBill, "A bill from them, filed straight away. Its lines use the names above."), "It needs firstBill.")
}
type SettingUp = Given<typeof settingUp>

/** Where the rates of taxes start, until a bill says. */
const usualTax = 0.05
/** Days a bill covers until one says. */
const usualDays = 30

const templateLine = (l: SettingUp["lines"][number], meters: ReadonlyArray<Meter>, id: () => string): Result.Result<BillTemplateLine, string> => {
  const { charged: basis, ends, name, untaxed } = l, isMetered = basis === "usage" || basis === "dailyAndUsage", key = l.meter === undefined ? undefined : nameKey(l.meter)
  const named = key === undefined ? undefined : meters.find((m) => nameKey(m.name) === key) ?? meters.find((m) => nameKey(m.unit) === key)
  if (key !== undefined && !named) return Result.fail(`“${name}” names a meter that isn't in meters.`)
  const meter = named ?? (isMetered && meters.length === 1 ? meters[0] : undefined)
  if (isMetered && !meter) return Result.fail(`“${name}” is charged by use, so it needs a meter.`)
  return Result.succeed({
    id: id() as PartId, name, basis, perUnit: 0, perDay: 0, fixed: Money.zero, rate: basis === "tax" ? usualTax : 0, isUsage: basis === "usage",
    ...(meter ? { meterID: meter.id } : {}), ...(ends === undefined ? {} : { ends }), ...(untaxed ? { untaxed } : {})
  })
}
const hasTwins = (names: ReadonlyArray<string>): boolean => new Set(names.map(nameKey)).size < names.length

const templateFrom = ({ firstBill: { from, to }, lines: sent, meters: metered = [] }: SettingUp, { id }: Fresh): Result.Result<BillTemplate, NotDealt> => {
  const meters = metered.map(({ name, unit }): Meter => ({ id: id() as PartId, name, unit, usage: Array<number>(12).fill(0) }))
  const lines = sent.map((l) => templateLine(l, meters, id)), problems = [
    ...lines.flatMap((l) => (Result.isFailure(l) ? [l.failure] : [])), ...(lines.length === 0 ? ["It needs at least one line."] : []),
    ...(hasTwins(sent.map((l) => l.name)) ? ["Two lines have the same name; give each its own."] : []),
    ...(hasTwins(meters.map((m) => m.name)) ? ["Two meters have the same name; give each its own."] : [])
  ]
  return problems.length > 0 ? refuse(problems.join(" ")) : Result.succeed({
    meters, lines: lines.filter(Result.isSuccess).map((l) => l.success), followsBills: true,
    days: from === undefined || to === undefined ? usualDays : Days.daysBetween(from, to) + 1
  })
}

/** When a new one is paid, and from which day on. */
const whenPaid = ({ firstBill, frequency: how = "monthly", paymentDate, paymentDay }: SettingUp, today: Day): Result.Result<{ readonly recurrence: Recurrence; readonly start: Day }, NotDealt> => {
  if (how === "monthly") {
    if (paymentDate !== undefined) return refuse("paymentDate is for a quarterly, semiannual or yearly bill; a monthly one takes paymentDay.")
    if (paymentDay === undefined) return refuse("paymentDay should be a day of the month (1–31) or \"last\".")
    return Result.succeed({ recurrence: { kind: "monthly", on: paymentDay === "last" ? { kind: "last" } : { kind: "day", day: paymentDay } }, start: firstBill.date })
  }
  if (paymentDay !== undefined) return refuse(`A ${how} bill takes paymentDate (yyyy-mm-dd, the first payment), not paymentDay.`)
  if (paymentDate === undefined) return refuse(`A ${how} bill needs paymentDate: yyyy-mm-dd of its first payment, usually the day its term starts.`)
  if (paymentDate > Days.addMonths(today, mostYears * 12) || paymentDate < Days.addMonths(today, -mostYears * 12)) return refuse(`\`paymentDate\` is more than ${mostYears} years from today.`)
  return Result.succeed({ recurrence: repeatingOften(how, paymentDate), start: paymentDate })
}

/** One that's scheduled already keeps its account, its dates and its category. */
const existing = (h: Household, item: ScheduledItem): Result.Result<ScheduledItem, NotDealt> =>
  item.flow.kind !== "expense" ? refuse(`${item.name} is a scheduled ${item.flow.kind}, not a bill.`)
    : hasTemplate(billerOf(h, item.id)) ? refuse(`${item.name} is already set up with a bill template; use add_bill for its bills.`)
    : wasRemoved(h, item.id) ? refuse(`${item.name} had a bill template that was removed. The user can bring it back on the Bills screen, by breaking its bills down again; then use add_bill for its bills.`)
    : Result.succeed(item)

const madeNew = (h: Household, sent: SettingUp, total: Cents, { fresh, today }: Asked): Result.Result<ScheduledItem, NotDealt> => Result.gen(function*() {
  const { matchText, name } = sent, account = yield* sent.account === undefined ? refuse("It needs the `account` it's paid from.") : accountTyped(h, sent.account), category = yield* maybe(sent.category, (c) => categoryNamed(h, "category", c)), { recurrence, start } = yield* whenPaid(sent, today)
  if (category !== undefined && isIncomeCategory(h, category)) return yield* refuse(`${pathOf(h, category)} is an income category; a bill needs a spending category.`)
  return {
    id: fresh.id() as ScheduledItemId, name, detail: "", note: "", amount: { kind: "fixed", amount: total }, flow: { kind: "expense", account: account.id }, isEstimate: false, isActive: true,
    schedule: { recurrence, start, end: { kind: "never" }, shift: "keep", calendar: "bank" }, matchText: (matchText?.length ? matchText : [name]).map((w) => w.toLowerCase()), ...(category === undefined ? {} : { category })
  }
})

const setUp = (sent: SettingUp, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, { document } = sent.firstBill, exact = h.scheduling.items.find((i) => nameKey(i.name) === nameKey(sent.name)), called = exact ? [exact] : toldAs(h, sent.name), [had] = called
  if (called.length > 1) return yield* refuse(`${counted(called.length, "scheduled item")} are called “${sent.name}” here, without their account numbers. The person can rename one in the app.`)
  if (had) yield* existing(h, had)
  const name = had?.name ?? sent.name, template = yield* templateFrom(sent, fresh), file = yield* failed(checkedBill(billOf(name, sent.firstBill)))
  const item = had ?? (yield* madeNew(h, sent, sent.firstBill.total, asked)), keeps = yield* maybe(document, (path) => keptAs(path, name, file.date))
  const started: HouseholdCommand = together([...(had ? [] : [{ domain: "scheduling", command: { kind: "addItem", item } } as const]), breakingDown(item, template, today)])
  // The first bill doesn't move the payments: when they are was just said, or is as the person has it.
  const ready = yield* failed(change(h, started)), { command, filed: { bill, unlinked }, paid } = yield* failed(filing(ready, file, undefined, fresh, keeps && nameOfCopy(asked, keeps)))
  const after = yield* failed(change(ready, command)), then = looking(after, h, item.id, bill), { flow, schedule } = itemIn(after, item.id)
  const from = h.ledger.accounts.find((a) => a.id === (flow.kind === "expense" ? flow.account : undefined))?.name ?? "its account"
  const lines = then?.template.lines ?? [], total = formatMoney(totalOfBill(bill)), dated = mediumDate(bill.date)
  const when = schedule.recurrence.kind === "monthly" ? `on the ${monthDayLabel(schedule.recurrence.on)}` : oftenWords(schedule)
  return yield* did(together([started, command]), [
    `${had ? `Added a bill template to your existing scheduled item ${name} (its account, dates and category are unchanged): paid from ${from}` : `Set up ${name}, paid from ${from}`} ${when}${
      then?.term === undefined ? "" : ` (${then.term})`}, with ${counted(lines.length, "line")}, and filed the ${dated} bill (${total}).${keeps ? " Kept a copy of the document with it." : ""}`,
    ...(paid ? [mayRead(asked) ? paid.full : paid.withoutAmounts] : []),
    ...(then ? [`Rates from that bill: ${then.template.lines.map((l) => `${l.name} ${rateWords(l, then.template)}`).join("; ")}.`] : []),
    ...(unlinked.length === 0 ? [] : [`Not matched to a line, so left out of estimates: ${unlinked.join(", ")}.`]),
    ...(template.meters.length === 0 ? [] : ["Use is the same every month until more bills arrive; each new bill refines the seasons and rates."]),
    ...(then ? [`Estimate for the next bill: ${formatMoney(then.next)}.`] : [])
  ].join("\n"), `set up ${name} and filed its ${dated} bill.${paid ? ` ${paid.full}` : ""}`, keeps)
})

export const addingBills = {
  add_bill: tool("Adds a utility bill to a biller set up in the app. Its lines link to the bill template by name, the estimate for future bills is refitted, and the payment it's due on uses its exact amount. Returns the next estimate and any price changes. A bill with the same date replaces the earlier copy.", adding, add),
  set_up_biller: tool("Sets up a utility or other bill (power, gas, water, internet, phone; insurance paid once a quarter, half year or year): the scheduled payment, and a bill template saying how each line is charged, with rates worked out from a first bill, which is filed too. If a scheduled item with that name already exists without a template (set up by hand), the template is added to it and its account, dates and category are kept. Use add_bill for later bills.", settingUp, setUp)
}
