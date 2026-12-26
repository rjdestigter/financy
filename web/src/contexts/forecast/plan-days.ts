import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import {
  ageOn, birthOf, gis, holderOf, partnersOwn, payLeftOut, payLeftOutInAlberta, type Pensioners, type Person, pricesOn, provincialSupplement, yearlyMaximum, yearlyMinimum
} from "../retirement/index.ts"
import { type ForecastItem, joined } from "./item.ts"
import { changed, held, type Known, limitsFor, moved, type OpenTransfer, type Plan, type Retirement, type Step, withItems } from "./known.ts"
import { net, reachable, spendable, take, type Taken } from "./money-out.ts"
import { planItem } from "./plan-ahead.ts"
import { dueBy } from "./year-limits.ts"
import { owedFor, testIncome } from "./years-income.ts"

/* What the retirement plan does on a day. Without one, none of these change anything. */

const isNewYear = (day: Day): boolean => {
  const { day: date, month } = Days.civil(day)
  return month === 1 && date === 1
}
const share = (balance: Cents, of: number): Cents => Money.rounded(Math.max(balance, 0) * of)

/** Each year's minimum and maximum, by what's in the account as the year starts and its owner's age then. This year's minimum may be taken already. */
export const startYear: Step = (plan, day, k) => {
  const r = plan.retirement
  if (!r || (day !== plan.today && !isNewYear(day))) return k
  const { year } = Days.civil(day), planned = r.planned.get(year)
  return { ...k, years: new Map(r.taxed.map(({ account, minimumFrom }) => {
    const age = ageOn(birthOf(r.plan, holderOf(r.plan, account.owner)), day), balance = held(k, account)
    const hasMinimum = minimumFrom !== undefined && year >= minimumFrom && day > plan.today
    return [account.id, {
      minimum: hasMinimum ? share(balance, yearlyMinimum(age)) : Money.zero,
      maximum: account.registration === "lif" ? share(balance, yearlyMaximum(age)) : undefined,
      out: Money.zero, planned: planned?.get(account.id) ?? Money.zero, plannedOut: Money.zero
    }] as const
  })) }
}

/** The least that's worth settling, or moving. */
const aDollar = 100

/** Last year's tax, less what was kept from withdrawals, is known once the year's over. It's settled on April 30. */
export const settleLastYear: Step = (plan, day, k) => {
  const r = plan.retirement
  if (!r?.everyday || !isNewYear(day)) return k
  const year = Days.civil(day).year - 1, owed = owedFor(year, k.incomes, r.plan, r.taxOn, plan.today)
  return Math.abs(owed) < aDollar ? k : {
    ...k, taxDue: planItem(`tax|${year}`, { kind: "yearsTax", year }, Days.day(year + 1, 4, 30), {
      name: owed > 0 ? `Income tax owing for ${year}` : `Tax refund for ${year}`,
      detail: "The year's tax on your income beyond pay from a job, less what was held back, from your retirement plan",
      account: r.everyday.id, amount: Money.negate(owed), category: plan.taxCategory
    })
  }
}

const wholeDollars = (c: Cents): string => Money.formatMoney(c, { decimals: false })

/** The home's value goes, and what's left after costs and the mortgage arrives. Nothing's taxed. */
export const sellHome: Step = (plan, day, k) => {
  const r = plan.retirement, sale = r?.sale
  if (!sale || sale.day !== day) return k
  const price = held(k, sale.home), into = r.proceedsInto
  if (price <= 0) return k
  const { costs, owed, proceeds } = sale.at(price)
  return withItems(
    {
      ...k, building: new Map(k.building).set(sale.home.id, 0),
      balances: changed(k.balances, [[sale.home.id, Money.negate(price)], ...(into ? [[into.id, proceeds] as const] : [])])
    },
    planItem("homeSold", { kind: "homeSold" }, day, { name: "Home sold", detail: "From your retirement plan", account: sale.home.id, amount: Money.negate(price) }),
    into && proceeds > 0 ? planItem("homeProceeds", { kind: "homeProceeds" }, day, {
      name: "Home sale", account: into.id, amount: proceeds,
      detail: `Sold for ${wholeDollars(price)}, less ${wholeDollars(costs)} in costs${owed > 0 ? ` and ${wholeDollars(owed)} left on the mortgage` : ""}`
    }) : undefined
  )
}

/** GIS and what a province adds, by the income of the year before: next year's as scheduled, until there's a whole year in the forecast. */
const supplementsOn = (plan: Plan, r: Retirement, day: Day, k: Known): ReadonlyArray<ForecastItem> => {
  const date = Days.civil(day), { everyday } = r
  if (!everyday || date.day !== 27) return []
  const receiving = r.benefits.filter((b) => b.oas(day) > 0)
  if (receiving.length === 0) return []
  const before = date.year - 1, tests = before <= Days.civil(plan.today).year ? r.firstTest : testIncome(k.incomes, before, r.plan, plan.today)
  const together = (leftOut: (pay: number) => number): number => Math.max(0, r.benefits.reduce((sum, { who }) => sum + tests[who].net - leftOut(tests[who].pay), 0))
  const income = together(payLeftOut), who: Pensioners = r.benefits.length === 1 ? "single" : receiving.length === 2 ? "both" : "one"
  const federal = gis(income, who), added = provincialSupplement({ province: r.province, who, income, incomeInAlberta: together(payLeftOutInAlberta), gis: federal })
  const paid = (kind: "gis" | "supplement", to: Person, name: string, monthly: number): ReadonlyArray<ForecastItem> => {
    const amount = Money.rounded(monthly * 100 * pricesOn(r.plan, plan.today, day))
    return amount <= 0 ? [] : [planItem(`${kind}|${to}`, { kind, who: to }, day, {
      name: to === "partner" ? partnersOwn(r.plan, name) : name, account: everyday.id, amount, category: r.otherIncome,
      detail: "Not taxed; by the year before's income, from your retirement plan"
    })]
  }
  return receiving.flatMap((b) => [...paid("gis", b.who, "GIS", federal), ...(added ? paid("supplement", b.who, added.name, added.monthly) : [])])
}

