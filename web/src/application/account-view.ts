import { Result } from "effect"
import { balanceAt } from "../contexts/forecast/index.ts"
import { change, type Household, type HouseholdCommand } from "../contexts/household/index.ts"
import { type Account, type AccountGroupId, accountGroups as kindGroups, balancesOn, findAccount, groupOf } from "../contexts/ledger/index.ts"
import { type AccountId, type Cents, type Day, Money } from "../shared-kernel/index.ts"
import type { Dealt } from "./dealing.ts"
import { outlook } from "./household-forecast.ts"

/* What the window shows of the accounts. Worked out from the household each time; nothing here is saved. */

export interface GroupView {
  readonly id: AccountGroupId
  readonly name: string
  /** What's owed is shown as a positive total. */
  readonly total: Cents
  readonly accounts: ReadonlyArray<{ readonly account: Account; readonly balance: Cents }>
}

/** The one Overview follows: the first chequing account in the list. */
export const mainAccount = (h: Household): Account | undefined => h.ledger.accounts.find((a) => a.kind === "chequing")

/** What a group comes to. What's owed is a positive total, and a card or loan with money to spare doesn't lower it. */
export const groupTotal = (owed: boolean, accounts: ReadonlyArray<{ readonly balance: Cents }>): Cents =>
  Money.sum(accounts.map((a) => (owed ? Money.cents(Math.max(0, -a.balance)) : a.balance)))

/**
 * What each account has today, everywhere it's shown: the forecast's first day. That's what's recorded, with what's due
 * today or late taken as gone through.
 */
const balancesToday = (h: Household, today: Day): ReadonlyMap<AccountId, Cents> => {
  const f = outlook(h, today)
  return new Map([...balancesOn(h.ledger, today)].map(([id, recorded]) => [id, balanceAt(f, id, today) ?? recorded]))
}

export const groupsToday = (h: Household, today: Day): ReadonlyArray<GroupView> => {
  const balances = balancesToday(h, today)
  return kindGroups.flatMap(({ id, kinds, name, owed }) => {
    const accounts = h.ledger.accounts
      .filter((a) => kinds.includes(a.kind))
      .map((account) => ({ account, balance: balances.get(account.id) ?? Money.zero }))
    return accounts.length === 0 ? [] : [{ id, name, total: groupTotal(owed, accounts), accounts }]
  })
}

/** Puts an account in another's place, or trades it with the one above or below it in its group. */
export const moveAccount = (h: Household, account: AccountId, to: AccountId | -1 | 1): Dealt | undefined => {
  const it = findAccount(h.ledger, account), group = it && groupOf(it)
  if (!group) return undefined
  const mates = h.ledger.accounts.filter((a) => groupOf(a).id === group.id)
  const onto = typeof to === "number" ? mates[mates.indexOf(it) + to]?.id : to
  if (onto === undefined || onto === account || !mates.some((a) => a.id === onto)) return undefined
  const command: HouseholdCommand = { domain: "ledger", command: { kind: "moveAccount", account, onto } }
  return Result.match(change(h, command), {
    onFailure: () => undefined,
    onSuccess: (after) => {
      const main = mainAccount(after)
      const follows = main && main.id !== mainAccount(h)?.id ? ` Overview now follows ${main.name}, your first chequing account.` : ""
      return { command, says: `Moved ${it.name} in ${group.name}.${follows}` }
    }
  })
}
