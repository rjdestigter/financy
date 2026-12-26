import { balanceAt } from "../contexts/forecast/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { type Account, type AccountKind, balancesOn } from "../contexts/ledger/index.ts"
import { type AccountId, type Cents, type Day, Money } from "../shared-kernel/index.ts"
import { outlook } from "./household-forecast.ts"

/* What the window shows of the accounts. Worked out from the household each time; nothing here is saved. */

export interface AccountGroup {
  readonly name: string
  /** What's owed is shown as a positive total. */
  readonly total: Cents
  readonly accounts: ReadonlyArray<{ readonly account: Account; readonly balance: Cents }>
}

export const kindGroups: ReadonlyArray<{ name: string; owed: boolean; kinds: ReadonlyArray<AccountKind> }> = [
  { name: "Cash", owed: false, kinds: ["chequing", "savings", "cash"] },
  { name: "Investments", owed: false, kinds: ["investment"] },
  { name: "Home & assets", owed: false, kinds: ["asset"] },
  { name: "Credit cards owed", owed: true, kinds: ["creditCard"] },
  { name: "Loans owed", owed: true, kinds: ["mortgage", "loan"] }
]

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
  return kindGroups.flatMap(({ kinds, name, owed }) => {
    const accounts = h.ledger.accounts
      .filter((a) => kinds.includes(a.kind))
      .map((account) => ({ account, balance: balances.get(account.id) ?? Money.zero }))
    const total = Money.sum(accounts.map((a) => a.balance))
    return accounts.length === 0 ? [] : [{ name, total: owed ? Money.negate(total) : total, accounts }]
  })
}
