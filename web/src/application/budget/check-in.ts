import { Result } from "effect"
import { extraAfterPay, moveDay, paydayLasts, smallestPay } from "../../contexts/budgeting/index.ts"
import { change, type Household, type HouseholdCommand } from "../../contexts/household/index.ts"
import { type Account, findAccount, register } from "../../contexts/ledger/index.ts"
import type { ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type AccountId, type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { mainAccount } from "../account-view.ts"
import { type Dealt, type Fresh, type NotDealt, refuse } from "../dealing.ts"
import { outlook } from "../household-forecast.ts"
import { relativeDayInline } from "../relative-day.ts"
import { isIncomeIn, listed, type NextPay, nextPay, untilPayday } from "./payday.ts"

/* After a pay lands: what came in, what goes out before the next one, and where what's extra could go. Nothing of it is saved. */

export interface Pay {
  readonly name: string
  readonly amount: Cents
  /** From the bank, or still only on the schedule. */
  readonly isRecorded: boolean
  readonly landed: Day
}

export interface CheckIn {
  readonly today: Day
  /** The day on the schedule, before any weekend moved it: there's one check-in for each. */
  readonly payday: Day
  readonly pays: ReadonlyArray<Pay>
  readonly account: Account
  readonly nextPay: NextPay | undefined
  /** The largest first, without what moves to savings. */
  readonly goingOut: ReadonlyArray<{ readonly name: string; readonly amount: Cents }>
  readonly toSavings: Cents
  /** The budget's own figure, when the next pay is this month. */
  readonly forSpending: Cents | undefined
  readonly extra: Cents
  /** What always stays in the account. */
  readonly keep: Cents
  readonly choices: ReadonlyArray<Account>
}

/** Where pay lands and everyday money comes from: the retirement plan's, or else the main one. */
export const paidInto = (h: Household): Account | undefined => {
  const planned = h.retirement?.moves?.accountID
  return (planned === undefined ? undefined : findAccount(h.ledger, planned)) ?? mainAccount(h)
}

/** The latest payday of the last days, and each pay of it. */
const latestPays = (h: Household, account: AccountId, today: Day): { readonly payday: Day; readonly pays: ReadonlyArray<Pay> } | undefined => {
  const payItems = new Map(h.scheduling.items.flatMap((i) => (i.flow.kind === "income" ? [[i.id, i.name] as const] : []))), isIncome = isIncomeIn(h), f = outlook(h, today)
  const recorded = register(h.ledger).flatMap((r) => {
    const { item, nominal } = r.posting.settles ?? {}, name = item === undefined ? undefined : payItems.get(item)
    return name === undefined || r.account !== account || r.day > today || r.amount < smallestPay || r.isMove ? [] : [{ day: nominal ?? r.day, pay: { name, amount: r.amount, isRecorded: true, landed: r.day } }]
  })
  // Due today, or already in a balance set before the pay was imported.
  const due = [...f.items.filter((i) => i.day === today), ...f.inBalance.filter((i) => i.day <= today)]
    .filter((i) => i.account === account && i.amount >= smallestPay && !i.isTransfer && isIncome(i.category))
    .map((i) => ({ day: i.nominal, pay: { name: i.name, amount: i.amount, isRecorded: false, landed: i.day } }))
  const all = [...recorded, ...due].filter((p) => p.day >= today - paydayLasts), [first] = all
  if (!first) return undefined
  const payday = all.reduce((d, p) => Days.latest(d, p.day), first.day)
  return { payday, pays: all.filter((p) => p.day === payday).map((p) => p.pay) }
}

const isSaving = ({ kind }: Account): boolean => kind === "savings" || kind === "investment"

/** Savings, then investments, only where no room to contribute has to be checked. In each, those it already sends money to first, then by name. */
const choicesFrom = (h: Household, from: AccountId): ReadonlyArray<Account> => {
  const sent = new Set(h.scheduling.items.flatMap((i) => (i.isActive && i.flow.kind === "transfer" && i.flow.from === from ? [i.flow.to] : [])))
  const rank = (a: Account): number => (a.kind === "savings" ? 0 : 2) + (sent.has(a.id) ? 0 : 1)
  return h.ledger.accounts
    .filter((a) => isSaving(a) && a.registration === undefined && a.id !== from)
    .toSorted((a, b) => rank(a) - rank(b) || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))
}

