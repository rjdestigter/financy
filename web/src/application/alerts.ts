import { type Household } from "../contexts/household/index.ts"
import { type Account, isCash } from "../contexts/ledger/index.ts"
import { type AccountId, type Cents, Money } from "../shared-kernel/index.ts"
import { type Dealing, doing, refuse } from "./dealing.ts"

/* When Financy warns, and how far ahead it looks. */

/** What an alert starts at once it's ticked. */
export const alertToStart: Cents = Money.cents(25_000)
/** Accounts that can run low: the ones money is spent from. */
export const canRunLow = (h: Household): ReadonlyArray<Account> => h.ledger.accounts.filter((a) => isCash(a) && a.kind !== "cash")

/** Without an amount, nothing is said of it. */
export const warnBelow = (h: Household, id: AccountId, amount: Cents | undefined): Dealing => {
  const a = h.ledger.accounts.find((x) => x.id === id)
  return !a ? refuse("That account isn't there any more.") : doing(h, { domain: "ledger", command: { kind: "describeAccount", account: id, details: { lowBalanceAlert: amount } } },
    amount === undefined ? `No warnings about ${a.name} any more.` : `Overview warns you when ${a.name} is expected to drop below ${Money.formatMoney(amount)}.`)
}

export const lookAhead = (h: Household, days: number): Dealing =>
  doing(h, { domain: "preferences", command: { kind: "lookAhead", days } }, ({ preferences }) => `Financy looks for low balances over the next ${preferences.lookAheadDays} days.`)
export const forecastFor = (h: Household, months: number): Dealing =>
  doing(h, { domain: "preferences", command: { kind: "forecastMonths", months } }, ({ preferences }) => `Balances are forecast for the next ${preferences.projectionMonths} months.`)
