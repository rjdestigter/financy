import { balanceAt, type Forecast, type ForecastItem, itemsFor, type LowPoint, lowPoint } from "../contexts/forecast/index.ts"
import type { Household } from "../contexts/household/index.ts"
import {
  type Account, type AccountKind, balancesOn, categoryPath, findAccount, isCash, statement, type StatementLine
} from "../contexts/ledger/index.ts"
import { type AccountId, type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { type Choices, choicesFor } from "./dealing.ts"
import { householdForecast, notCounted } from "./household-forecast.ts"

/* What the window shows of the accounts. Worked out from the household each time; nothing here is saved. */

export interface AccountGroup {
  readonly name: string
  /** What's owed is shown as a positive total. */
  readonly total: Cents
  readonly accounts: ReadonlyArray<{ readonly account: Account; readonly balance: Cents }>
}

const groups: ReadonlyArray<{ name: string; owed: boolean; kinds: ReadonlyArray<AccountKind> }> = [
  { name: "Cash", owed: false, kinds: ["chequing", "savings", "cash"] },
  { name: "Investments", owed: false, kinds: ["investment"] },
  { name: "Home & assets", owed: false, kinds: ["asset"] },
  { name: "Credit cards owed", owed: true, kinds: ["creditCard"] },
  { name: "Loans owed", owed: true, kinds: ["mortgage", "loan"] }
]

/** How far ahead an account is looked at. */
export const daysAhead = 60

const looked = new WeakMap<Household, { readonly today: Day; readonly forecast: Forecast }>()
/**
 * The one forecast every figure here comes from. How far it goes can change where a moved card payment fits, so another
 * length could show another balance for the same day.
 */
const outlook = (h: Household, today: Day): Forecast => {
  const known = looked.get(h)
  if (known?.today === today) return known.forecast
  const forecast = householdForecast(h, today, { through: Days.addDays(today, daysAhead) })
  looked.set(h, { today, forecast })
  return forecast
}

/**
 * What each account has today, everywhere it's shown: the forecast's first day. That's what's recorded, with what's due
 * today or late taken as gone through.
 */
const balancesToday = (h: Household, today: Day): ReadonlyMap<AccountId, Cents> => {
  const f = outlook(h, today)
  return new Map([...balancesOn(h.ledger, today)].map(([id, recorded]) => [id, balanceAt(f, id, today) ?? recorded]))
}

export const accountGroups = (h: Household, today: Day): ReadonlyArray<AccountGroup> => {
  const balances = balancesToday(h, today)
  return groups.flatMap(({ kinds, name, owed }) => {
    const accounts = h.ledger.accounts
      .filter((a) => kinds.includes(a.kind))
      .map((account) => ({ account, balance: balances.get(account.id) ?? Money.zero }))
    const total = Money.sum(accounts.map((a) => a.balance))
    return accounts.length === 0 ? [] : [{ name, total: owed ? Money.negate(total) : total, accounts }]
  })
}

export interface ComingUp {
  readonly item: ForecastItem
  /** Skipped, so it isn't in the balance. It can be put back. */
  readonly isSkipped: boolean
  /** What someone can say of it. */
  readonly choices: Choices
  /** Signed for this account. */
  readonly amount: Cents
  /** What the account has at the end of that day. */
  readonly balance: Cents
}

/** Where the balance is heading. */
export interface Ahead {
  readonly comingUp: ReadonlyArray<ComingUp>
  /** The balance on the last day looked at. */
  readonly end: Cents
  /** For an account money is spent from. */
  readonly low: LowPoint | undefined
  /** What the household has that isn't counted yet. */
  readonly notCounted: ReadonlyArray<string>
  /** Days something has to be paid that no account of the household can. */
  readonly shortDays: ReadonlyArray<Day>
}

export interface AccountView {
  readonly account: Account
  readonly balance: Cents
  /** Newest first, up to today. */
  readonly past: ReadonlyArray<StatementLine>
  /** Missing for an account nothing is forecast for. */
  readonly ahead: Ahead | undefined
  readonly categoryName: (id: Parameters<ReturnType<typeof categoryPath>>[0]) => string
}

const aheadOf = (h: Household, account: Account, today: Day): Ahead | undefined => {
  const f = outlook(h, today)
  const end = balanceAt(f, account.id, f.through)
  if (end === undefined) return undefined
  return {
    end,
    low: isCash(account) ? lowPoint(f, account.id, daysAhead, account.lowBalanceAlert) : undefined,
    comingUp: [
      ...itemsFor(f, account.id).map((i) => ({ ...i, isSkipped: false, choices: choicesFor(h, i.item, today) })),
      ...itemsFor({ ...f, items: f.skipped }, account.id).map((i) => ({ ...i, isSkipped: true, choices: { canSkip: false } }))
    ]
      .map((i) => ({ ...i, balance: balanceAt(f, account.id, i.item.day) ?? end }))
      .toSorted((a, b) => a.item.day - b.item.day),
    notCounted: notCounted(h, today),
    shortDays: f.shortDays
  }
}

export const accountView = (h: Household, id: AccountId, today: Day): AccountView | undefined => {
  const account = findAccount(h.ledger, id)
  return account && {
    account,
    balance: balancesToday(h, today).get(id) ?? Money.zero,
    past: statement(h.ledger, id).filter((l) => l.day <= today).toReversed(),
    ahead: aheadOf(h, account, today),
    categoryName: categoryPath(h.ledger.categories)
  }
}
