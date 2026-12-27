import { type AccountId, type CategoryId, type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import type { Account, RegisterRow } from "../ledger/index.ts"
import { extraPaid, extraRow, type Mortgage, type MortgageSplit, paymentOn, type PayoffSchedule, regularPaid, type RegularPaymentMade } from "../mortgage/index.ts"
import {
  type ItemOccurrence, itemOccurrences, occurrenceKey, occurrences, type PaymentOn, type ScheduledItem, scheduledAmount, type Settlements
} from "../scheduling/index.ts"
import type { Charge, ForecastItem, Source } from "./item.ts"
import { net, take } from "./money-out.ts"

/** How long after its day a payment that hasn't been seen is still expected: a statement can lag. */
export const lateFor = 6

/** What the scheduled part of a forecast comes to. */
export interface Scheduled {
  /** Still to come. */
  readonly items: ReadonlyArray<ForecastItem>
  /** Left out by hand. Listed, so they can be put back. */
  readonly skipped: ReadonlyArray<ForecastItem>
  /** Already in an account's balance, on their own days. They move nothing. */
  readonly inBalance: ReadonlyArray<ForecastItem>
}

export interface ScheduledContext {
  readonly today: Day
  /** Where payments are looked for from. Missing: as far back as a late one is still expected. */
  readonly from?: Day
  readonly through: Day
  readonly calendar: BusinessCalendar
  readonly accounts: ReadonlyMap<AccountId, Account>
  readonly settled: Settlements
  /** Selling the home ends some items from its day on, and the mortgage. */
  readonly ends?: { readonly from: Day; readonly items: ReadonlySet<ScheduledItemId> } | undefined
  /** What's recorded in the accounts. */
  readonly rows: ReadonlyArray<RegisterRow>
}

/** Whether an account's known balance already has what happens on a day in it: it's as of the end of its own. */
export const balanceCounts = (account: Account | undefined, day: Day): boolean =>
  account !== undefined && day <= account.known.day

/** What a payment does to one account on its own day. */
export interface Move {
  readonly account: AccountId
  readonly amount: Cents
  readonly day: Day
}

/**
 * The payments that no row shows, going by rows that don't say which payment they are. A row that could be one is taken to
 * be it, not counted twice, and is only ever one: the earliest payment takes the earliest row.
 */
export const unrecorded = <A>(rows: ReadonlyArray<RegisterRow>, payments: ReadonlyArray<A>, moveOf: (payment: A) => Move): ReadonlyArray<A> => {
  const inOrder = payments.map((payment) => ({ payment, move: moveOf(payment) })).toSorted((a, b) => a.move.day - b.move.day)
  const loose = rows.filter((r) => r.posting.settles === undefined).toSorted((a, b) => a.day - b.day)
  const { missing } = inOrder.reduce<{ readonly left: ReadonlyArray<RegisterRow>; readonly missing: ReadonlySet<A> }>((so, { move, payment }) => {
    const at = so.left.findIndex((r) =>
      r.account === move.account && r.amount === move.amount && Math.abs(r.day - move.day) <= lateFor)
    return at < 0
      ? { ...so, missing: new Set([...so.missing, payment]) }
      : { ...so, left: so.left.toSpliced(at, 1) }
  }, { left: loose, missing: new Set() })
  return payments.filter((p) => missing.has(p))
}

const firstDay = (c: ScheduledContext): Day => c.from ?? Days.addDays(c.today, -lateFor)

/**
 * Where an item's payments are looked for from. One that left an account reaches the other however long ago that is,
 * unless the other's own balance is from later. One that a row stands for can have left long after it was due.
 */
const firstArrival = (c: ScheduledContext, { flow, id }: ScheduledItem): Day => {
  const receiver = flow.kind === "transfer" && flow.to !== undefined ? c.accounts.get(flow.to) : undefined
  if (c.from !== undefined || !receiver) return firstDay(c)
  const dues = c.rows.flatMap(({ day, posting: { settles } }) =>
    settles?.item === id && settles.nominal !== undefined && day > receiver.known.day ? [settles.nominal] : [])
  return dues.reduce((first, due) => Days.earliest(first, Days.addDays(due, -lateFor)),
    Days.earliest(firstDay(c), Days.addDays(receiver.known.day, 1)))
}

interface Outcome {
  readonly to: keyof Scheduled
  readonly item: ForecastItem
  /** What the receiving account gets, for the other side of a transfer: a row there may show it already. */
  readonly arrives?: Move
}

interface Expected {
  readonly source: Source
  /** What a match or a skip names: the item, the mortgage's payment, or an extra-payment plan. */
  readonly key: ScheduledItemId
  readonly name: string
  readonly detail: string
  readonly account: AccountId
  readonly amount: Cents
  readonly to?: AccountId | undefined
  readonly category?: CategoryId | undefined
  readonly isEstimate?: boolean
  readonly isTransfer?: boolean
  readonly split?: MortgageSplit | undefined
  readonly charges?: ReadonlyArray<Charge> | undefined
}

/**
 * What becomes of one scheduled payment, by one order of tests. A late one is taken to go through today, unless it's an
 * estimate: that one just didn't happen.
 */
const outcome = (c: ScheduledContext, o: ItemOccurrence, e: Expected): Outcome | undefined => {
  if (o.actual < firstDay(c)) return undefined
  if (c.settled.isMatched(e.key, o)) return undefined
  const isEstimate = e.isEstimate ?? false
  const isLate = o.actual < c.today
  const isSkipped = c.settled.isSkipped(e.key, o)
  if (isLate && (isEstimate || isSkipped)) return undefined
  const isCounted = balanceCounts(c.accounts.get(e.account), o.actual)
  if (isCounted && (isSkipped || o.actual > c.today)) return undefined
  return {
    to: isCounted ? "inBalance" : isSkipped ? "skipped" : "items",
    item: itemFor(o, e, { day: isLate && !isCounted ? c.today : o.actual, isLate: isLate && !isCounted })
  }
}

const itemFor = (o: ItemOccurrence, { key, ...said }: Expected, on: Pick<ForecastItem, "day" | "isLate" | "hasLeft">): ForecastItem => ({
  ...said,
  ...on,
  id: `${key}|${occurrenceKey(o)}`,
  nominal: o.nominal,
  isEstimate: said.isEstimate ?? false,
  isTransfer: said.isTransfer ?? false,
  movedReason: o.movedReason,
  lateSince: on.isLate ? o.actual : undefined,
  moved: o.planned === undefined ? undefined : { planned: o.planned, to: o.actual }
})

/**
 * What's known to have left for a transfer: the row that stands for it, or with none, what was scheduled when the
 * account's balance is from then or later. Undefined when it hasn't left, or when its arrival is
 * recorded too.
 */
const departure = (
  c: ScheduledContext, o: ItemOccurrence, e: Expected, sender: Account, receiver: Account
): Pick<Move, "amount" | "day"> | undefined => {
  if (!c.settled.isMatched(e.key, o)) {
    return !c.settled.isSkipped(e.key, o) && balanceCounts(sender, o.actual) ? { amount: Money.negate(e.amount), day: o.actual } : undefined
  }
  const standIn = c.rows
    .filter((r) => r.posting.settles?.item === e.key && r.posting.settles.nominal === o.nominal)
    .toSorted((a, b) => a.day - b.day)
  const isWhole = (r: RegisterRow): boolean => c.rows.some((other) => other.entry === r.entry && other.row !== r.row)
  const left = standIn.filter((r) => r.account === sender.id && r.amount < 0)
  const row = left[o.turn - 1]
  if (!row || isWhole(row)) return undefined
  // An entry of its own can show it arriving: the first that left goes with the first that came.
  const arrived = standIn.filter((r) => r.account === receiver.id && r.amount > 0 && !isWhole(r))
  return left.filter((r) => !isWhole(r)).indexOf(row) < arrived.length ? undefined : { amount: Money.negate(row.amount), day: row.day }
}

/**
 * The other side of a transfer that has left one account and that the other doesn't show. It lands on its own day, or
 * today when that has gone by, unless the receiving account's balance has it too. A row there that shows it is looked for
 * once all are known.
 */
const arrival = (c: ScheduledContext, o: ItemOccurrence, e: Expected): Outcome | undefined => {
  const sender = c.accounts.get(e.account), receiver = e.to === undefined ? undefined : c.accounts.get(e.to)
  if (!sender || !receiver || receiver.kind === "mortgage") return undefined
  // An estimate only left if a row says so.
  if (e.isEstimate && !c.settled.isMatched(e.key, o)) return undefined
  const left = departure(c, o, e, sender, receiver)
  if (!left || balanceCounts(receiver, left.day)) return undefined
  // What left is known, so it was there: only the tax a bank keeps from it doesn't arrive.
  const arrives = net(take(left.amount, sender, receiver, left.amount))
  if (arrives === 0) return undefined
  return {
    to: "items",
    item: itemFor(o, { ...e, amount: Money.negate(arrives), isEstimate: false }, { day: Days.latest(left.day, c.today), isLate: false, hasLeft: true }),
    arrives: { account: receiver.id, amount: arrives, day: left.day }
  }
}

/** What each payment of an item comes to, when something else than the item's own amount says so. */
export interface WorkedOut {
  readonly amount: Cents
  /** Said in place of the item's own detail. */
  readonly detail?: string
  /** What makes it up. */
  readonly charges?: ReadonlyArray<Charge>
  /** What goes into another account with it. */
  readonly alongside?: { readonly name: string; readonly detail: string; readonly account: AccountId; readonly amount: Cents }
}
/** A place for pay worked out from a job, and for bills that came. Undefined leaves the item's own amount. */
export type SizeOf = (item: ScheduledItem, payment: PaymentOn) => WorkedOut | undefined

const flowOf = ({ flow }: ScheduledItem, size: Cents): Pick<Expected, "account" | "amount" | "to" | "isTransfer"> =>
  flow.kind === "income"
    ? { account: flow.account, amount: size }
    : flow.kind === "expense"
    ? { account: flow.account, amount: Money.negate(size) }
    : { account: flow.from, amount: Money.negate(size), to: flow.to, isTransfer: true }

/** What goes into another account with a payment: only while that one is still to come, and unless the account's balance has it. */
const alongside = (c: ScheduledContext, o: ItemOccurrence, item: ScheduledItemId, of: WorkedOut["alongside"]): Outcome | undefined => {
  const into = of && c.accounts.get(of.account)
  if (!of || !into || of.amount <= 0 || o.actual < c.today || balanceCounts(into, o.actual) || c.settled.isMatched(item, o) || c.settled.isSkipped(item, o)) return undefined
  return { to: "items", item: { ...itemFor(o, { ...of, source: { kind: "alongside", item }, key: item }, { day: o.actual, isLate: false }), id: `alongside|${item}|${occurrenceKey(o)}` } }
}

export const hasEnded = ({ ends }: Pick<ScheduledContext, "ends">, item: ScheduledItemId, day: Day): boolean =>
  ends !== undefined && day >= ends.from && ends.items.has(item)

/** Every active item's payments. A transfer worked out on its day isn't here: the day itself says what it moves. */
const ofItems = (
  c: ScheduledContext, items: ReadonlyArray<ScheduledItem>, inflation: number, sizeOf: SizeOf
): ReadonlyArray<Outcome | undefined> =>
  items.filter((i) => i.isActive && i.sizing === undefined).flatMap((item) =>
    itemOccurrences(item, firstArrival(c, item), c.through, c.calendar).filter((o) => !hasEnded(c, item.id, o.actual)).flatMap((o) => {
      const own = sizeOf(item, o)
      const size = own?.amount ?? scheduledAmount(item, o.nominal, inflation)
      // A row that stands for it says what really left.
      const beside = alongside(c, o, item.id, own?.alongside)
      if (size === 0 && !c.settled.isMatched(item.id, o)) return [beside]
      const expected: Expected = {
        source: { kind: "scheduled", item: item.id },
        key: item.id,
        name: item.name,
        detail: own?.detail ?? item.detail,
        category: item.category,
        charges: own?.charges,
        // What something else worked out is no guess at everyday spending.
        isEstimate: item.isEstimate && own === undefined,
        ...flowOf(item, size)
      }
      return [outcome(c, o, expected), arrival(c, o, expected), beside]
    }))

export interface MortgageInForecast {
  readonly terms: Mortgage
  readonly schedule: PayoffSchedule
  readonly split: (payment: RegularPaymentMade) => MortgageSplit | undefined
  readonly category?: CategoryId | undefined
  readonly extraCategory?: CategoryId | undefined
}

/**
 * The mortgage's payments until it's paid off, and its extra ones. The property tax that was part of each payment goes on
 * by itself afterwards.
 */
const ofMortgage = (c: ScheduledContext, m: MortgageInForecast): ReadonlyArray<Outcome | undefined> => {
  const { schedule, terms } = m
  const from = firstDay(c), isOwed = (o: { readonly actual: Day }): boolean => c.ends === undefined || o.actual < c.ends.from
  const regular = occurrences(terms.paymentSchedule, from, c.through, c.calendar).filter(isOwed).map((o) => {
    const amount = regularPaid(terms, schedule, o)
    const shared = { source: { kind: "mortgagePayment" }, key: terms.paymentRuleID, account: terms.payFromAccountID, category: m.category } as const
    if (amount === undefined) {
      const tax = paymentOn(terms, o.actual)?.taxPortion ?? Money.zero
      return tax > 0
        ? outcome(c, o, { ...shared, name: "Property tax", detail: "Mortgage paid off", amount: Money.negate(tax) })
        : undefined
    }
    return outcome(c, o, {
      ...shared,
      name: "Mortgage payment",
      detail: o.actual === schedule.payoffDay ? "Final payment, includes property tax" : "Includes property tax",
      amount: Money.negate(amount),
      to: terms.accountID,
      isTransfer: true,
      split: m.split({ nominal: o.nominal, turn: o.turn, amount })
    })
  })
  const extra = terms.extras.filter((p) => p.enabled).flatMap((plan) =>
    occurrences(plan.schedule, from, c.through, c.calendar).filter(isOwed).map((o) => {
      const amount = extraPaid(plan, schedule, o)
      // One that covers all that's owed settles the interest first, even when a little of that is left.
      const row = extraRow(plan, schedule, o)
      return amount === undefined ? undefined : outcome(c, o, {
        source: { kind: "mortgageExtra", plan: plan.id },
        key: plan.id,
        name: "Extra mortgage payment",
        detail: plan.name,
        account: terms.payFromAccountID,
        amount: Money.negate(amount),
        to: terms.accountID,
        category: m.extraCategory,
        isTransfer: true,
        split: row && row.interest > 0 ? { interest: row.interest, principal: row.principal, tax: row.tax } : undefined
      })
    }))
  return [...regular, ...extra]
}

export const scheduled = (
  c: ScheduledContext,
  { inflation, items, mortgage, sizeOf = () => undefined }: {
    readonly items: ReadonlyArray<ScheduledItem>
    readonly inflation: number
    readonly mortgage?: MortgageInForecast | undefined
    readonly sizeOf?: SizeOf | undefined
  }
): Scheduled => {
  const found = [...ofItems(c, items, inflation, sizeOf), ...(mortgage ? ofMortgage(c, mortgage) : [])].filter((x) => x !== undefined)
  const arrivals = found.flatMap((x) => (x.arrives ? [{ outcome: x, move: x.arrives }] : []))
  const landing = new Set(unrecorded(c.rows, arrivals, (a) => a.move).map((a) => a.outcome))
  const kept = (to: keyof Scheduled): ReadonlyArray<ForecastItem> =>
    found.flatMap((x) => (x.to === to && (!x.arrives || landing.has(x)) ? [x.item] : []))
  return { items: kept("items"), skipped: kept("skipped"), inBalance: kept("inBalance") }
}
