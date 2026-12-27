import { type AccountId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { type Account, isCash, type RateScenario } from "../ledger/index.ts"
import { dailyGrowth, growthItem } from "./growth.ts"
import { type ForecastItem, joined } from "./item.ts"
import { changed, held, type Known, limitsFor, moved, type OpenTransfer, type Plan, type Step, withItems, yearsAfter } from "./known.ts"
import { net, nothing, pay, stopsAtZero, take, type Taken } from "./money-out.ts"
import { moveAsNeeded, payFromPlan, sellHome, settleLastYear, startYear, tellShort } from "./plan-days.ts"

/*
 * One day of the forecast. Each step takes what's known so far and gives what's known after it; nothing else changes.
 * What a day does depends on the balances it finds, so the days can only be worked out in order.
 */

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

/** What's scheduled, and last year's tax on the day it's due. */
const applyScheduled: Step = (plan, day, k) => {
  const changes = plan.changes.get(day), so = changes ? { ...k, balances: changed(k.balances, changes) } : k, tax = k.taxDue
  return tax?.day === day ? withItems({ ...so, taxDue: undefined, balances: changed(so.balances, [[tax.account, tax.amount]]) }, tax) : so
}

/** Your own transfer brings what's left after tax, and no more into a loan than what's owed on it. */
export const transfer = (k: Known, wanted: Cents, from: Account, to: Account | undefined): Taken & { readonly paysOff: boolean } => {
  const owed = to?.kind === "loan" ? Math.max(0, -held(k, to)) : Infinity
  if (owed === 0) return { ...nothing, paysOff: false }
  const limits = limitsFor(k, from), asked = take(wanted, from, to, held(k, from), limits)
  return net(asked) > owed
    ? { ...pay(Money.cents(owed), from, to, held(k, from), limits), paysOff: true }
    : { ...asked, paysOff: false }
}

const cutBecause = ({ cut }: Taken, from: Account): string | undefined =>
  cut === "empty" ? `What's left in ${from.name}` : cut === "yearlyMaximum" ? "Cut to what's left of the LIF's yearly maximum" : undefined

const settleTransfer = (plan: Plan, day: Day, k: Known, item: ForecastItem, from: Account, to: Account | undefined): Known => {
  const taken = transfer(k, Money.negate(item.amount), from, to), announced = plan.retirement?.announced.get(item.id)
  if (net(taken) <= 0) return { ...k, years: yearsAfter(k, taken, from, announced) }
  const settled: ForecastItem = {
    ...item,
    amount: Money.negate(net(taken)),
    detail: joined(taken.paysOff ? "Final payment" : item.detail, cutBecause(taken, from), taxNote(taken))
  }
  return withItems(moved(plan, day, k, taken, from, to, announced), settled, taxItem(plan, taken, settled))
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
const settleBill = (plan: Plan, day: Day, k: Known, item: ForecastItem, from: Account, to: Account | undefined): Known => {
  const wanted = Money.negate(item.amount)
  const taken = pay(wanted, from, to, held(k, from), limitsFor(k, from)), announced = plan.retirement?.announced.get(item.id)
  if (net(taken) === wanted) {
    const settled = { ...item, detail: joined(item.detail, taxNote(taken)) }
    return withItems(moved(plan, day, k, taken, from, to, announced), settled, taxItem(plan, taken, settled))
  }
  const other = plan.standIn, without = { ...k, years: yearsAfter(k, nothing, from, announced) }
  if (!other) return { ...without, isShort: true }
  return withItems(
    { ...without, balances: changed(k.balances, [[other.id, item.amount], ...(to ? [[to.id, wanted] as const] : [])]) },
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
      ? settleTransfer(plan, day, so, item, from, to)
      : settleBill(plan, day, so, item, from, to)
  }, k)

/**
 * A transfer whose size is known now that it's due, and what left for it: as much as can go. A skipped one is listed with what
 * it would have moved, and the money stays.
 */
export const makeOpenTransfer = (
  plan: Plan, day: Day, k: Known, { due, from, item, to }: OpenTransfer, wanted: Cents, whatFor: (gross: Cents) => string
): readonly [Known, Cents] => {
  const nominal = due.get(day)
  if (nominal === undefined) return [k, Money.zero]
  const taken = transfer(k, wanted, from, to)
  if (taken.gross <= 0) return [k, Money.zero]
  const isSkipped = plan.isSkippedOn(item.id, nominal)
  const made: ForecastItem = {
    id: `${item.id}|${Days.toIso(nominal)}`,
    day,
    nominal,
    name: item.name,
    detail: joined(whatFor(taken.gross), isSkipped ? undefined : taxNote(taken)),
    account: from.id,
    amount: Money.negate(isSkipped ? taken.gross : net(taken)),
    to: to.id,
    category: item.category,
    source: { kind: "scheduled", item: item.id },
    isEstimate: true,
    isTransfer: true,
    isLate: false
  }
  return isSkipped ? [{ ...k, skipped: [...k.skipped, made] }, Money.zero]
    : [withItems(moved(plan, day, k, taken, from, to), made, taxItem(plan, taken, made)), taken.gross]
}

/**
 * Everything in an account goes, with the month's growth so far, so nothing's left to be paid in at month end. Into a loan
 * goes only what's owed on it, and out of a LIF only what the year still allows.
 */
const moveWholeBalances: Step = (plan, day, k) =>
  plan.wholeTransfers.reduce((so, transfer) => {
    const { from, to } = transfer, all = held(so, from)
    if (all <= 0) return so
    const [after, gross] = makeOpenTransfer(plan, day, so, transfer, all, (gross) =>
      gross === all ? `Everything in ${from.name}` : to.kind === "loan" ? `What's left on ${to.name}` : `What's left of ${from.name}'s yearly maximum`)
    if (gross !== all) return after
    return { ...after, building: new Map(after.building)
      .set(to.id, (so.building.get(to.id) ?? 0) + (so.building.get(from.id) ?? 0))
      .set(from.id, 0) }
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

/** What moves an account whatever the comfortable amount is: what a transfer made as needed looks ahead at. */
const known: ReadonlyArray<Step> = [startYear, applyScheduled, sellHome, settleSetAside, moveWholeBalances, payFromPlan(taxItem)]

/**
 * The day's steps, in the one order that's right. Last year's tax is worked out before everything. Benefits and each year's
 * minimum come after whole balances, and transfers as needed look at the month ahead once the day's other money is in.
 */
const steps: ReadonlyArray<Step> = [settleLastYear, ...known, moveAsNeeded(known, makeOpenTransfer), tellShort, growBalances]

export const runDay: Step = (plan, day, k) =>
  steps.reduce<Known>((so, step) => step(plan, day, so), { ...k, items: [], skipped: [], isShort: false })

/** Whether an item waits for its day: what's in an investment, or left on a loan, isn't known before. */
export const isSetAside = (item: ForecastItem, accounts: ReadonlyMap<AccountId, Account>): boolean => {
  const from = accounts.get(item.account)
  const to = item.to === undefined ? undefined : accounts.get(item.to)
  return item.amount < 0 && from !== undefined && ((stopsAtZero(from) && !item.hasLeft) || to?.kind === "loan")
}

/** Who pays a bill another account can't: the plan's everyday account, a chequing account, else any cash that can go below zero. */
export const standInAmong = (accounts: ReadonlyArray<Account>, everyday?: Account): Account | undefined => {
  const able = accounts.filter((a) => isCash(a) && !stopsAtZero(a))
  return able.find((a) => a.id === everyday?.id) ?? able.find((a) => a.kind === "chequing") ?? able[0]
}

export const growingAmong = (accounts: ReadonlyArray<Account>, scenario: RateScenario): Plan["growing"] =>
  accounts.flatMap((account) => {
    const daily = dailyGrowth(account, scenario)
    return daily === 0 ? [] : [{ account, daily }]
  })
