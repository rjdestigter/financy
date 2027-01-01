import { Match, Result } from "effect"
import { type ForecastItem, wayOut } from "../contexts/forecast/index.ts"
import { type Household, type HouseholdCommand, jobsOf, schedulingFacts } from "../contexts/household/index.ts"
import { findAccount, register, type RegisterRow } from "../contexts/ledger/index.ts"
import {
  type Carried, changeDates, type Edit, type Flow, isOneTime, isRunning, itemOccurrences, type Occurrence, occurrenceKey, onceOn, perMonth, placedOn,
  riseFactor, scheduledAmount, scheduleLabel, type Schedule, type ScheduledItem, typicalAmount
} from "../contexts/scheduling/index.ts"
import { type AccountId, type Cents, type Day, Days, Money, type ScheduledItemId } from "../shared-kernel/index.ts"
import { type CountedOnTop, countedOnTop } from "./budget/counted-on-top.ts"
import { colourKey } from "./colour.ts"
import { type Dealing, type Dealt, doing, type Fresh, NotDealt, refuse } from "./dealing.ts"
import { comesFromBills, riseOf, sizeOfBill, typicalOf } from "./bills/expected-bills.ts"
import { outlook } from "./household-forecast.ts"
import { inflationOf } from "./looking-ahead.ts"

/* Scheduled: everything the forecast expects because someone set it up, and what can be changed of it. */

// ── The list ────────────────────────────────────────────────────────────────────────────────────────────────────────

export interface ScheduledRow {
  readonly item: ScheduledItem
  /** "Monthly on the 1st · rises with inflation" */
  readonly summary: string
  /** Signed: what comes in is positive. Words where there's no one amount. */
  readonly amount: Cents | string
  /** Why the forecast counts it beside the budget's plans, when it looks like something they could plan. */
  readonly onTop?: CountedOnTop
  /** Its next payment in the forecast. */
  readonly next: ForecastItem | undefined
  readonly colour: string | undefined
}

export interface ScheduledGroup {
  readonly name: string
  readonly rows: ReadonlyArray<ScheduledRow>
}

export interface ScheduledList {
  readonly active: number
  /** About what a month brings and takes, of what's still running. */
  readonly inEachMonth: Cents
  readonly outEachMonth: Cents
  readonly hasMortgage: boolean
  readonly groups: ReadonlyArray<ScheduledGroup>
}

export const firstAccount = (flow: Flow): AccountId => (flow.kind === "transfer" ? flow.from : flow.account)
const accountName = (h: Household, id: AccountId | undefined): string => (id && findAccount(h.ledger, id)?.name) ?? "an account"

/** The job whose pay an item is, if it's one. */
export const jobOf = (h: Household, { id }: Pick<ScheduledItem, "id">) => jobsOf(h).find((j) => j.ruleID === id)

/** "2.10%": two decimals, or three where they say something. */
export const percent = (rate: number): string => `${(rate * 100).toFixed(3).replace(/0$/, "")}%`

/** When it runs, for one that hasn't begun or has an end: several can share a name. */
const runsWhen = ({ end, start }: Schedule, today: Day): string | undefined =>
  end.kind === "on" ? (start > today ? (Days.monthYear(start) === Days.monthYear(end.day) ? `In ${Days.monthYear(start)}` : `${Days.monthYear(start)} to ${Days.monthYear(end.day)}`) : `To ${Days.monthYear(end.day)}`)
    : start > today ? `From ${Days.monthYear(start)}` : undefined