/** The latest payday's, unless it or a later one was `handled`, nothing is extra, or there's nowhere for it to go. */
export const checkIn = (h: Household, today: Day, handled?: Day): CheckIn | undefined => {
  const account = paidInto(h), latest = account && latestPays(h, account.id, today)
  if (!latest || (handled !== undefined && handled >= latest.payday)) return undefined
  // As far as is looked ahead, and at least up to the next pay, so no bill before it is missed. The forecast always goes on past both.
  const f = outlook(h, today), next = nextPay(h, today), window = Days.addDays(today, h.preferences.lookAheadDays), days = Math.max(window, next?.day ?? window) - today, choices = choicesFrom(h, account.id), balances = f.daily.get(account.id)?.slice(0, days + 1) ?? []
  if (balances.length === 0 || choices.length === 0) return undefined
  const keep = Money.cents(Math.max(account.lowBalanceAlert ?? 0, 0)), { conservative = 0, expected = 0, optimistic = 0 } = account.rates ?? {}
  const extra = extraAfterPay({ balances, keep, landed: Money.sum(latest.pays.map((p) => p.amount)), rate: Math.max(conservative, expected, optimistic) })
  if (extra === undefined) return undefined

  // What's already planned for a TFSA or an RRSP is savings too, though the extra isn't offered to one.
  const saving = new Set(h.ledger.accounts.filter(isSaving).map((a) => a.id))
  const out = f.items.filter((i) => i.account === account.id && !i.hasLeft && i.amount < 0 && i.day < (next?.day ?? window)).map((i) => ({ name: i.name, amount: Money.negate(i.amount), isBudget: i.source.kind === "budget", isSaved: i.to !== undefined && saving.has(i.to) }))
  return {
    ...latest, today, account, nextPay: next, extra, keep, choices, forSpending: untilPayday(h, today)?.toSpend,
    goingOut: out.filter((i) => !i.isBudget && !i.isSaved).map(({ amount, name }) => ({ name, amount })).toSorted((a, b) => b.amount - a.amount),
    toSavings: Money.sum(out.filter((i) => i.isSaved).map((i) => i.amount))
  }
}

// ── In words ────────────────────────────────────────────────────────────────────────────────────────────────────────

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })
const billsNamed = 2

/** "In: about $2,450 from Acme Payroll. It isn't in your transactions yet." */
const inLine = ({ pays, today }: CheckIn): string => {
  const all = listed(pays.map((p) => `${p.isRecorded ? "" : "about "}${whole(p.amount)} from ${p.name}`)), missing = pays.filter((p) => !p.isRecorded)
  if (missing.length === 0) return `In: ${all}, ${relativeDayInline(pays.map((p) => p.landed).reduce(Days.latest), today)}.`
  if (missing.length === pays.length) return `In: ${all}. ${pays.length === 1 ? "It isn't" : "They aren't"} in your transactions yet.`
  return `In: ${all}. The pay from ${listed(missing.map((p) => p.name))} ${missing.length === 1 ? "isn't" : "aren't"} in your transactions yet.`
}

/** "Out before your next pay on Fri Dec 28: $1,310. Rent $1,100, Hydro $130 and 2 more." */
const outLine = ({ goingOut, nextPay: next }: CheckIn): string => {
  const until = next ? ` on ${Days.shortDate(next.day)}` : "", more = goingOut.length - billsNamed
  if (goingOut.length === 0) return `Nothing is due before your next pay${until}.`
  return `Out before your next pay${until}: ${whole(Money.sum(goingOut.map((b) => b.amount)))}. ${listed([
    ...goingOut.slice(0, billsNamed).map((b) => `${b.name} ${whole(b.amount)}`), ...(more > 0 ? [`${more} more`] : [])
  ])}.`
}

export const checkInLines = (c: CheckIn): ReadonlyArray<string> => [
  inLine(c), outLine(c),
  ...(c.toSavings > 0 ? [`Going to savings: ${whole(c.toSavings)}.`] : []),
  ...(c.forSpending !== undefined && c.forSpending > 0 ? [`For day-to-day spending: ${whole(c.forSpending)}.`] : [])
]
export const checkInAsks = ({ extra }: CheckIn): string => `${whole(extra)} is extra. Where should it go?`
export const whyExtra = ({ account, keep }: CheckIn): string =>
  `That's what ${account.name} won't need for bills or everyday spending${keep > 0 ? `, on top of the ${whole(keep)} you keep there` : ""}.`
export const saysLeft = ({ account, extra }: CheckIn): string => `The ${whole(extra)} stays in ${account.name}.`

/** Plans the move once, and tells which item it is. The person makes it at the bank: nothing here moves money. */
export const moveExtra = (h: Household, { account, extra, today }: CheckIn, to: Account, { id }: Fresh): Result.Result<Dealt & { readonly planned: ScheduledItemId }, NotDealt> => {
  const on = moveDay(today, account.known.day, to.known.day)
  const item: ScheduledItem = {
    id: id() as ScheduledItemId, name: `Extra to ${to.name}`, detail: "", note: "", flow: { kind: "transfer", from: account.id, to: to.id }, amount: { kind: "fixed", amount: extra },
    schedule: { recurrence: { kind: "once", on }, shift: "keep", calendar: "bank", start: on, end: { kind: "never" } }, matchText: [], isEstimate: false, isActive: true
  }
  const command: HouseholdCommand = { domain: "scheduling", command: { kind: "addItem", item } }, says = `Planned: ${whole(extra)} to ${to.name} ${on === today ? "today" : `on ${Days.shortDate(on)}`}. Make the same transfer at your bank.`
  return Result.match(change(h, command), { onFailure: ({ message }) => refuse(message), onSuccess: () => Result.succeed({ command, says, planned: item.id }) })
}
/** Whether going back from one household to the other took the planned move with it, so the question is open again. */
export const isMoveUndone = (planned: ScheduledItemId, from: Household, to: Household): boolean => {
  const has = (h: Household) => h.scheduling.items.some((i) => i.id === planned)
  return has(from) && !has(to)
}
