import { Result, Schema } from "effect"
import {
  balanceCounts, canMark, entryFor, type ForecastItem, heldFrom, isSamePayment, madeOf, settledBy, usualDay, type Verb, verbOf, type WentThrough, whyNotOn
} from "../contexts/forecast/index.ts"
import { change, type Household, type HouseholdCommand, schedulingFacts } from "../contexts/household/index.ts"
import { accountPostings, findAccount, type RecordedEntry } from "../contexts/ledger/index.ts"
import { canMovePayments, itemOccurrences, moveRange, occurrences } from "../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, type EntryId, type LineId, type Moment, Money, type RowId } from "../shared-kernel/index.ts"
import { householdForecast, outlook } from "./household-forecast.ts"

/*
 * What someone can say of a payment the forecast expects: it went through, not this one, on another day. Each comes to
 * commands for the household, and words for the person.
 */

/** What's new each time and can't be worked out: the time, and ids nothing has yet. */
export interface Fresh {
  readonly now: Moment
  readonly id: () => string
}

export interface Dealt {
  readonly command: HouseholdCommand
  /** What was done, for the banner with its Undo. */
  readonly says: string
}

export class NotDealt extends Schema.TaggedError<NotDealt>()("NotDealt", { message: Schema.String }) {}
export type Dealing = Result.Result<Dealt, NotDealt>

export const refuse = (message: string) => Result.fail(new NotDealt({ message }))
/** A change with what to say of it, or why the household refuses it. */
export const doing = (h: Household, command: HouseholdCommand, says: string | ((after: Household) => string)): Dealing =>
  Result.mapBoth(change(h, command), {
    onFailure: ({ message }) => new NotDealt({ message }), onSuccess: (after): Dealt => ({ command, says: typeof says === "string" ? says : says(after) })
  })
export const together = (commands: ReadonlyArray<HouseholdCommand>): HouseholdCommand => (commands.length === 1 ? commands[0]! : { domain: "together", commands })

// ── What applies ────────────────────────────────────────────────────────────────────────────────────────────────────

/** The days a payment can go on, as someone picking one is shown them. */
export interface Movable {
  readonly planned: Day
  readonly earliest: Day
  readonly latest: Day
  /** The planned day can be gone back to. A card payment's neighbour may have been moved past it. */
  readonly canPutBack: boolean
}

/** What can be done with an expected payment. What's missing doesn't apply to it. */
export interface Choices {
  readonly mark?: Verb
  readonly canSkip: boolean
  readonly move?: Movable
}

/** The mortgage and the cards are paid whatever the schedule says, and one that's late is marked or let go by. */
const canSkip = (item: ForecastItem): boolean => canMark(item) && item.source.kind === "scheduled" && !item.isLate

const movable = (h: Household, item: ForecastItem, today: Day): Movable | undefined => {
  if (item.hasLeft) return undefined
  const facts = schedulingFacts(h)
  if (item.source.kind === "scheduled") {
    const { source } = item
    const of = h.scheduling.items.find((i) => i.id === source.item)
    const range = of && Result.getOrUndefined(moveRange(of, item.nominal, facts))
    return range && { ...range, earliest: Days.latest(range.earliest, today), canPutBack: true }
  }
  const { slot } = item
  if (!slot) return undefined
  const { key } = slot
  if (key.kind === "charge") {
    const of = h.scheduling.items.find((i) => i.id === key.item)
    if (!of || !canMovePayments(of, facts.paidByJob)) return undefined
  }
  return {
    planned: slot.planned, earliest: Days.latest(slot.earliest, today), latest: slot.latest,
    canPutBack: slot.planned >= slot.earliest && slot.planned <= slot.latest
  }
}

export const choicesFor = (h: Household, item: ForecastItem, today: Day): Choices => {
  const move = movable(h, item, today)
  return { ...(canMark(item) ? { mark: verbOf(h.ledger, item) } : {}), canSkip: canSkip(item), ...(move ? { move } : {}) }
}

// ── It went through ─────────────────────────────────────────────────────────────────────────────────────────────────