/** "Monthly on the 1st · rises with inflation" */
export const summaryOf = (h: Household, item: ScheduledItem, today: Day): string => {
  const { amount, amountVaries, flow, rises, schedule } = item, job = jobOf(h, item)
  const onCard = flow.kind !== "transfer" && findAccount(h.ledger, flow.account)?.kind === "creditCard"
  return [
    isOneTime(schedule) ? undefined : runsWhen(schedule, today),
    scheduleLabel({ ...schedule, shift: "keep" }),
    job ? (job.statements.length === 0 ? "worked out on Pay" : "from your pay statements")
      : comesFromBills(h, item) ? "from its bills"
      : amount.kind === "seasonal" ? "varies by season"
      : amount.kind === "steps" ? "changes over time"
      : amountVaries ? "amount varies" : undefined,
    flow.kind === "transfer" ? `to ${accountName(h, flow.to)}` : onCard ? accountName(h, flow.account) : undefined,
    rises && (rises.rate === undefined ? "rises with inflation" : `rises ${percent(rises.rate)} a year`),
    item.recordsItselfFrom === undefined ? undefined : "records automatically",
    h.retirement?.homeSale?.stops.includes(item.id) ? "stops when your home's sold" : undefined
  ].filter((w) => w).join(" · ")
}

const byName = (a: ScheduledItem, b: ScheduledItem): number => (a.name < b.name ? -1 : a.name > b.name ? 1 : a.schedule.start - b.schedule.start)

const groupsOf = (items: ReadonlyArray<ScheduledItem>): ReadonlyArray<{ readonly name: string; readonly items: ReadonlyArray<ScheduledItem> }> => {
  const oneTime = items.filter((i) => isOneTime(i.schedule)), repeating = items.filter((i) => !isOneTime(i.schedule))
  const of = (kind: Flow["kind"]) => repeating.filter((i) => i.flow.kind === kind)
  return [
    { name: "Income", items: of("income") },
    { name: "Bills and payments", items: of("expense").filter((i) => !i.isEstimate) },
    { name: "Transfers between your accounts", items: of("transfer").toSorted(byName) },
    { name: "Spending estimates", items: of("expense").filter((i) => i.isEstimate) },
    { name: "One-time", items: oneTime.toSorted((a, b) => placedOn(a.schedule) - placedOn(b.schedule)) }
  ].filter((g) => g.items.length > 0)
}

/** One that stands for a payment of the mortgage. Its amount, dates and account are the mortgage's, whatever the item says. */
export const isOfMortgage = (h: Household, { id }: Pick<ScheduledItem, "id">): boolean => schedulingFacts(h).paidByMortgage.has(id)

/** The scheduled item a payment in the forecast is of. */
export const itemOf = (h: Household, { source }: ForecastItem): ScheduledItemId | undefined =>
  source.kind === "scheduled" ? source.item : source.kind === "mortgagePayment" ? h.mortgage?.paymentRuleID : source.kind === "mortgageExtra" ? source.plan : undefined

/** The next payment the forecast has of each item, the mortgage's with them. */
const nextOf = (h: Household, today: Day): ReadonlyMap<ScheduledItemId, ForecastItem> => {
  const next = new Map<ScheduledItemId, ForecastItem>()
  for (const i of outlook(h, today).items) {
    const item = itemOf(h, i)
    if (item !== undefined && !next.has(item)) next.set(item, i)
  }
  return next
}

/** What one payment of it comes to, about. A bill's is the average of a year's. A pay's and the mortgage's are what the forecast has for the next one. */
const eachOf = (h: Household, item: ScheduledItem, next: ForecastItem | undefined, today: Day): Cents =>
  (jobOf(h, item) || isOfMortgage(h, item)) && next ? Money.cents(Math.abs(next.amount)) : isOfMortgage(h, item) ? Money.zero : typicalOf(h, item, today) ?? typicalAmount(item.amount)

