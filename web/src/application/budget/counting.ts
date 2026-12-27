import { type Forecast, type ForecastItem, madeOf } from "../../contexts/forecast/index.ts"
import { type Counted, type CountedPart, monthOf, nothingCounted, type PastSpending, type SavingsMove } from "../../contexts/budgeting/index.ts"
import { type Household, isRegular, savingsTransfers } from "../../contexts/household/index.ts"
import { departuresOf, moneyInOrOut, register } from "../../contexts/ledger/index.ts"
import { type CategoryId, type Cents, type Day, Days, Money, remembered } from "../../shared-kernel/index.ts"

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

const recorded = remembered((h: Household): ReadonlyMap<Day, Counted> => {
  const accounts = new Map(h.ledger.accounts.map((a) => [a.id, a])), departures = departuresOf(h.ledger), savings = savingsTransfers(h), regular = regularItems(h)
  // What was in an account that's gone counts nowhere, as in the balances.
  const rows = register(h.ledger).filter((r) => accounts.has(r.account)), savedBy = (r: (typeof rows)[number]) => (r.posting.settles ? savings.get(r.posting.settles.item) : undefined)
  return byMonth(
    rows.filter((r) => !savedBy(r)).flatMap((r) => {
      const left = departures.get(r.entry), { settles } = r.posting
      return moneyInOrOut(r, accounts.get(r.account), left !== undefined && left !== r.row).map((p): CountedPart => ({
        payment: r.row, day: r.day, out: Money.negate(p.amount), category: p.category, isRegular: settles !== undefined && regular.has(settles.item)
      }))
    }),
    // Once, from the side it left.
    rows.flatMap((r) => {
      const item = savedBy(r)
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
  const savings = savingsTransfers(h), regular = regularItems(h)
  const all = items.filter((i) => !i.hasLeft && i.source.kind !== "budget").map((item) => {
    const { source } = item
    return { item, saves: source.kind === "scheduled" ? savings.get(source.item) : undefined, isRegular: source.kind === "scheduled" && regular.has(source.item) }
  })
  const months = byMonth(
    all.filter((x) => !x.saves).flatMap(({ isRegular, item }) => partsOf(h, item)
      // With nothing to say what it's for, only a payment somebody scheduled counts: interest and growth don't.
      .filter((p) => p.category !== undefined || (item.source.kind === "scheduled" && !item.isTransfer && p.amount < 0))
      .map((p): CountedPart => ({ payment: item.id, day: item.day, out: Money.negate(p.amount), category: p.category, isRegular }))),
    all.flatMap(({ item, saves }) => (saves ? [{ payment: item.id, name: saves.name, day: item.day, amount: Money.negate(item.amount), to: item.to }] : []))
  )
  return (month) => months.get(month) ?? nothingCounted
}

/** What was spent under each category, by month. Money in lowers it. */
export const pastSpending = remembered((h: Household): PastSpending => {
  const months = new Map([...recorded(h)].map(([month, { parts }]) => {
    const spent = new Map<CategoryId, Cents>()
    for (const { category, out } of parts) if (category !== undefined) spent.set(category, Money.add(spent.get(category) ?? Money.zero, out))
    return [month, spent] as const
  }))
  const none: ReadonlyMap<CategoryId, Cents> = new Map(), days = register(h.ledger).map((r) => r.day)
  return { firstDay: days.length === 0 ? undefined : days.reduce(Days.earliest), spentIn: (month) => months.get(monthOf(month)) ?? none }
})
