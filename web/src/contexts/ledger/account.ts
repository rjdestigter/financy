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

/** Worth more or less as time goes by, at a rate someone gives. */
export const hasRate = (a: Pick<Account, "kind">): boolean => a.kind === "savings" || a.kind === "investment" || a.kind === "asset"
/** Money that can be in a registered plan. */
export const canBeRegistered = (a: Pick<Account, "kind">): boolean => a.kind === "savings" || a.kind === "investment"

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

// ── What someone says of one ────────────────────────────────────────────────────────────────────────────────────────

/** `undefined` takes away what it had. Its balance is changed by itself. */
export type AccountDetails = {
  readonly [K in "name" | "kind" | "includeInCash"]?: Account[K]
} & {
  readonly [K in "lowBalanceAlert" | "registration" | "owner" | "rates" | "cardHabit" | "paidFrom"]?: Account[K] | undefined
}

/** Without what doesn't go with its kind, and without what says nothing. */
const fitting = (a: Account): Account => {
  const { cardHabit, lowBalanceAlert, movedPayments, owner, paidFrom, rates, registration, ...rest } = a
  const its = canBeRegistered(a) ? registration : undefined, isCard = a.kind === "creditCard"
  const kept = hasRate(a) ? Object.entries(rates ?? {}).filter(([scenario, rate]) => rate !== undefined && (scenario === "expected" ? rate !== 0 : a.kind !== "savings")) : []
  // A registered account is one person's.
  const whose = owner === "you" || (owner === "joint" && its !== undefined) ? undefined : owner
  return {
    ...rest,
    ...(its && { registration: its }), ...(whose && { owner: whose }), ...(kept.length > 0 ? { rates: Object.fromEntries(kept) } : {}),
    ...(isCash(a) && lowBalanceAlert !== undefined ? { lowBalanceAlert } : {}),
    ...(isCard && cardHabit ? { cardHabit } : {}), ...(isDebt(a) && paidFrom ? { paidFrom } : {}), ...(isCard && movedPayments ? { movedPayments } : {})
  }
}
export const describedAs = (a: Account, details: AccountDetails): Account => fitting({ ...a, ...details } as Account)

const isDayOfMonth = (n: number): boolean => Number.isInteger(n) && n >= 1 && n <= 31
/** Why an account can't be what's said of it. `accounts` has it as it was. */
export const problemWithDetails = (accounts: ReadonlyArray<Account>, id: AccountId, { cardHabit, kind, lowBalanceAlert, name, paidFrom, rates }: AccountDetails): string | undefined => {
  const payer = accounts.find((a) => a.id === paidFrom), pays = accounts.find((a) => a.id !== id && a.paidFrom === id)
  if (name !== undefined && name.trim() === "") return "Give it a name."
  if (lowBalanceAlert !== undefined && lowBalanceAlert < 0) return "The amount should be zero or more."
  if (paidFrom !== undefined && (!payer || !isCash(payer) || paidFrom === id)) return "It's paid from a bank account."
  if (kind !== undefined && pays && !cashKinds.has(kind)) return `${pays.name} is paid from it, so it stays a bank account.`
  if (Object.values(rates ?? {}).some((r) => r !== undefined && (!Number.isFinite(r) || r <= -1))) return "That isn't a rate."
  if (cardHabit?.kind === "statementInFull" && !(isDayOfMonth(cardHabit.statementDay) && isDayOfMonth(cardHabit.dueDay))) return "A day of the month is from 1 to 31."
  return cardHabit?.kind === "payAsYouGo" && (!Number.isInteger(cardHabit.lagDays) || cardHabit.lagDays < 0 || cardHabit.lagDays > 30) ? "Pick 0 to 30 days." : undefined
}