export const scheduledList = (h: Household, today: Day): ScheduledList => {
  const { calendar } = schedulingFacts(h), { items } = h.scheduling, next = nextOf(h, today), colour = colourKey(h.ledger.categories)
  // The mortgage's payment is counted once, from the forecast, whether or not an item stands for it.
  const running = items.filter((i) => isRunning(i, today, calendar) && !isOfMortgage(h, i))
  const eachMonth = (some: ReadonlyArray<ScheduledItem>): Cents => Money.sum(some.map((i) => perMonth(i.schedule, eachOf(h, i, next.get(i.id), today))))
  const onTop = countedOnTop(h, today), spending = outlook(h, today).dayToDay
  const { mortgage: terms } = h, due = terms && next.get(terms.paymentRuleID)
  const forecast = (s: Schedule, i: ForecastItem | undefined): Cents => (i ? perMonth(s, Money.cents(Math.abs(i.amount))) : Money.zero)
  // Nothing once it's paid off, but for the property tax that goes on.
  const mortgage = terms ? Money.sum([
    forecast(terms.paymentSchedule, due),
    ...terms.extras.filter((p) => isRunning({ isActive: p.enabled, schedule: p.schedule }, today, calendar)).map((p) => forecast(p.schedule, next.get(p.id)))
  ]) : Money.zero
  return {
    active: items.filter((i) => i.isActive).length,
    inEachMonth: eachMonth(running.filter((i) => i.flow.kind === "income")),
    outEachMonth: Money.add(eachMonth(running.filter((i) => i.flow.kind !== "income")), mortgage),
    hasMortgage: mortgage > 0,
    groups: groupsOf(items).map(({ items, name }) => ({
      name,
      rows: items.map((item): ScheduledRow => {
        const each = eachOf(h, item, next.get(item.id), today), why = onTop.get(item.id)
        return {
          ...(why ? { onTop: why } : {}), item, summary: summaryOf(h, item, today), next: next.get(item.id), colour: colour(item.category, item.flow.kind === "transfer"),
          amount: spending?.replaced.has(item.id) ? `Your budget plans ${spending.notPlanned > 0 ? "part of " : ""}this`
            : item.sizing === "wholeBalance" ? "Everything in it" : item.sizing === "asNeeded" ? "As needed"
            : item.flow.kind === "income" ? each : Money.negate(each)
        }
      })
    }))
  }
}

// ── One item ────────────────────────────────────────────────────────────────────────────────────────────────────────

export interface ComingDate extends Occurrence {
  readonly amount: Cents
}

export interface ScheduledDetails {
  readonly next: ForecastItem | undefined
  /** The next few dates, with what's expected on each. */
  readonly dates: ReadonlyArray<ComingDate>
  /** What stood for its payments, the latest first. */
  readonly matched: ReadonlyArray<RegisterRow>
  /** Why the forecast can't take the money from where it says. */
  readonly lockedIn: string | undefined
}

const datesShown = 6

/** One row for each payment that stood for it: the side in its own account, where there is one. */
const matchedRows = (h: Household, { flow, id }: ScheduledItem): ReadonlyArray<RegisterRow> =>
  [...Map.groupBy(register(h.ledger), (r) => r.entry).values()].flatMap((sides) => {
    if (!sides.some((r) => r.posting.settles?.item === id)) return []
    return [sides.find((r) => r.account === firstAccount(flow)) ?? sides.find((r) => r.posting.settles?.item === id)!]
  }).toSorted((a, b) => b.day - a.day)

export const scheduledDetails = (h: Household, item: ScheduledItem, today: Day): ScheduledDetails => {
  const { calendar } = schedulingFacts(h), { items } = outlook(h, today), { flow } = item
  const mine = items.filter((i) => itemOf(h, i) === item.id)
  const inForecast = new Map(mine.map((i) => [i.id, Money.cents(Math.abs(i.amount))]))
  /** What it comes to is worked out as the forecast goes, not what the item says. */
  const billed = sizeOfBill(h, inflationOf(h)), isWorkedOut = item.sizing !== undefined || jobOf(h, item) !== undefined
  const from = findAccount(h.ledger, firstAccount(flow))
  const isLocked = flow.kind !== "income" && from && wayOut(from, flow.kind === "transfer" && flow.to ? findAccount(h.ledger, flow.to) : undefined) === "nowhere"
  return {
    next: mine[0],
    dates: itemOccurrences(item, today, Days.addMonths(today, 24), calendar).toSorted((a, b) => a.actual - b.actual).slice(0, datesShown).map((o) => ({
      ...o, amount: (isWorkedOut ? inForecast.get(`${item.id}|${occurrenceKey(o)}`) : billed(item, o)?.amount) ?? scheduledAmount(item, o.nominal, inflationOf(h))
    })),
    matched: matchedRows(h, item),
    lockedIn: isLocked
      ? `The money in ${from.name} is locked in until it's moved to a LIF, so the forecast ${flow.kind === "transfer" ? "moves nothing" : "doesn't take this from it"}.`
      : undefined
  }
}