/** A twelfth of the year's minimum a month, on the plan's day, so all of it is out by December. */
const drawMinimums = (taxItem: TaxItem, plan: Plan, r: Retirement, day: Day, k: Known): Known => {
  const { day: date, month } = Days.civil(day), { everyday } = r
  if (!everyday || date !== Math.min(Math.max(r.plan.moves?.day ?? 1, 1), 28)) return k
  return r.taxed.reduce((so, { account }) => {
    const year = so.years.get(account.id), due = Money.cents(year && account.id !== everyday.id ? Math.min(dueBy(year, month), held(so, account)) : 0)
    if (due <= 0) return so
    const taken = take(due, account, everyday, held(so, account), limitsFor(so, account))
    if (taken.gross <= 0) return so
    const drawn = planItem(`minimum|${account.id}`, { kind: "minimum" }, day, {
      name: `${account.name} withdrawal`, account: account.id, amount: Money.negate(net(taken)), to: everyday.id,
      detail: joined("Part of the year's minimum, from your retirement plan", taken.held > 0 ? `${Money.formatMoney(taken.gross)} less tax held back` : undefined)
    })
    return withItems(moved(plan, day, so, taken, account, everyday), drawn, taxItem(plan, taken, drawn))
  }, k)
}

type TaxItem = (plan: Plan, taken: Taken, item: ForecastItem) => ForecastItem | undefined

/** Supplements and yearly minimums, into the everyday account. */
export const payFromPlan = (taxItem: TaxItem): Step => (plan, day, k) => {
  const r = plan.retirement
  if (!r) return k
  const supplements = supplementsOn(plan, r, day, k)
  const paid = supplements.length === 0 ? k : withItems({ ...k, balances: changed(k.balances, supplements.map((i) => [i.account, i.amount])) }, ...supplements)
  return drawMinimums(taxItem, plan, r, day, paid)
}

type MakeOpenTransfer = (plan: Plan, day: Day, k: Known, transfer: OpenTransfer, wanted: Cents, whatFor: (gross: Cents) => string) => readonly [Known, Cents]

/**
 * Transfers as needed. Each looks at the month ahead in the everyday account, worked out the way the days themselves will be but
 * for other such transfers, and brings its lowest point to the comfortable amount, or takes what's above it.
 */
export const moveAsNeeded = (ahead: ReadonlyArray<Step>, makeOpenTransfer: MakeOpenTransfer): Step => (plan, day, k) => {
  const r = plan.retirement, everyday = r?.everyday
  if (!r || !everyday) return k
  const monthAhead = Math.min(plan.through, Days.addMonths(day, 1) - 1)
  const lowest = (from: Known): Cents => {
    let low = held(from, everyday), so = from
    for (let next = Days.addDays(day, 1); next <= monthAhead; next = Days.addDays(next, 1)) {
      so = ahead.reduce<Known>((x, step) => step(plan, next, x), { ...so, items: [], skipped: [] })
      low = Money.cents(Math.min(low, held(so, everyday)))
    }
    return low
  }
  return plan.asNeeded.reduce((so, transfer) => {
    if (!transfer.due.has(day)) return so
    const { from, to } = transfer
    const comfortable = Money.rounded((r.plan.moves?.cushion ?? 0) * pricesOn(r.plan, plan.today, day)), low = lowest(so)
    if (to.id !== everyday.id) {
      return low - comfortable < aDollar ? so
        : makeOpenTransfer(plan, day, so, transfer, Money.subtract(low, comfortable), () => `As needed: what's above the comfortable amount in ${everyday.name}`)[0]
    }
    if (comfortable - low < aDollar || held(so, from) <= 0) return so
    const toArrive = (net: Cents): Cents => reachable(net, from, held(so, from), limitsFor(so, from))
    // Taking it uses up the year's minimum and maximum for your own withdrawals ahead, which can then bring in less: again with it
    // taken, until taking more changes nothing.
    const enough = (amount: Cents, tries: number): Cents => {
      if (tries === 0) return amount
      const without = moved(plan, day, so, take(amount, from, everyday, held(so, from), limitsFor(so, from)), from, undefined)
      const more = toArrive(Money.subtract(comfortable, lowest(without)))
      return more > amount ? enough(more, tries - 1) : amount
    }
    return makeOpenTransfer(plan, day, so, transfer, enough(toArrive(Money.subtract(comfortable, low)), 4), () => `As needed: tops up ${everyday.name}`)[0]
  }, k)
}

/** The money's gone on a day that all there is to spend comes to less than nothing. */
export const tellShort: Step = (plan, _, k) => {
  const r = plan.retirement
  return !r || k.isShort ? k
    : { ...k, isShort: r.toSpend.reduce((sum, a) => sum + spendable(held(k, a), limitsFor(k, a)), 0) < 0 }
}