/** The entry for it in this household, with ids of its own. */
const entryIn = (h: Household, item: ForecastItem, items: ReadonlyArray<ForecastItem>, went: Omit<WentThrough, "held">, { id, now }: Fresh) =>
  entryFor(item, { ...went, held: heldFrom(h.ledger, item, items, went.amount) }, {
    entry: id() as EntryId, left: id() as RowId, arrived: id() as RowId,
    lines: madeOf(item, h.ledger.categories).map(() => id() as LineId), kept: id() as LineId, recordedAt: now
  }, { categories: h.ledger.categories, mortgagePayment: h.mortgage?.paymentRuleID })

const recording = (entry: RecordedEntry, fresh: Fresh): HouseholdCommand => ({
  domain: "ledger",
  command: { kind: "recordEntry", entry, adjustments: accountPostings(entry).map(() => fresh.id() as EntryId) }
})

/** One shown a while ago may have been dealt with elsewhere since, so it's looked for again. */
const stillExpected = (h: Household, shown: ForecastItem, today: Day) => {
  const { items } = outlook(h, today)
  const item = items.find((i) => isSamePayment(i, shown))
  return item && { item, items }
}
const goneSince = () => refuse("That payment isn't expected any more.")

/** Not due yet, so marking it may well be a slip. */
export const isEarly = (item: ForecastItem, today: Day): boolean => !item.isLate && item.day > today

/** Records that a payment went through, for what was expected or for what it came to. Money moves nowhere. */
export const markAsDone = (
  h: Household, shown: ForecastItem, today: Day, fresh: Fresh, really: { readonly amount?: Cents; readonly day?: Day } = {}
): Dealing => {
  const found = stillExpected(h, shown, today)
  if (!found) return goneSince()
  const { item, items } = found
  if (!canMark(item)) return refuse(`${item.name} can't be marked: it's worked out, not paid.`)
  const amount = really.amount ?? Money.cents(Math.abs(item.amount))
  if (amount <= 0) return refuse("The amount should be more than zero.")
  const day = really.day ?? usualDay(item, today)
  if (day > today) return refuse("That's in the future. Pick today or an earlier day.")
  const entry = entryIn(h, item, items, { amount, day, memo: "" }, fresh)
  const name = findAccount(h.ledger, item.account)?.name ?? "its account"
  const signed = item.amount > 0 ? amount : Money.negate(amount)
  return Result.succeed({
    command: recording(entry, fresh),
    says: `Marked ${item.name} as ${verbOf(h.ledger, item)}: ${Money.formatMoney(signed, { sign: true })} ${item.amount > 0 ? "into" : "from"} ${name} ${
      day === today ? "today" : `on ${Days.mediumDate(day)}`}.`
  })
}

/** All of them as expected, in order: two of one item on one date are told apart by what's recorded already. */
export const markAllAsDone = (h: Household, shown: ReadonlyArray<ForecastItem>, today: Day, fresh: Fresh): Dealing => {
  const [only] = shown
  if (only && shown.length === 1) return markAsDone(h, only, today, fresh)
  type SoFar = { readonly h: Household; readonly commands: ReadonlyArray<HouseholdCommand> }
  const all = shown.reduce<Result.Result<SoFar, NotDealt>>((so, item) =>
    Result.flatMap(so, (now) =>
      Result.flatMap(markAsDone(now.h, item, today, fresh), ({ command }) =>
        Result.match(change(now.h, command), {
          onFailure: ({ message }): Result.Result<SoFar, NotDealt> => refuse(message),
          onSuccess: (after) => Result.succeed({ h: after, commands: [...now.commands, command] })
        }))), Result.succeed({ h, commands: [] }))
  return Result.map(all, ({ commands }) => ({ command: { domain: "together", commands }, says: `Marked ${shown.length} items as happened.` }))
}

// ── Not this one ────────────────────────────────────────────────────────────────────────────────────────────────────

export const skipThisOne = (h: Household, shown: ForecastItem, today: Day): Dealing => {
  const item = stillExpected(h, shown, today)?.item
  if (!item) return goneSince()
  if (item.source.kind !== "scheduled" || !canSkip(item)) return refuse(`${item.name} can't be skipped.`)
  return Result.succeed({
    command: { domain: "scheduling", command: { kind: "skipPayment", item: item.source.item, nominal: item.nominal } },
    says: `Skipped ${item.name} on ${Days.mediumDate(item.day)}.`
  })
}