/** What "Rises each year" comes to, in words. */
export const riseWords = (h: Household, item: Pick<ScheduledItem, "amount" | "id" | "rises">, today: Day): string => {
  const { amount } = item, rises = riseOf(h, item)
  if (!rises) return "The forecast keeps today's amount for good. For spending that follows prices (groceries, utilities, insurance), have it rise with inflation."
  const now = typicalOf(h, item, today) ?? typicalAmount(amount), inflation = inflationOf(h), { month, year } = Days.civil(today), first = Days.civil(rises.from).year
  const on = (years: number): Day => Days.day(year + years, month, 1)
  const then = (years: number): number => now * riseFactor(rises, on(years), inflation)
  const whole = (n: number): string => Money.formatMoney(Money.rounded(n), { decimals: false })
  const later = [10, 20, 30].map((n) => `${whole(then(n))} in ${year + n}`).join(", ")
  // A rate of its own grows faster or slower than prices, so what it buys changes.
  const real = rises.rate === undefined || Math.abs(rises.rate - inflation) <= 0.0001 ? ""
    : ` With inflation at ${percent(inflation)}, that's ${whole(then(30) / Math.pow(1 + inflation, year + 30 - first))} in today's dollars by ${year + 30}, against ${whole(now)} now.`
  return `Up each January 1 in the forecast: ${later}.${first < year ? ` The amount is in ${first} dollars.` : ""}${real}`
}

// ── Changing ────────────────────────────────────────────────────────────────────────────────────────────────────────

const goneSince = () => refuse("That scheduled item isn't there any more.")
const scheduling = (command: Extract<HouseholdCommand, { domain: "scheduling" }>["command"]): HouseholdCommand => ({ domain: "scheduling", command })

export interface NewItem {
  readonly isOnce: boolean
  readonly isTransfer: boolean
}

/** One at $0, to be filled in: monthly on the 1st from today, or once a month from now. */
export const newItem = (
  h: Household, { isOnce, isTransfer }: NewItem, main: AccountId, today: Day, { id }: Fresh
): Result.Result<Dealt & { readonly item: ScheduledItemId }, NotDealt> => {
  // A transfer needs somewhere to go: the first other account that holds money.
  const other = h.ledger.accounts.find((a) => a.id !== main && ["chequing", "savings", "investment"].includes(a.kind))
  if (isTransfer && !other) return Result.fail(new NotDealt({ message: "A transfer needs a second account to go to." }))
  const monthly: Schedule = { recurrence: { kind: "monthly", on: { kind: "day", day: 1 } }, shift: "keep", calendar: "bank", start: today, end: { kind: "never" } }
  const item: ScheduledItem = {
    id: id() as ScheduledItemId, name: isTransfer ? "New transfer" : "New item", detail: "", note: "",
    flow: isTransfer && other ? { kind: "transfer", from: main, to: other.id } : { kind: "expense", account: main },
    amount: { kind: "fixed", amount: Money.zero }, schedule: isOnce ? onceOn(monthly, Days.addMonths(today, 1)) : monthly,
    matchText: [], isEstimate: false, isActive: true
  }
  return Result.map(doing(h, scheduling({ kind: "addItem", item }), `Added “${item.name}”. Give it a name and an amount.`), (dealt) => ({ ...dealt, item: item.id }))
}

