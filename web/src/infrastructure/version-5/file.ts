import { Match, Schema, SchemaTransformation } from "effect"
import {
  AccountId, CatalogueItemId, CategoryId, Cents, Day, LineId, Moment, Owner, PartId, ReceiptId, RowId, ScheduledItemId
} from "../../shared-kernel/index.ts"
import { AssistantActivity } from "../../contexts/assistance/index.ts"
import { Bill, BillTemplate } from "../../contexts/billing/index.ts"
import { AdjustmentTarget, budgetBook } from "../../contexts/budgeting/index.ts"
import { CalendarKind, Province } from "../../contexts/calendar/index.ts"
import { CsvLayout, ImportRecord, PayeeRule } from "../../contexts/importing/index.ts"
import { WealthsimpleLink } from "../../contexts/investments/index.ts"
import { AccountKind, CardHabit, CategoryRole, RateScenario, Registration } from "../../contexts/ledger/index.ts"
import { mortgage } from "../../contexts/mortgage/index.ts"
import { Job } from "../../contexts/payroll/index.ts"
import { CatalogueItem, StoredReceipt } from "../../contexts/purchases/index.ts"
import { RetirementPlan } from "../../contexts/retirement/index.ts"
import { Amount, AmountStep, Ends, MonthDay, PaymentMove, Recurrence, Rise, Season, Shift } from "../../contexts/scheduling/index.ts"

/*
 * The shape of a version 5 file: what the Mac and Android apps write. Nothing past this folder knows it.
 * Its choices are objects with one key, the choice's name, with unnamed values inside as `_0` and `_1`.
 */

const opt = Schema.optionalKey
const Nothing = Schema.Struct({})
const { Struct, Union } = Schema

const MonthDay5 = Union([
  Struct({ day: Struct({ _0: Schema.Int }) }),
  Struct({ last: Nothing }),
  Struct({ lastBusinessDay: Nothing })
]).pipe(
  Schema.decodeTo(
    Schema.toType(MonthDay),
    SchemaTransformation.transform({
      decode: (w): MonthDay => "day" in w ? { kind: "day", day: w.day._0 } : "last" in w ? { kind: "last" } : { kind: "lastBusinessDay" },
      encode: (d: MonthDay) =>
        d.kind === "day" ? { day: { _0: d.day } } : d.kind === "last" ? { last: {} } : { lastBusinessDay: {} }
    })
  )
)

const Recurrence5 = Union([
  Struct({ once: Struct({ _0: Day }) }),
  Struct({ dates: Struct({ _0: Schema.Array(Day) }) }),
  Struct({ monthly: Struct({ _0: MonthDay5 }) }),
  Struct({ twiceMonthly: Struct({ _0: MonthDay5, _1: MonthDay5 }) }),
  Struct({ weekly: Struct({ weeks: Schema.Int, anchor: Day }) }),
  Struct({ yearly: Struct({ month: Schema.Int, _1: MonthDay5 }) }),
  Struct({ everyMonths: Struct({ months: Schema.Int, anchor: Day }) })
]).pipe(
  Schema.decodeTo(
    Schema.toType(Recurrence),
    SchemaTransformation.transform({
      decode: (w): Recurrence => {
        if ("once" in w) return { kind: "once", on: w.once._0 }
        if ("dates" in w) return { kind: "dates", on: w.dates._0 }
        if ("monthly" in w) return { kind: "monthly", on: w.monthly._0 }
        if ("twiceMonthly" in w) return { kind: "twiceMonthly", first: w.twiceMonthly._0, second: w.twiceMonthly._1 }
        // The Mac app takes anything under one as one.
        if ("weekly" in w) return { kind: "weekly", weeks: Math.max(1, w.weekly.weeks), anchor: w.weekly.anchor }
        if ("yearly" in w) return { kind: "yearly", month: w.yearly.month, on: w.yearly._1 }
        return { kind: "everyMonths", months: Math.max(1, w.everyMonths.months), anchor: w.everyMonths.anchor }
      },
      encode: (r: Recurrence) =>
        Match.value(r).pipe(
          Match.discriminatorsExhaustive("kind")({
            once: (x) => ({ once: { _0: x.on } }),
            dates: (x) => ({ dates: { _0: x.on } }),
            monthly: (x) => ({ monthly: { _0: x.on } }),
            twiceMonthly: (x) => ({ twiceMonthly: { _0: x.first, _1: x.second } }),
            weekly: (x) => ({ weekly: { weeks: x.weeks, anchor: x.anchor } }),
            yearly: (x) => ({ yearly: { month: x.month, _1: x.on } }),
            everyMonths: (x) => ({ everyMonths: { months: x.months, anchor: x.anchor } })
          })
        )
    })
  )
)

