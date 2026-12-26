import { type AccountId, type CategoryId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { type Account, isCash, type RateScenario } from "../ledger/index.ts"
import type { ScheduledItem } from "../scheduling/index.ts"
import { dailyGrowth, growthItem } from "./growth.ts"
import { type ForecastItem, joined } from "./item.ts"
import { net, nothing, pay, stopsAtZero, take, type Taken } from "./money-out.ts"

/*
 * One day of the forecast. Each step takes what's known so far and gives what's known after it; nothing else changes.
 * What a day does depends on the balances it finds, so the days can only be worked out in order.
 */

export type Balances = ReadonlyMap<AccountId, Cents>

/** A transfer of everything in an account, by the day each is due, with the nominal date it's due for. */
export interface WholeTransfer {
  readonly item: ScheduledItem
  readonly from: Account
  readonly to: Account
  readonly due: ReadonlyMap<Day, Day>
}

/** What stays the same from day to day. */
export interface Plan {
  readonly accounts: ReadonlyMap<AccountId, Account>
  /** What changes each balance on a day, whatever's in it. */
  readonly changes: ReadonlyMap<Day, Balances>
  /** What can only be settled on its day, in the forecast's order: it depends on what's there, or on what's owed. */
  readonly setAside: ReadonlyMap<Day, ReadonlyArray<ForecastItem>>
  readonly wholeTransfers: ReadonlyArray<WholeTransfer>
  readonly isSkippedOn: (item: ScheduledItem["id"], nominal: Day) => boolean
  /** Who pays a bill its own account can't. */
  readonly standIn: Account | undefined
  /** Accounts that grow, with what they grow by in a day. */
  readonly growing: ReadonlyArray<{ readonly account: Account; readonly daily: number }>
  readonly scenario: RateScenario
  readonly interestCategory: CategoryId | undefined
  readonly taxCategory: CategoryId | undefined
}

/** What's known at some point in a day. */
export interface Known {
  readonly balances: Balances
  /** Interest and growth built up this month and not paid yet, in cents with decimals. */
  readonly building: ReadonlyMap<AccountId, number>
  /** What this day's own workings made happen, and items settled on it. */
  readonly items: ReadonlyArray<ForecastItem>
  /** What a skipped transfer would have moved. */
  readonly skipped: ReadonlyArray<ForecastItem>
  /** Something that had to be paid couldn't be, by anyone. */
  readonly isShort: boolean
}

export type Step = (plan: Plan, day: Day, known: Known) => Known

const held = (k: Known, a: Account): Cents => k.balances.get(a.id) ?? Money.zero
/** `changes` on top of the balances. An account that isn't followed day by day (the mortgage) is left alone. */
const changed = (balances: Balances, changes: Iterable<readonly [AccountId, Cents]>): Balances => {
  const after = new Map(balances)
  for (const [id, by] of changes) {
    const now = after.get(id)
    if (now !== undefined) after.set(id, Money.add(now, by))
  }
  return after
}
const passed = (k: Known, taken: Taken, from: Account, to: Account | undefined): Known => ({
  ...k,
  balances: changed(k.balances, [[from.id, Money.negate(taken.gross)], ...(to ? [[to.id, net(taken)] as const] : [])])
})
const withItems = (k: Known, ...items: ReadonlyArray<ForecastItem | undefined>): Known => ({
  ...k, items: [...k.items, ...items.filter((i) => i !== undefined)]
})

const taxNote = (t: Taken): string | undefined =>
  t.held > 0 ? `${Money.formatMoney(t.gross)} less tax held back` : undefined

/** The tax kept from a withdrawal, listed beside it. */
const taxItem = (plan: Plan, taken: Taken, item: ForecastItem): ForecastItem | undefined =>
  taken.held === 0 ? undefined : {
    id: `held|${item.id}`,
    day: item.day,
    nominal: item.nominal,
    name: "Tax held back",
    detail: `On ${item.name}`,
    account: item.account,
    amount: Money.negate(taken.held),
    category: plan.taxCategory,
    source: { kind: "taxHeldBack", from: item.id },
    isEstimate: true,
    isTransfer: false,
    isLate: false
  }

// ── The steps ───────────────────────────────────────────────────────────────────────────────────────────────────────

const applyScheduled: Step = (plan, day, k) => {
  const changes = plan.changes.get(day)
  return changes ? { ...k, balances: changed(k.balances, changes) } : k
}

/** Your own transfer brings what's left after tax, and no more into a loan than what's owed on it. */
const transfer = (k: Known, wanted: Cents, from: Account, to: Account | undefined): Taken & { readonly paysOff: boolean } => {
  const owed = to?.kind === "loan" ? Math.max(0, -held(k, to)) : Infinity
  if (owed === 0) return { ...nothing, paysOff: false }
  const asked = take(wanted, from, to, held(k, from))
  return net(asked) > owed
    ? { ...pay(Money.cents(owed), from, to, held(k, from)), paysOff: true }
    : { ...asked, paysOff: false }
}

const settleTransfer = (plan: Plan, k: Known, item: ForecastItem, from: Account, to: Account | undefined): Known => {
  const taken = transfer(k, Money.negate(item.amount), from, to)
  if (net(taken) <= 0) return k
  const settled: ForecastItem = {
    ...item,
    amount: Money.negate(net(taken)),
    detail: joined(taken.paysOff ? "Final payment" : item.detail, taken.isCut ? `What's left in ${from.name}` : undefined, taxNote(taken))
  }
  return withItems(passed(k, taken, from, to), settled, taxItem(plan, taken, settled))
}

/** What has left another account already. A loan takes no more of it than what's owed. */
const land = (k: Known, item: ForecastItem, to: Account): Known => {
  const amount = Money.cents(Math.min(-item.amount, Math.max(0, -held(k, to))))
  return amount === 0 ? k : withItems(
    { ...k, balances: changed(k.balances, [[to.id, amount]]) },
    { ...item, amount: Money.negate(amount) }
  )
}

/** A bill, a card or the mortgage has to be paid in full: by another account when its own can't, all of it. */
const settleBill = (plan: Plan, k: Known, item: ForecastItem, from: Account, to: Account | undefined): Known => {
  const wanted = Money.negate(item.amount)
  const taken = pay(wanted, from, to, held(k, from))
  if (net(taken) === wanted) {
    const settled = { ...item, detail: joined(item.detail, taxNote(taken)) }
    return withItems(passed(k, taken, from, to), settled, taxItem(plan, taken, settled))
  }
  const other = plan.standIn
  if (!other) return { ...k, isShort: true }
  return withItems(
    passed(k, { ...nothing, gross: wanted }, other, to),
    { ...item, account: other.id, detail: joined(item.detail, `${from.name} can't pay it`) }
  )
}

const settleSetAside: Step = (plan, day, k) =>
  (plan.setAside.get(day) ?? []).reduce((so, item) => {
    const from = plan.accounts.get(item.account)
    const to = item.to === undefined ? undefined : plan.accounts.get(item.to)
    if (item.hasLeft) return to ? land(so, item, to) : so
    if (!from) return so
    return item.isTransfer && item.source.kind === "scheduled"
      ? settleTransfer(plan, so, item, from, to)
      : settleBill(plan, so, item, from, to)
  }, k)

/**
 * Everything in an account goes, with the month's growth so far, so nothing's left to be paid in at month end. Into a loan
 * goes only what's owed on it.
 */
const moveWholeBalances: Step = (plan, day, k) =>
  plan.wholeTransfers.reduce((so, { due, from, item, to }) => {
    const nominal = due.get(day), all = held(so, from)
    if (nominal === undefined || all <= 0) return so
    const taken = transfer(so, all, from, to)
    if (taken.gross === 0) return so
    const isAll = taken.gross === all
    const isSkipped = plan.isSkippedOn(item.id, nominal)
    const moved: ForecastItem = {
      id: `${item.id}|${Days.toIso(nominal)}`,
      day,
      nominal,
      name: item.name,
      detail: joined(isAll ? `Everything in ${from.name}` : `What's left on ${to.name}`, isSkipped ? undefined : taxNote(taken)),
      account: from.id,
      amount: Money.negate(isSkipped ? taken.gross : net(taken)),
      to: to.id,
      category: item.category,
      source: { kind: "scheduled", item: item.id },
      isEstimate: true,
      isTransfer: true,
      isLate: false
    }
    if (isSkipped) return { ...so, skipped: [...so.skipped, moved] }
    const building = !isAll ? so.building : new Map(so.building)
      .set(to.id, (so.building.get(to.id) ?? 0) + (so.building.get(from.id) ?? 0))
      .set(from.id, 0)
    return withItems({ ...passed(so, taken, from, to), building }, moved, taxItem(plan, taken, moved))
  }, k)

/** Interest and growth build up on what's there at the end of each day, and are paid on the month's last. */
const growBalances: Step = (plan, day, k) => {
  const { month, year } = Days.civil(day)
  const isMonthEnd = day === Days.lastOfMonth(year, month)
  const building = new Map(k.building)
  const paid = plan.growing.flatMap(({ account, daily }) => {
    const so = (building.get(account.id) ?? 0) + daily * Math.max(held(k, account), 0)
    building.set(account.id, isMonthEnd ? 0 : so)
    const amount = isMonthEnd ? Money.rounded(so) : Money.zero
    return amount === 0 ? [] : [growthItem(account, day, amount, plan.scenario, plan.interestCategory)]
  })
  return withItems({ ...k, building, balances: changed(k.balances, paid.map((i) => [i.account, i.amount])) }, ...paid)
}

/**
 * The day's steps, in the one order that's right. What a retirement plan does has its place here and isn't built yet:
 * last year's tax before everything, the home sale with what's scheduled, benefits and each year's minimum after whole
 * balances, then transfers as needed, which look at the month ahead once the day's other money is in.
 */
export const steps: ReadonlyArray<Step> = [applyScheduled, settleSetAside, moveWholeBalances, growBalances]

export const runDay: Step = (plan, day, k) =>
  steps.reduce<Known>((so, step) => step(plan, day, so), { ...k, items: [], skipped: [], isShort: false })

/** Whether an item waits for its day: what's in an investment, or left on a loan, isn't known before. */
export const isSetAside = (item: ForecastItem, accounts: ReadonlyMap<AccountId, Account>): boolean => {
  const from = accounts.get(item.account)
  const to = item.to === undefined ? undefined : accounts.get(item.to)
  return item.amount < 0 && from !== undefined && ((stopsAtZero(from) && !item.hasLeft) || to?.kind === "loan")
}

/** Who pays a bill another account can't: a chequing account first, else any cash that can go below zero. */
export const standInAmong = (accounts: ReadonlyArray<Account>): Account | undefined => {
  const able = accounts.filter((a) => isCash(a) && !stopsAtZero(a))
  return able.find((a) => a.kind === "chequing") ?? able[0]
}

export const growingAmong = (accounts: ReadonlyArray<Account>, scenario: RateScenario): Plan["growing"] =>
  accounts.flatMap((account) => {
    const daily = dailyGrowth(account, scenario)
    return daily === 0 ? [] : [{ account, daily }]
  })