export const dontSkip = ({ name, nominal, source }: ForecastItem): Dealing =>
  source.kind !== "scheduled" ? refuse(`${name} isn't skipped.`) : Result.succeed({
    command: { domain: "scheduling", command: { kind: "putBackPayment", item: source.item, nominal } },
    says: `${name} is expected again.`
  })

// ── On another day ──────────────────────────────────────────────────────────────────────────────────────────────────

const sameMonth = (a: Day, b: Day): boolean => Days.monthYear(a) === Days.monthYear(b)

/** The month whose budget a payment counts in once it's moved, when that's another one. What a card is paid was counted already. */
export const otherBudget = ({ day: was, source }: ForecastItem, to: Day): string | undefined =>
  source.kind === "cardPayment" || sameMonth(was, to) ? undefined : Days.monthName(to)

/** What moving it says. */
const movedWords = (item: ForecastItem, planned: Day, to: Day): string => {
  const what = to === planned
    ? `Put ${item.name} back on ${Days.mediumDate(to)}.`
    : `Moved ${item.name} to ${Days.mediumDate(to)}, from ${Days.mediumDate(planned)}.`
  const month = otherBudget(item, to)
  return month === undefined ? what : `${what} It now counts in ${month}'s budget.`
}

export const moveThisOne = (h: Household, shown: ForecastItem, to: Day, today: Day): Dealing => {
  const item = stillExpected(h, shown, today)?.item
  if (!item) return goneSince()
  const can = movable(h, item, today)
  if (!can) return refuse("Only a bill, payment or set transfer can be moved: a pay, a transfer worked out on its day and a spending estimate can't.")
  if (to === item.day && !item.isLate) return refuse(`${item.name} is on that day already.`)
  const says = movedWords(item, can.planned, to)
  if (item.source.kind === "cardPayment" && item.slot) {
    const why = whyNotOn(item.slot, to, today)
    return why === undefined
      ? Result.succeed({
        says,
        command: {
          domain: "ledger",
          command: { kind: "moveCardPayment", card: item.source.card, payment: item.slot.key, to: to === can.planned ? undefined : to, today }
        }
      })
      : refuse(why)
  }
  if (item.source.kind !== "scheduled") return refuse(`${item.name} can't be moved.`)
  const command: HouseholdCommand = {
    domain: "scheduling", command: { kind: "movePayment", item: item.source.item, nominal: item.nominal, to, today }
  }
  return Result.match(change(h, command), {
    onFailure: ({ message }): Dealing => refuse(message),
    onSuccess: () => Result.succeed({ command, says })
  })
}

// ── By itself ───────────────────────────────────────────────────────────────────────────────────────────────────────

/** The note on what the app recorded by itself. */
export const recordedByItself = "Recorded automatically"

interface Run {
  readonly h: Household
  readonly commands: ReadonlyArray<HouseholdCommand>
  readonly recorded: ReadonlyArray<ForecastItem>
}

/** The side a transfer arrives on can be in an account whose balance is from a later day, which has it already. */
const withoutArrivalsCounted = (h: Household, entry: RecordedEntry): RecordedEntry => ({
  ...entry,
  postings: entry.postings.map((p, i) => {
    if (i === 0 || p.to !== "account") return p
    const { recordedAt: _, ...posting } = p
    return (findAccount(h.ledger, p.account)?.known.day ?? -Infinity) > entry.day ? posting : p
  })
})

const asEstimated = (entry: RecordedEntry): RecordedEntry => ({ ...entry, postings: entry.postings.map((p) => (p.to === "account" ? { ...p, isEstimated: true } : p)) })