const Ends5 = Union([
  Struct({ never: Nothing }),
  Struct({ on: Struct({ _0: Day }) }),
  Struct({ after: Struct({ count: Schema.Int }) })
]).pipe(
  Schema.decodeTo(
    Schema.toType(Ends),
    SchemaTransformation.transform({
      decode: (w): Ends =>
        "never" in w ? { kind: "never" } : "on" in w ? { kind: "on", day: w.on._0 } : { kind: "after", count: w.after.count },
      encode: (e: Ends) =>
        e.kind === "never" ? { never: {} } : e.kind === "on" ? { on: { _0: e.day } } : { after: { count: e.count } }
    })
  )
)

export const Schedule5 = Struct({ recurrence: Recurrence5, shift: Shift, calendar: CalendarKind, start: Day, end: Ends5 })

const Amount5 = Union([
  Struct({ fixed: Struct({ _0: Cents }) }),
  Struct({ seasonal: Struct({ _0: Schema.Array(Season) }) }),
  Struct({ steps: Struct({ _0: Schema.Array(AmountStep) }) })
]).pipe(
  Schema.decodeTo(
    Schema.toType(Amount),
    SchemaTransformation.transform({
      decode: (w): Amount =>
        "fixed" in w
          ? { kind: "fixed", amount: w.fixed._0 }
          : "seasonal" in w
          ? { kind: "seasonal", seasons: w.seasonal._0 }
          : { kind: "steps", steps: w.steps._0 },
      encode: (a: Amount) =>
        a.kind === "fixed"
          ? { fixed: { _0: a.amount } }
          : a.kind === "seasonal"
          ? { seasonal: { _0: a.seasons } }
          : { steps: { _0: a.steps } }
    })
  )
)

const CardHabit5 = Union([
  Struct({ payAsYouGo: Struct({ lagDays: Schema.Int }) }),
  Struct({ statementInFull: Struct({ statementDay: Schema.Int, dueDay: Schema.Int }) })
]).pipe(
  Schema.decodeTo(
    Schema.toType(CardHabit),
    SchemaTransformation.transform({
      decode: (w): CardHabit =>
        "payAsYouGo" in w
          ? { kind: "payAsYouGo", lagDays: w.payAsYouGo.lagDays }
          : { kind: "statementInFull", ...w.statementInFull },
      encode: (h: CardHabit) =>
        h.kind === "payAsYouGo"
          ? { payAsYouGo: { lagDays: h.lagDays } }
          : { statementInFull: { statementDay: h.statementDay, dueDay: h.dueDay } }
    })
  )
)

const AdjustmentTarget5 = Union([
  Struct({ plan: Struct({ _0: CategoryId }) }),
  Struct({ pot: Struct({ _0: CategoryId }) }),
  Struct({ room: Nothing })
]).pipe(
  Schema.decodeTo(
    Schema.toType(AdjustmentTarget),
    SchemaTransformation.transform({
      decode: (w): AdjustmentTarget =>
        "plan" in w
          ? { kind: "plan", category: w.plan._0 }
          : "pot" in w
          ? { kind: "pot", category: w.pot._0 }
          : { kind: "room" },
      encode: (t: AdjustmentTarget) =>
        t.kind === "plan" ? { plan: { _0: t.category } } : t.kind === "pot" ? { pot: { _0: t.category } } : { room: {} }
    })
  )
)

export const Account5 = Struct({
  id: AccountId,
  name: Schema.String,
  kind: AccountKind,
  balance: Cents,
  balanceDate: Day,
  balanceSetAt: opt(Moment),
  lowBalanceAlert: opt(Cents),
  includeInCash: Schema.Boolean,
  cardHabit: opt(CardHabit5),
  paidFrom: opt(AccountId),
  /** An entry with neither key, or with both, is ignored. */
  movedCardPayments: opt(
    Schema.Array(Struct({ to: Day, statement: opt(Day), rule: opt(ScheduledItemId), charge: opt(Day) }))
  ),
  importKey: opt(Schema.String),
  cardNumbers: opt(Schema.Array(Schema.String)),
  csvMapping: opt(CsvLayout),
  interestRate: opt(Schema.Finite),
  interestRateLow: opt(Schema.Finite),
  interestRateHigh: opt(Schema.Finite),
  registration: opt(Registration),
  owner: opt(Owner),
  wealthsimpleID: opt(Schema.String),
  waitingForBalance: opt(Schema.Boolean),
  downloadPage: opt(Schema.String)
})
export type Account5 = typeof Account5.Type

export const Line5 = Struct({
  id: LineId,
  name: Schema.String,
  /** Positive in its transaction's direction. */
  amount: Cents,
  categoryID: opt(CategoryId),
  quantity: opt(Schema.Finite),
  unit: opt(Schema.String),
  billLineID: opt(PartId),
  itemID: opt(CatalogueItemId)
})
export type Line5 = typeof Line5.Type

