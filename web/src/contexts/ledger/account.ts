import { Schema } from "effect"
import { AccountId, Cents, Day, Moment, Owner, ScheduledItemId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

export const AccountKind = Schema.Literals([
  "chequing", "savings", "cash", "creditCard", "mortgage", "loan", "investment", "asset"
])
export type AccountKind = typeof AccountKind.Type

export const Registration = Schema.Literals(["tfsa", "rrsp", "rrif", "fhsa", "lira", "lif"])
export type Registration = typeof Registration.Type

/** An account's balance at the **end** of a day, from a statement or set by hand. Debts are negative. */
export const KnownBalance = Schema.Struct({
  amount: Cents,
  day: Day,
  /** When it was set, to order it against entries typed in. Missing is long ago. */
  setAt: opt(Moment)
})
export type KnownBalance = typeof KnownBalance.Type

export const CardHabit = Schema.Union([
  Schema.Struct({ kind: Schema.Literal("payAsYouGo"), lagDays: Schema.Int }),
  Schema.Struct({ kind: Schema.Literal("statementInFull"), statementDay: Schema.Int, dueDay: Schema.Int })
])
export type CardHabit = typeof CardHabit.Type

/** Which of a card's payments it is, whatever becomes of its day or amount: its statement's closing day, or its charge. */
export type CardPaymentKey =
  | { readonly kind: "statement"; readonly closing: Day }
  | { readonly kind: "charge"; readonly item: ScheduledItemId; readonly nominal: Day }

/** One card payment moved to another day. */
export const CardPaymentMove = Schema.Union([
  Schema.Struct({ kind: Schema.Literal("statement"), closing: Day, to: Day }),
  Schema.Struct({ kind: Schema.Literal("charge"), item: ScheduledItemId, nominal: Day, to: Day })
])
export type CardPaymentMove = typeof CardPaymentMove.Type

/** Yearly rates, as fractions. A missing scenario is worked out from the expected one. */
export const Rates = Schema.Struct({
  expected: opt(Schema.Finite),
  conservative: opt(Schema.Finite),
  optimistic: opt(Schema.Finite)
})
export type Rates = typeof Rates.Type

/** Something the household owns or owes. Its balance is never saved: it's the sum of its postings. */
export const Account = Schema.Struct({
  id: AccountId,
  name: Schema.String,
  kind: AccountKind,
  known: KnownBalance,
  /** Added without a balance; cleared when one is set. */
  waitingForBalance: opt(Schema.Boolean),
  includeInCash: Schema.Boolean,
  lowBalanceAlert: opt(Cents),
  registration: opt(Registration),
  owner: opt(Owner),
  rates: opt(Rates),
  /** How a card is paid. With none, no payments are forecast. */
  cardHabit: opt(CardHabit),
  /** The account that pays this card or loan. */
  paidFrom: opt(AccountId),
  movedPayments: opt(Schema.Array(CardPaymentMove))
})
export type Account = typeof Account.Type

const cashKinds: ReadonlySet<AccountKind> = new Set(["chequing", "savings", "cash"])
export const debtKinds: ReadonlySet<AccountKind> = new Set(["creditCard", "mortgage", "loan"])
export const isCash = (a: Account): boolean => cashKinds.has(a.kind)
/** Worth what someone last said it was, and changing between those times. */
export const isValuedByHand = (a: Account): boolean => a.kind === "investment" || a.kind === "asset"
/** Whether money for spending runs low with a balance: below its alert, or below zero. */
export const runsLow = (a: Account, balance: Cents): boolean => isCash(a) && balance < Math.max(a.lowBalanceAlert ?? 0, 0)
/** Everyday spending can leave from it: money on hand or a card, and not one that refuses withdrawals. */
export const canSpendFrom = (a: Account): boolean => (isCash(a) || a.kind === "creditCard") && a.registration !== "lira"
export const isDebt = (a: Account): boolean => debtKinds.has(a.kind)

export const RateScenario = Schema.Literals(["conservative", "expected", "optimistic"])
export type RateScenario = typeof RateScenario.Type

const to4 = (x: number): number => Math.round(x * 10_000) / 10_000

/** The yearly rate a scenario uses. Only investments and assets swing: savings earn their own rate in all three. */
export const rateFor = (a: Account, scenario: RateScenario): number | undefined => {
  const expected = a.rates?.expected || undefined
  if ((a.kind !== "investment" && a.kind !== "asset") || scenario === "expected") return expected
  const own = a.rates?.[scenario]
  if (own !== undefined || expected === undefined) return own
  if (a.kind === "investment") {
    return to4(scenario === "conservative" ? Math.max(expected - 0.03, 0) : expected + 0.02)
  }
  return to4(expected + (scenario === "conservative" ? -0.02 : 0.01))
}

export type AccountGroupId = "cash" | "investments" | "assets" | "cards" | "loans"
export interface AccountGroup {
  readonly id: AccountGroupId
  readonly name: string
  /** What's in it is owed, so it's shown as a positive amount. */
  readonly owed: boolean
  readonly kinds: ReadonlyArray<AccountKind>
}
/** The groups accounts are listed in, everywhere. An account's kind says which it's in, so moving it never changes that. */
export const accountGroups: ReadonlyArray<AccountGroup> = [
  { id: "cash", name: "Cash", owed: false, kinds: ["chequing", "savings", "cash"] },
  { id: "investments", name: "Investments", owed: false, kinds: ["investment"] },
  { id: "assets", name: "Home & assets", owed: false, kinds: ["asset"] },
  { id: "cards", name: "Credit cards owed", owed: true, kinds: ["creditCard"] },
  { id: "loans", name: "Loans owed", owed: true, kinds: ["mortgage", "loan"] }
]
export const groupOf = ({ kind }: Pick<Account, "kind">): AccountGroup => accountGroups.find((g) => g.kinds.includes(kind))!