const editWords = (name: string, edit: Edit): string =>
  edit.isActive === false ? `Paused “${name}”. It isn't part of the forecast.`
    : edit.isActive === true ? `“${name}” is part of the forecast again.`
    : edit.name !== undefined ? `Renamed “${name}” to “${edit.name.trim()}”.`
    : edit.amount || "sizing" in edit ? `Changed the amount of “${name}”.`
    : `Changed “${name}”.`

export const editScheduled = (h: Household, item: ScheduledItemId, edit: Edit, today: Day): Dealing => {
  const now = h.scheduling.items.find((i) => i.id === item)
  return now ? doing(h, scheduling({ kind: "editItem", item, edit, today }), editWords(now.name, edit)) : goneSince()
}

const doneWord = { income: "received", expense: "paid", transfer: "done" } as const

/** "December's payment stays paid: the one recorded for Dec 1, 2026 now counts for Dec 5, 2026." */
export const carriedWords = ({ flow }: ScheduledItem, called = "payment") => ({ from, kind, to }: Carried): string => {
  const what = `${Days.monthName(from)}'s ${called}`, was = Days.mediumDate(from), now = Days.mediumDate(to)
  return Match.value(kind).pipe(
    Match.when("recorded", () => `${what} stays ${doneWord[flow.kind]}: the one recorded for ${was} now counts for ${now}.`),
    Match.when("skipped", () => `${what} stays skipped: the skip on ${was} moved to ${now}.`),
    Match.when("unrecorded", () => `${what} isn't recorded again: the one recorded for ${was} and deleted now counts for ${now}.`),
    Match.when("moved", () => `${what} stays on the day you moved it to: the one planned for ${was} is now planned for ${now}.`),
    Match.when("unmoved", () => `${what} is back on its date: the new dates have no room for it on ${now}, where you'd moved it.`),
    Match.exhaustive
  )
}

/** What other dates would take along of what was already dealt with, a sentence for each. */
export const takenAlong = (h: Household, item: ScheduledItem, schedule: Schedule, today: Day): ReadonlyArray<string> =>
  Result.match(changeDates(item, { kind: "changeDates", item: item.id, schedule, today }, schedulingFacts(h)), { onFailure: () => [], onSuccess: ({ carried }) => carried.map(carriedWords(item)) })

/** Gives an item other dates, and says what went along. */
export const rescheduled = (h: Household, item: ScheduledItemId, schedule: Schedule, today: Day): Dealing => {
  const now = h.scheduling.items.find((i) => i.id === item)
  if (!now) return goneSince()
  const command = { kind: "changeDates", item, schedule, today } as const
  return Result.match(changeDates(now, command, schedulingFacts(h)), {
    onFailure: ({ message }) => refuse(message),
    onSuccess: ({ carried }) => doing(h, scheduling(command), [`Changed when “${now.name}” is due.`, ...carried.map(carriedWords(now))].join(" "))
  })
}

export const deleteScheduled = (h: Household, items: ReadonlyArray<ScheduledItemId>): Dealing => {
  const there = h.scheduling.items.filter((i) => items.includes(i.id)), [only] = there
  // The forecast has the mortgage's payments with or without it, and what was paid of them would be forgotten.
  const kept = there.find((i) => isOfMortgage(h, i))
  return only === undefined ? goneSince()
    : kept ? refuse(`“${kept.name}” stands for a payment of your mortgage, so it stays for as long as the mortgage does.`)
    : doing(h, scheduling({ kind: "removeItems", items: there.map((i) => i.id) }), there.length === 1 ? `Deleted “${only.name}”.` : `Deleted ${there.length} scheduled items.`)
}

/** What a list of several says of when each runs. */
export const runsWords = ({ schedule }: ScheduledItem): string =>
  isOneTime(schedule) ? Days.mediumDate(placedOn(schedule))
    : schedule.end.kind === "on" ? `${Days.monthYear(schedule.start)} to ${Days.monthYear(schedule.end.day)}` : `from ${Days.monthYear(schedule.start)}`