export const Transaction5 = Struct({
  id: RowId,
  accountID: AccountId,
  date: Day,
  payee: Schema.String,
  /** Positive in, negative out. */
  amount: Cents,
  categoryID: opt(CategoryId),
  isTransfer: Schema.Boolean,
  ruleID: opt(ScheduledItemId),
  fulfills: opt(Day),
  memo: Schema.String,
  bankBalance: opt(Cents),
  foreignAmount: opt(Schema.String),
  needsReview: Schema.Boolean,
  awaitingReview: opt(Schema.Boolean),
  importHash: opt(Schema.String),
  bankDescription: opt(Schema.String),
  recordedAt: opt(Moment),
  /** The other side of a typed-in transfer. */
  pairID: opt(RowId),
  lines: opt(Schema.Array(Line5)),
  receiptID: opt(ReceiptId)
})
export type Transaction5 = typeof Transaction5.Type

const ByMonth = Schema.Record(Schema.String, Cents)

export const Category5 = Struct({
  id: CategoryId,
  name: Schema.String,
  group: Schema.String,
  parentID: opt(CategoryId),
  monthlyBudget: Cents,
  isIncome: Schema.Boolean,
  isIrregular: Schema.Boolean,
  colorKey: Schema.String,
  archived: opt(Schema.Boolean),
  role: opt(CategoryRole),
  budgetKind: opt(Schema.Literals(["fixed", "dayToDay", "setAside"])),
  budgetKindSince: opt(Schema.String),
  monthPlans: opt(ByMonth),
  planSince: opt(Schema.String),
  planHistory: opt(ByMonth),
  potStart: opt(Day),
  potOpening: opt(Cents)
})
export type Category5 = typeof Category5.Type

export const Rule5 = Struct({
  id: ScheduledItemId,
  name: Schema.String,
  detail: Schema.String,
  note: Schema.String,
  direction: Schema.Literals(["income", "expense", "transfer"]),
  amount: Amount5,
  schedule: Schedule5,
  accountID: AccountId,
  toAccountID: opt(AccountId),
  categoryID: opt(CategoryId),
  matchText: Schema.Array(Schema.String),
  isEstimate: Schema.Boolean,
  isActive: Schema.Boolean,
  amountVaries: opt(Schema.Boolean),
  skipped: opt(Schema.Array(Day)),
  moved: opt(Schema.Array(PaymentMove)),
  autoRecordFrom: opt(Day),
  autoRecorded: opt(Schema.Array(Day)),
  asNeeded: opt(Schema.Boolean),
  wholeBalance: opt(Schema.Boolean),
  runsForLife: opt(Schema.Boolean),
  /** Old: the Mac app turns it into an end date when it opens the file. */
  endsAtRetirement: opt(Schema.Boolean),
  tookOver: opt(Schema.Array(Struct({ id: ScheduledItemId, end: Ends5 }))),
  rises: opt(Rise),
  owner: opt(Owner),
  keptWithBudget: opt(Schema.Boolean),
  bill: opt(BillTemplate),
  bills: opt(Schema.Array(Bill))
})
export type Rule5 = typeof Rule5.Type

export const Settings5 = Struct({
  holidayOverrides: Schema.Record(
    Schema.String,
    Struct({ bank: opt(Schema.Boolean), payroll: opt(Schema.Boolean) })
  ),
  extraDaysOff: Schema.Array(Day),
  lookAheadDays: Schema.Int,
  projectionMonths: Schema.Int,
  rateScenario: opt(RateScenario),
  claudeReads: opt(Schema.Boolean),
  claudeActs: opt(Schema.Boolean),
  province: opt(Province),
  setupPending: opt(Schema.Boolean),
  nextSteps: opt(Schema.Boolean),
  budgetAccountID: opt(AccountId),
  importFromDownloads: opt(Schema.Boolean)
})

export const File5 = Struct({
  version: Schema.Literal(5),
  accounts: Schema.Array(Account5),
  transactions: Schema.Array(Transaction5),
  categories: Schema.Array(Category5),
  rules: Schema.Array(Rule5),
  payeeRules: Schema.Array(PayeeRule),
  mortgage: opt(mortgage(Schedule5, Amount5)),
  settings: Settings5,
  imports: Schema.Array(ImportRecord),
  items: opt(Schema.Array(CatalogueItem)),
  receipts: opt(Schema.Array(StoredReceipt)),
  payroll: opt(Job),
  otherJobs: opt(Schema.Array(Job)),
  wealthsimple: opt(WealthsimpleLink),
  retirement: opt(RetirementPlan),
  budgetBook: opt(budgetBook(AdjustmentTarget5)),
  autoRecordedThrough: opt(Day),
  assistantActivity: opt(Schema.Array(AssistantActivity))
})
export type File5 = typeof File5.Type