/** Records what's due on one day, from the household as it was that day. */
const recordDay = (fresh: Fresh) => (run: Run, day: Day): Run => {
  const { items } = householdForecast(run.h, day, { through: day })
  const facts = schedulingFacts(run.h)
  // Payments due on one date are recorded together, so what's been recorded is what was before this day's.
  const scheduled = new Map(run.h.scheduling.items.map((i) => [i.id, i]))
  const due = items.flatMap((item) => {
    // The mortgage's regular payment is in the forecast from its terms, and the item that stands for it says this of it.
    const stands = settledBy(item, run.h.mortgage?.paymentRuleID)
    if (!stands || item.hasLeft) return []
    const of = scheduled.get(stands.item)
    const from = of?.recordsItselfFrom
    if (!of?.isActive || from === undefined || of.recordedByApp?.includes(item.nominal)) return []
    if (item.nominal < from && (item.isLate || item.day < from)) return []
    // A transfer worked out on its day is in the forecast without a look at what's recorded, or at the balance.
    const isIn = of.sizing !== undefined &&
      (facts.matches(of.id, item.nominal) > 0 || balanceCounts(findAccount(run.h.ledger, item.account), item.day))
    return isIn ? [] : [{ item, id: of.id }]
  })
  if (due.length === 0) return run
  return due.reduce<Run>((so, { id, item }) => {
    const amount = Money.cents(Math.abs(item.amount))
    const went = { amount, day: usualDay(item, day), memo: recordedByItself }
    const entry = asEstimated(withoutArrivalsCounted(so.h, entryIn(so.h, item, items, went, fresh)))
    const command: HouseholdCommand = {
      domain: "together",
      commands: [
        recording(entry, fresh),
        { domain: "scheduling", command: { kind: "noteRecorded", payments: [{ item: id, nominal: item.nominal }], through: day } }
      ]
    }
    return Result.match(change(so.h, command), {
      onFailure: () => so,
      onSuccess: (h) => ({ h, commands: [...so.commands, command], recorded: [...so.recorded, item] })
    })
  }, run)
}

/**
 * Records what's due of the items set to record themselves, as if the app had been opened every day since it last was.
 * Nothing from before then is gone back for, nor from while an item was paused. Undefined when there's nothing to do.
 */
export const recordWhatsDue = (h: Household, today: Day, fresh: Fresh): Dealt & { readonly recorded: number } | undefined => {
  const last = h.scheduling.recordedThrough
  const itself = h.scheduling.items.filter((i) => i.recordsItselfFrom !== undefined)
  if (itself.length === 0) return undefined
  const { calendar } = schedulingFacts(h)
  // The day after it still has the late ones from the days before. After that, only a day something's due can have any.
  const next = last === undefined || last >= today ? today : Days.addDays(last, 1)
  // The mortgage's payments go by its own terms, whatever the item that stands for one says.
  const ownTerms = new Map(h.mortgage && [
    ...h.mortgage.extras.map((plan) => [plan.id, plan.schedule] as const),
    [h.mortgage.paymentRuleID, h.mortgage.paymentSchedule] as const
  ])
  const dueDays = (i: (typeof itself)[number]): ReadonlyArray<Day> => {
    const terms = ownTerms.get(i.id)
    return (terms ? occurrences(terms, next, today, calendar) : itemOccurrences(i, next, today, calendar)).map((o) => o.actual)
  }
  const days = new Set([next, ...itself.filter((i) => i.isActive).flatMap(dueDays), today])
  const { commands, recorded } = [...days].toSorted((a, b) => a - b).reduce(recordDay(fresh), { h, commands: [], recorded: [] })
  if (recorded.length === 0 && last !== undefined && last >= today) return undefined
  return {
    recorded: recorded.length,
    command: {
      domain: "together",
      commands: [...commands, { domain: "scheduling", command: { kind: "noteRecorded", payments: [], through: today } }]
    },
    says: recordedWords(recorded)
  }
}

/** "Recorded automatically: Rent −$1,500.00, Gym −$45.00, Internet −$90.00 and 2 more." */
const recordedWords = (items: ReadonlyArray<ForecastItem>): string => {
  const named = items.slice(0, 3).map((i) => `${i.name} ${Money.formatMoney(i.amount, { sign: true })}`)
  return `Recorded automatically: ${named.join(", ")}${items.length > 3 ? ` and ${items.length - 3} more` : ""}.`
}
