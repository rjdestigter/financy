import type { AccountId } from "../../shared-kernel/index.ts"
import type { Account } from "../ledger/index.ts"
import type { RetirementPlan } from "./plan.ts"

/* Which of the household's accounts a plan uses, and for what. */

const byId = (accounts: ReadonlyArray<Account>, id: AccountId | undefined): Account | undefined => (id === undefined ? undefined : accounts.find((a) => a.id === id))

/** Where income lands and spending comes from: the plan's choice, or the first chequing account. */
export const everydayAccountOf = ({ moves }: Pick<RetirementPlan, "moves">, accounts: ReadonlyArray<Account>): Account | undefined =>
  byId(accounts, moves?.accountID) ?? accounts.find((a) => a.kind === "chequing")

/** Where what's above the comfortable amount goes, if an account's chosen. */
export const extraAccountOf = (plan: Pick<RetirementPlan, "moves">, accounts: ReadonlyArray<Account>): Account | undefined => {
  const chosen = byId(accounts, plan.moves?.extraInto)
  return chosen && chosen.id !== everydayAccountOf(plan, accounts)?.id ? chosen : undefined
}

/** Where the money from selling the home goes: the account chosen for it, or where extra goes, or the everyday one. */
export const proceedsAccountOf = (plan: RetirementPlan, accounts: ReadonlyArray<Account>): Account | undefined =>
  plan.homeSale && (byId(accounts, plan.homeSale.intoAccountID) ?? extraAccountOf(plan, accounts) ?? everydayAccountOf(plan, accounts))

/** What's saved for retirement: the plan's choice, or every investment and registered savings account. */
export const savedForRetirement = ({ accounts: chosen }: Pick<RetirementPlan, "accounts">, accounts: ReadonlyArray<Account>): ReadonlyArray<Account> =>
  accounts.filter((a) => chosen ? chosen.includes(a.id) : a.kind === "investment" || (a.registration !== undefined && a.kind === "savings"))

const usualTurn = ({ kind, registration }: Account): number =>
  registration === "tfsa" ? 4 : registration !== undefined ? 3 : kind === "investment" ? 2 : kind === "savings" ? 1 : 0
/** Every account the everyday one can be topped up from, in the order to take from them: tax-free money last, and nothing that's locked in. */
export const topUpAccounts = (plan: Pick<RetirementPlan, "moves">, accounts: ReadonlyArray<Account>): ReadonlyArray<Account> => {
  const everyday = everydayAccountOf(plan, accounts)?.id, order = plan.moves?.order ?? []
  const usual = accounts.filter((a) => ["chequing", "savings", "investment"].includes(a.kind) && a.id !== everyday && a.registration !== "lira")
    .toSorted((a, b) => usualTurn(a) - usualTurn(b) || b.known.amount - a.known.amount || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))
  return [...order.flatMap((id) => byId(usual, id) ?? []), ...usual.filter((a) => !order.includes(a.id))]
}

/** Where what's extra can go: savings and investments outside a plan. How much room there is in a TFSA or an RRSP isn't known here. */
export const extraChoices = (plan: Pick<RetirementPlan, "moves">, accounts: ReadonlyArray<Account>): ReadonlyArray<Account> => {
  const everyday = everydayAccountOf(plan, accounts)?.id
  return accounts.filter((a) => (a.kind === "savings" || a.kind === "investment") && a.registration === undefined && a.id !== everyday)
}

/** Whether the plan sells what's in an account: it can't do without. */
export const sellsFrom = ({ homeSale }: Pick<RetirementPlan, "homeSale">, account: AccountId): boolean => homeSale?.homeAccountID === account

/** The plan without an account that isn't there any more: where it was picked, the app picks again. */
export const planWithoutAccount = ({ accounts, homeSale, moves, ...plan }: RetirementPlan, account: AccountId): RetirementPlan => {
  const left = (all: ReadonlyArray<AccountId>): ReadonlyArray<AccountId> => all.filter((id) => id !== account), isIts = (id: AccountId | undefined): boolean => id === undefined || id === account
  const sale = ({ intoAccountID, ...s }: NonNullable<RetirementPlan["homeSale"]>) => ({ ...s, ...(isIts(intoAccountID) ? {} : { intoAccountID: intoAccountID! }) })
  const moved = ({ accountID, extraInto, order, ...m }: NonNullable<RetirementPlan["moves"]>) => ({
    ...m, ...(isIts(accountID) ? {} : { accountID: accountID! }), ...(isIts(extraInto) ? {} : { extraInto: extraInto! }), ...(order && { order: left(order) })
  })
  return { ...plan, ...(accounts && { accounts: left(accounts) }), ...(homeSale && { homeSale: sale(homeSale) }), ...(moves && { moves: moved(moves) }) }
}
