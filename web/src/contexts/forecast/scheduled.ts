import { type AccountId, type CategoryId, type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import type { Account, RegisterRow } from "../ledger/index.ts"
import { extraPaid, extraRow, type Mortgage, type MortgageSplit, paymentOn, type PayoffSchedule, regularPaid, type RegularPaymentMade } from "../mortgage/index.ts"
import {
  type ItemOccurrence, itemOccurrences, occurrenceKey, occurrences, type ScheduledItem, scheduledAmount, type Settlements
} from "../scheduling/index.ts"
import type { ForecastItem, Source } from "./item.ts"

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
  /** What's recorded in the accounts. */
  readonly rows: ReadonlyArray<RegisterRow>
}

/** Whether an account's known balance already has what happens on a day in it: it's as of the end of its own. */
export const balanceCounts = (account: Account | undefined, day: Day): boolean =>
  account !== undefined && day <= account.known.day

/** Whether a row that could be this payment is recorded without saying which it is. It's taken to be it, not counted twice. */
export const isRecordedLoose = (rows: ReadonlyArray<RegisterRow>, account: AccountId, amount: Cents, day: Day): boolean =>
  rows.some((r) => r.account === account && r.amount === amount && r.posting.settles === undefined && Math.abs(r.day - day) <= lateFor)

const firstDay = (c: ScheduledContext): Day => c.from ?? Days.addDays(c.today, -lateFor)

/**
 * Where a payment is looked for from. One that left an account reaches the other on its day, however long ago that is,
 * unless the other's own balance is from later.
 */
const firstArrival = (c: ScheduledContext, to: AccountId | undefined): Day => {
  const receiver = to === undefined ? undefined : c.accounts.get(to)
  return c.from === undefined && receiver ? Days.earliest(firstDay(c), Days.addDays(receiver.known.day, 1)) : firstDay(c)
}

type Outcome = { readonly to: keyof Scheduled; readonly item: ForecastItem }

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
  moved: o.planned === undefined ? undefined : { planned: o.planned, to: o.actual }
})

/**
 * The other side of a transfer that the balance of the account it left already has. It lands on its own day, or today when
 * that has gone by, unless the receiving account's balance has it too or shows it as a row.
 */
const arrival = (c: ScheduledContext, o: ItemOccurrence, e: Expected): Outcome | undefined => {
  const receiver = e.to === undefined ? undefined : c.accounts.get(e.to)
  if (!receiver || receiver.kind === "mortgage" || e.isEstimate) return undefined
  if (!balanceCounts(c.accounts.get(e.account), o.actual) || balanceCounts(receiver, o.actual)) return undefined
  if (c.settled.isMatched(e.key, o) || c.settled.isSkipped(e.key, o)) return undefined
  if (isRecordedLoose(c.rows, receiver.id, Money.negate(e.amount), o.actual)) return undefined
  return { to: "items", item: itemFor(o, e, { day: Days.latest(o.actual, c.today), isLate: false, hasLeft: true }) }
}

/** What each payment of an item comes to, when something else than the item's own amount says so. */
export interface WorkedOut {
  readonly amount: Cents
  /** Said in place of the item's own detail. */
  readonly detail?: string
}
/** A place for pay worked out from a job, and for bills that came. Undefined leaves the item's own amount. */
export type SizeOf = (item: ScheduledItem, nominal: Day) => WorkedOut | undefined

const flowOf = ({ flow }: ScheduledItem, size: Cents): Pick<Expected, "account" | "amount" | "to" | "isTransfer"> =>
  flow.kind === "income"
    ? { account: flow.account, amount: size }
    : flow.kind === "expense"
    ? { account: flow.account, amount: Money.negate(size) }
    : { account: flow.from, amount: Money.negate(size), to: flow.to, isTransfer: true }

/** Every active item's payments. A transfer worked out on its day isn't here: the day itself says what it moves. */
const ofItems = (
  c: ScheduledContext, items: ReadonlyArray<ScheduledItem>, inflation: number, sizeOf: SizeOf
): ReadonlyArray<Outcome | undefined> =>
  items.filter((i) => i.isActive && i.sizing === undefined).flatMap((item) =>
    itemOccurrences(item, firstArrival(c, item.flow.kind === "transfer" ? item.flow.to : undefined), c.through, c.calendar).flatMap((o) => {
      const own = sizeOf(item, o.nominal)
      const size = own?.amount ?? scheduledAmount(item, o.nominal, inflation)
      if (size === 0) return []
      const expected: Expected = {
        source: { kind: "scheduled", item: item.id },
        key: item.id,
        name: item.name,
        detail: own?.detail ?? item.detail,
        category: item.category,
        // What something else worked out is no guess at everyday spending.
        isEstimate: item.isEstimate && own === undefined,
        ...flowOf(item, size)
      }
      return [outcome(c, o, expected), arrival(c, o, expected)]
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
  const from = firstDay(c)
  const regular = occurrences(terms.paymentSchedule, from, c.through, c.calendar).map((o) => {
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
    occurrences(plan.schedule, from, c.through, c.calendar).map((o) => {
      const amount = extraPaid(plan, schedule, o)
      // Only one that pays the mortgage off settles interest.
      const row = o.actual === schedule.payoffDay ? extraRow(plan, schedule, o) : undefined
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
  const all = [...ofItems(c, items, inflation, sizeOf), ...(mortgage ? ofMortgage(c, mortgage) : [])]
  const kept = (to: keyof Scheduled): ReadonlyArray<ForecastItem> =>
    all.flatMap((x) => (x?.to === to ? [x.item] : []))
  return { items: kept("items"), skipped: kept("skipped"), inBalance: kept("inBalance") }
}
