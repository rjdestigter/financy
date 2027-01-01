import { type Forecast, type ForecastItem, madeOf } from "../../contexts/forecast/index.ts"
import { type Counted, type CountedPart, monthOf, nothingCounted, type PastSpending, type SavingsMove } from "../../contexts/budgeting/index.ts"
import { type Household, isRegular, savingsTransfers } from "../../contexts/household/index.ts"
import { departuresOf, isDebt, moneyInOrOut, register, type RegisterRow, type RowPart } from "../../contexts/ledger/index.ts"
import { type AccountId, type CategoryId, type Cents, type Day, Days, Money, remembered } from "../../shared-kernel/index.ts"

/*
 * What a budget counts of the household's money: what's recorded, and what the forecast still expects. Everything counts once, where the
 * money left, under what each part of it was for.
 */

type ByMonth = (month: Day) => Counted

const byMonth = (parts: ReadonlyArray<CountedPart>, savings: ReadonlyArray<SavingsMove>): ReadonlyMap<Day, Counted> => {
  const spent = Map.groupBy(parts, (p) => monthOf(p.day)), saved = Map.groupBy(savings, (s) => monthOf(s.day))
  return new Map([...new Set([...spent.keys(), ...saved.keys()])].map((m) => [m, { parts: spent.get(m) ?? [], savings: saved.get(m) ?? [] }]))
}

/** Payments that are made for a bill or another item at least once a month. */
const regularItems = remembered((h: Household) => new Set(h.scheduling.items.filter(isRegular).map((i) => i.id)))

export interface CountedRow {
  readonly row: RegisterRow
  /** What counts of it, signed as the row is. None for money that only moved. */
  readonly parts: ReadonlyArray<RowPart>
}

/** Every row of the accounts that are here, with what counts of it as spending or money in. */
export const countedRows = remembered((h: Household): ReadonlyArray<CountedRow> => {
  const accounts = new Map(h.ledger.accounts.map((a) => [a.id, a])), departures = departuresOf(h.ledger), savings = savingsTransfers(h), known = new Set(h.ledger.categories.map((c) => c.id))
  // Filed under a category that's gone is not filed, so its money isn't lost.
  const filed = ({ category, ...p }: RowPart): RowPart => (category === undefined || !known.has(category) ? p : { ...p, category })
  // What was in an account that's gone counts nowhere, as in the balances.
  return register(h.ledger).filter((r) => accounts.has(r.account)).map((row) => {
    const left = departures.get(row.entry), { settles } = row.posting
    return { row, parts: settles && savings.has(settles.item) ? [] : moneyInOrOut(row, accounts.get(row.account), left !== undefined && left !== row.row).map(filed) }
  })
})

const recorded = remembered((h: Household): ReadonlyMap<Day, Counted> => {
  const savings = savingsTransfers(h), regular = regularItems(h), rows = countedRows(h), debts = new Set(h.ledger.accounts.filter(isDebt).map((a) => a.id))
  return byMonth(
    rows.flatMap(({ parts, row: { account, day, posting: { settles }, row } }) => parts.map((p): CountedPart => (
      { payment: row, day, out: Money.negate(p.amount), category: p.category, isRegular: settles !== undefined && regular.has(settles.item), ...(debts.has(account) ? { isOnDebt: true } : {}) }))),
    // Once, from the side it left.
    rows.flatMap(({ row: r }) => {
      const item = r.posting.settles && savings.get(r.posting.settles.item)
      return item && r.amount < 0 ? [{ payment: r.row, name: item.name, day: r.day, amount: Money.negate(r.amount), to: item.flow.kind === "transfer" ? item.flow.to : undefined }] : []
    })
  )
})

/** What's recorded in a month. */
export const recordedIn = (h: Household): ByMonth => {
  const all = recorded(h)
  return (month) => all.get(month) ?? nothingCounted
}

/** What a payment that's expected is for: its parts, and under its own category whatever they leave. */
export const partsOf = (h: Household, item: ForecastItem): ReadonlyArray<{ readonly amount: Cents; readonly category: CategoryId | undefined }> => {
  const made = madeOf(item, h.ledger.categories).map(({ amount, category }) => ({ amount, category: category ?? item.category }))
  const rest = Money.subtract(item.amount, Money.sum(made.map((p) => p.amount)))
  return rest === 0 && made.length > 0 ? made : [...made, { amount: rest, category: item.category }]
}

/** What's expected in each month, without what follows the budget itself. */
export const scheduledIn = (h: Household, items: Forecast["items"]): ByMonth => {
  const savings = savingsTransfers(h), regular = regularItems(h), debts = new Set(h.ledger.accounts.filter(isDebt).map((a) => a.id))
  const all = items.filter((i) => !i.hasLeft && i.source.kind !== "budget").map((item) => {
    const { source } = item
    return { item, saves: source.kind === "scheduled" ? savings.get(source.item) : undefined, isRegular: source.kind === "scheduled" && regular.has(source.item) }
  })
  const months = byMonth(
    all.filter((x) => !x.saves).flatMap(({ isRegular, item }) => partsOf(h, item)
      // With nothing to say what it's for, only what somebody scheduled counts: interest and growth don't.
      .filter((p) => p.category !== undefined || (item.source.kind === "scheduled" && !item.isTransfer))
      .map((p): CountedPart => ({ payment: item.id, day: item.day, out: Money.negate(p.amount), category: p.category, isRegular, ...(debts.has(item.account) ? { isOnDebt: true } : {}) }))),
    all.flatMap(({ item, saves }) => (saves ? [{ payment: item.id, name: saves.name, day: item.day, amount: Money.negate(item.amount), to: item.to }] : []))
  )
  return (month) => months.get(month) ?? nothingCounted
}

/** What was spent under each category, by month, in one account or all of them. Money in lowers it. */
const spendingIn = (h: Household, account?: AccountId): PastSpending => {
  const spent = new Map<Day, Map<CategoryId, Cents>>()
  for (const { parts, row } of countedRows(h)) {
    if (account !== undefined && row.account !== account) continue
    const key = monthOf(row.day), month = spent.get(key) ?? new Map<CategoryId, Cents>()
    spent.set(key, month)
    for (const { amount, category } of parts) if (category !== undefined) month.set(category, Money.subtract(month.get(category) ?? Money.zero, amount))
  }
  const none: ReadonlyMap<CategoryId, Cents> = new Map(), days = register(h.ledger).flatMap((r) => (account === undefined || r.account === account ? [r.day] : []))
  return { firstDay: days.length === 0 ? undefined : days.reduce(Days.earliest), spentIn: (month) => spent.get(monthOf(month)) ?? none }
}
export const pastSpending = remembered((h: Household) => spendingIn(h))
export const pastSpendingOf = (h: Household, account: AccountId | undefined): PastSpending => (account === undefined ? pastSpending(h) : spendingIn(h, account))
