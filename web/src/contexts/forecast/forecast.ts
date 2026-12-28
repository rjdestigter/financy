import { type AccountId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { DayToDay } from "../budgeting/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import {
  type Account, balancesOn, type CategoryRole, type Ledger, type RateScenario, register, type RegisterRow, settledCount
} from "../ledger/index.ts"
import { type Mortgage, payoffSchedule, type PayoffSchedule, splitter } from "../mortgage/index.ts"
import { occurrences, type ScheduledItem, type Settlements, settlements } from "../scheduling/index.ts"
import { alreadyPaidOn, movesOnto, type PaidCard, paidCard, paymentsOf, statementDays } from "./card-payments.ts"
import { growingAmong, isSetAside, runDay, standInAmong } from "./day.ts"
import { growthSoFar } from "./growth.ts"
import { type ForecastItem, inForecastOrder } from "./item.ts"
import type { Balances, Known, OpenTransfer, Plan, Retirement } from "./known.ts"
import { isTaxed, wayOut } from "./money-out.ts"
import { type PlanAhead, planIncomes, proceedsOf, rentAfter, type SaleAhead, saleAhead } from "./plan-ahead.ts"
import { birthOf, firstMinimumYear, holderOf } from "../retirement/index.ts"
import { type Incomes, incomesOf, ofPlanItem, ofWork, testIncome } from "./years-income.ts"
import { spentByPlan } from "./spent-by-plan.ts"
import { balanceCounts, hasEnded, lateFor, type Scheduled, scheduled, type ScheduledContext, type SizeOf, unrecorded } from "./scheduled.ts"

export interface ForecastInput {
  readonly today: Day
  readonly through: Day
  readonly ledger: Ledger
  readonly items: ReadonlyArray<ScheduledItem>
  readonly mortgage?: Mortgage | undefined
  readonly calendar: BusinessCalendar
  /** A year, for a rise with no rate of its own. */
  readonly inflation: number
  readonly scenario: RateScenario
  readonly sizeOf?: SizeOf | undefined
  /** How everyday spending goes, given what's scheduled. Undefined when no budget says: the spending estimates are what's spent. */
  readonly dayToDay?: ((expected: ReadonlyArray<ForecastItem>) => DayToDay | undefined) | undefined
  readonly retirement?: PlanAhead | undefined
}

/** What's expected of the household's money, day by day. Worked out each time and never saved. */
export interface Forecast {
  readonly today: Day
  readonly through: Day
  readonly items: ReadonlyArray<ForecastItem>
  /** Each account's balance at the end of each day, today first. */
  readonly daily: ReadonlyMap<AccountId, ReadonlyArray<Cents>>
  readonly skipped: ReadonlyArray<ForecastItem>
  /** Scheduled lately and already in a balance. A card's payment that `hasLeft` is in the payer's, so the card owes less by it from that day. */
  readonly inBalance: ReadonlyArray<ForecastItem>
  /** Days something had to be paid and no account could, or with a plan, on which all there is to spend is gone. */
  readonly shortDays: ReadonlyArray<Day>
  readonly payoff: PayoffSchedule | undefined
  /** The budget it follows for everyday spending. */
  readonly dayToDay: DayToDay | undefined
}

/** A card before the card it's paid from, whose own payments then cover that too. Two that pay each other stay as they are. */
const inPaymentOrder = (cards: ReadonlyArray<PaidCard>): ReadonlyArray<PaidCard> => {
  const byId = new Map(cards.map((c) => [c.card.id, c]))
  const cardsBehind = (c: PaidCard, seen: ReadonlyArray<PaidCard> = []): number => {
    const payer = byId.get(c.payer)
    return payer === undefined || seen.includes(payer) ? seen.length : cardsBehind(payer, [...seen, c])
  }
  return cards.toSorted((a, b) => cardsBehind(b) - cardsBehind(a))
}

/** Every card's payments, one card after another: a card paid from another card sees that card's payments too. */
const withCardPayments = (
  input: ForecastInput, c: ScheduledContext, known: Scheduled, start: Balances
): { readonly items: ReadonlyArray<ForecastItem>; readonly inBalance: ReadonlyArray<ForecastItem>; readonly start: Balances } => {
  const { ledger, through, today } = input
  const cards = inPaymentOrder(ledger.accounts.flatMap((a) => paidCard(a) ?? []).filter((p) => c.accounts.has(p.payer)))
  if (cards.length === 0) return { items: known.items, inBalance: known.inBalance, start }
  const later = creditsPastEnd(input, c)
  const charges = countedCharges(input, c, cards)
  const names = new Map(input.items.map((i) => [i.id, i.name]))
  return cards.reduce((so, paid) => {
    const { card } = paid
    const all = paymentsOf(paid, so.start.get(card.id) ?? Money.zero, movesOnto(card.id, [...so.items, ...later]), {
      today, through, calendar: input.calendar,
      recorded: c.rows.filter((r) => r.account === card.id),
      counted: charges.filter((i) => i.account === card.id),
      nameOf: (key) => names.get(key.item)
    }).map((item) => ({ item, paidOn: alreadyPaidOn(item, card, c.accounts.get(item.account), today) }))
    const counted = all.flatMap(({ item, paidOn }) => (paidOn !== undefined && paidOn <= today ? [{ item, paidOn }] : []))
    // The paying account's balance has it, so what's owed on the card is less by it too, unless its balance knows.
    const owedLess = Money.sum(counted.filter((p) => !balanceCounts(card, p.paidOn)).map((p) => Money.negate(p.item.amount)))
    return {
      items: [...so.items, ...all.flatMap(({ item, paidOn }) =>
        paidOn === undefined
          ? [item]
          // It's in a balance dated ahead of today: all the card sees is its arrival, on its own day.
          : paidOn > today && !balanceCounts(card, paidOn)
          ? [{ ...item, day: paidOn, hasLeft: true }]
          : [])],
      inBalance: [...so.inBalance, ...counted.map((p) => ({
        ...p.item, day: p.paidOn, isLate: false, ...(balanceCounts(card, p.paidOn) ? {} : { hasLeft: true })
      }))],
      start: new Map(so.start).set(card.id, Money.add(so.start.get(card.id) ?? Money.zero, owedLess))
    }
  }, { items: known.items, inBalance: known.inBalance, start })
}

/** Charges scheduled on a card since its last statement closed that its known balance has, and that no row shows. */
const countedCharges = (input: ForecastInput, c: ScheduledContext, cards: ReadonlyArray<PaidCard>): ReadonlyArray<ForecastItem> => {
  const closes = new Map(cards.flatMap(({ card, habit }) => {
    if (habit.kind !== "statementInFull") return []
    const days = statementDays(habit.statementDay, habit.dueDay)
    return [[card.id, days.closingBefore(days.closingFrom(input.today))] as const]
  }))
  if (closes.size === 0) return []
  const from = Days.addDays(Math.min(...closes.values()) as Day, 1)
  const charges = scheduled({ ...c, from, through: input.today }, {
    items: input.items.filter(({ flow }) => closes.has(flow.kind === "transfer" ? flow.from : flow.account)),
    inflation: input.inflation,
    sizeOf: input.sizeOf
  }).inBalance.filter((i) =>
    i.amount < 0 && !i.isEstimate && i.day > (closes.get(i.account) ?? Infinity))
  return unrecorded(c.rows, charges, (i) => i)
}

/**
 * Credits scheduled onto a card after the end, up to the due day of the last statement closing in the forecast. That
 * payment can be moved back into it, and what it comes to mustn't depend on where the forecast ends.
 */
const creditsPastEnd = (input: ForecastInput, c: ScheduledContext): ReadonlyArray<ForecastItem> => {
  const reach = new Map(input.ledger.accounts.flatMap((a) => {
    const habit = paidCard(a)?.habit
    return habit?.kind === "statementInFull"
      ? [[a.id, statementDays(habit.statementDay, habit.dueDay).creditsReach(input.through)] as const]
      : []
  }))
  const last = Math.max(...reach.values()) as Day
  if (last <= input.through) return []
  const isInReach = (account: AccountId | undefined, day: Day): boolean => day <= (account ? reach.get(account) ?? -Infinity : -Infinity)
  return scheduled({ ...c, from: Days.addDays(input.through, 1), through: last }, {
    items: input.items.filter(({ flow }) => reach.has(flow.kind === "transfer" ? flow.to ?? flow.from : flow.account)),
    inflation: input.inflation,
    sizeOf: input.sizeOf
  }).items.filter((i) => isInReach(i.amount > 0 ? i.account : i.to, i.day))
}

/** Transfers whose size is only known on their day. */
const openTransfers = (sizing: ScheduledItem["sizing"], { calendar, items, through, today }: ForecastInput, c: ScheduledContext, followed: Plan["accounts"]): ReadonlyArray<OpenTransfer> =>
  items.flatMap((item): ReadonlyArray<OpenTransfer> => {
    const { flow } = item
    if (!item.isActive || item.sizing !== sizing || flow.kind !== "transfer" || flow.to === undefined) return []
    const from = followed.get(flow.from), to = followed.get(flow.to)
    if (!from || !to || from === to) return []
    const due = occurrences(item.schedule, today, through, calendar).filter((o) => !hasEnded(c, item.id, o.actual))
    return [{ item, from, to, due: new Map(due.map((o) => [o.actual, o.nominal])) }]
  })

/** What each day changes, whatever the balances are. */
const changesByDay = (items: ReadonlyArray<ForecastItem>): Plan["changes"] => {
  const days = new Map<Day, Map<AccountId, Cents>>()
  const change = (day: Day, account: AccountId, by: Cents): void => {
    const on = days.get(day) ?? new Map<AccountId, Cents>()
    days.set(day, on.set(account, Money.add(on.get(account) ?? Money.zero, by)))
  }
  for (const i of items) {
    if (!i.hasLeft) change(i.day, i.account, i.amount)
    if (i.to !== undefined) change(i.day, i.to, Money.negate(i.amount))
  }
  return days
}

/** What's owed on the mortgage at the end of each day, straight from its own schedule: nothing once the home's sold. */
const mortgageDaily = (m: Mortgage, { rows }: PayoffSchedule, days: ReadonlyArray<Day>, soldOn: Day | undefined): ReadonlyArray<Cents> => {
  let next = 0, balance = Money.negate(m.balance)
  return days.map((d) => {
    for (; next < rows.length && rows[next]!.day <= d; next += 1) balance = Money.negate(rows[next]!.balance)
    return soldOn !== undefined && d >= soldOn ? Money.zero : balance
  })
}

const settledIn = (input: ForecastInput): Settlements => settlements(settledCount(input.ledger), input.items)

/** The mortgage's payments are worked out from its terms, so an item that stands for one isn't counted beside it. */
const besideMortgage = ({ items, mortgage }: Pick<ForecastInput, "items" | "mortgage">): ReadonlyArray<ScheduledItem> => {
  const ofMortgage = new Set([mortgage?.paymentRuleID, ...(mortgage?.extras ?? []).map((e) => e.id)])
  return items.filter((i) => !ofMortgage.has(i.id))
}

/** What's known before any day is worked out. */
interface Expected {
  readonly items: ReadonlyArray<ForecastItem>
  readonly skipped: ReadonlyArray<ForecastItem>
  readonly inBalance: ReadonlyArray<ForecastItem>
  readonly start: Balances
  readonly payoff: PayoffSchedule | undefined
  readonly dayToDay: DayToDay | undefined
  readonly incomes: Incomes
}

const expectedIn = (input: ForecastInput, c: ScheduledContext, sale: SaleAhead | undefined): Expected => {
  const { calendar, items, ledger, mortgage, retirement, through, today } = input

  // What's scheduled, the mortgage's payments with it.
  const payoff = mortgage && payoffSchedule(mortgage, calendar)
  const expected = scheduled(c, { items, inflation: input.inflation, sizeOf: input.sizeOf, mortgage: mortgageIn(input, c, payoff) })

  // A budget's day-to-day plans take the place of the spending estimates they stand in for.
  const dayToDay = input.dayToDay?.(expected.items), all = dayToDay ? { ...expected, items: spentByPlan(expected.items, dayToDay) } : expected

  // Cards are paid by habit, from what's on them.
  const { inBalance, items: known, start } = withCardPayments(input, c, all, balancesOn(ledger, today))

  // The plan's income, and rent once the home's sold.
  const planned = retirement ? [...planIncomes(retirement, today, through), ...(sale ? rentAfter(sale, retirement, today, through) : [])] : []
  const incomes = retirement?.everyday ? incomesOf([
    ...planned.flatMap(ofPlanItem),
    ...known.flatMap((i) => {
      const work = retirement.workIncome(i)
      return work ? [ofWork(retirement.plan, work, i.day)] : []
    })
  ]) : new Map()
  return { items: [...known, ...planned].toSorted(inForecastOrder), skipped: expected.skipped, inBalance, start, payoff, dayToDay, incomes }
}

/** The mortgage's payments among what's scheduled through a day. */
const mortgageIn = (input: Pick<ForecastInput, "calendar" | "ledger" | "mortgage">, { rows, through }: ScheduledContext, payoff: PayoffSchedule | undefined) => {
  const { calendar, mortgage } = input, category = roleIn(input)
  return mortgage && payoff && {
    terms: mortgage, schedule: payoff, split: splitter(mortgage, rows, calendar, through), category: category("mortgage"), extraCategory: category("extraMortgage")
  }
}

/** Pay differs from one time to the next, though not by more than this many times. */
const paySwings = 2

/** The row that says nothing of which payment it is and could best be this one: the same amount, or else pay of about its size under the same category. */
const rowOf = (i: ForecastItem, rows: ReadonlyArray<RegisterRow>): RegisterRow | undefined => {
  const near = rows.filter((r) => r.account === i.account && Math.abs(r.day - i.day) <= lateFor).toSorted((a, b) => Math.abs(a.day - i.day) - Math.abs(b.day - i.day))
  const isItsPay = (r: RegisterRow): boolean => r.amount * paySwings >= i.amount && r.amount <= i.amount * paySwings && r.parts.some((p) => p.category === i.category)
  return near.find((r) => r.amount === i.amount) ?? (i.amount > 0 && i.category !== undefined ? near.find(isItsPay) : undefined)
}

/** Statements that stopped longer ago than this say nothing of what's going on now, so a payment isn't waited for that long after them. */
const waitedFor = 62

/**
 * Payments up to today that nobody has seen, from after the last day each account's statements reach: they say nothing of whether it was
 * made, and neither does a balance. Each is on its own day. Those a forecast still has as late are here too.
 */
export const notInYet = (
  given: Pick<ForecastInput, "calendar" | "inflation" | "items" | "ledger" | "mortgage" | "sizeOf" | "today">, statementsThrough: ReadonlyMap<AccountId, Day>
): ReadonlyArray<ForecastItem> => {
  if (statementsThrough.size === 0) return []
  const { calendar, inflation, ledger, mortgage, sizeOf, today } = given, from = Days.addDays([...statementsThrough.values()].reduce(Days.earliest), 1), through = Days.addDays(today, -1)
  if (from > through) return []
  const c: ScheduledContext = { today, from, through, calendar, accounts: new Map(ledger.accounts.map((a) => [a.id, a])), settled: settlements(settledCount(ledger), given.items), rows: register(ledger) }
  const { inBalance, items } = scheduled(c, { items: besideMortgage(given), inflation, sizeOf, mortgage: mortgageIn(given, c, mortgage && payoffSchedule(mortgage, calendar)) })
  const unseen = [...items, ...inBalance].flatMap((i) => {
    const day = i.lateSince ?? i.day, known = statementsThrough.get(i.account)
    return i.hasLeft || i.isEstimate || known === undefined || day <= known || day > known + waitedFor ? [] : [{ ...i, day }]
  }).toSorted((a, b) => a.day - b.day)
  // Each row is only ever one payment.
  return unseen.reduce<{ readonly rows: ReadonlyArray<RegisterRow>; readonly left: ReadonlyArray<ForecastItem> }>((so, i) => {
    const row = rowOf(i, so.rows)
    return row === undefined ? { ...so, left: [...so.left, i] } : { ...so, rows: so.rows.filter((r) => r !== row) }
  }, { rows: c.rows.filter((r) => r.day >= from - lateFor && r.posting.settles === undefined), left: [] }).left
}

const roleIn = ({ ledger }: Pick<ForecastInput, "ledger">) => (role: CategoryRole) => ledger.categories.find((c) => c.role === role)?.id

/**
 * What each of your own withdrawals is counted on for, toward its year's minimum: the forecast's own, and the ones after its end in
 * the same year. A loan takes no more than what will be left on it.
 */
const ownWithdrawals = (input: ForecastInput, c: ScheduledContext, waiting: ReadonlyArray<ForecastItem>, start: Balances): Pick<Retirement, "announced" | "planned"> => {
  const { items, inflation, sizeOf, through } = input, accountOf = (id: AccountId | undefined) => (id === undefined ? undefined : c.accounts.get(id))
  const isOwn = (from: AccountId, to: AccountId | undefined): boolean => {
    const account = accountOf(from)
    return account !== undefined && isTaxed(account) && wayOut(account, accountOf(to)) === "withdrawal"
  }
  const after = scheduled({ ...c, from: Days.addDays(through, 1), through: Days.day(Days.civil(through).year, 12, 31) }, {
    items: items.filter(({ flow }) => flow.kind === "transfer" ? isOwn(flow.from, flow.to) : flow.kind === "expense" && isOwn(flow.account, undefined)), inflation, sizeOf
  }).items.toSorted((a, b) => a.day - b.day)
  const owed = new Map(input.ledger.accounts.flatMap((a) => (a.kind === "loan" ? [[a.id, Math.max(0, -(start.get(a.id) ?? 0))] as const] : [])))
  const all = [...waiting, ...after].map((item) => {
    const left = item.to === undefined ? undefined : owed.get(item.to), gross = Money.cents(Math.min(-item.amount, left ?? Infinity))
    if (item.to !== undefined && left !== undefined) owed.set(item.to, left - gross)
    return { item, gross }
  }).filter(({ item }) => !item.hasLeft && isOwn(item.account, item.to))
  return {
    announced: new Map(all.map(({ gross, item }) => [item.id, gross])),
    planned: new Map([...Map.groupBy(all, ({ item }) => Days.civil(item.day).year)].map(([year, its]) =>
      [year, new Map([...Map.groupBy(its, ({ item }) => item.account)].map(([id, of]) => [id, Money.sum(of.map((x) => x.gross))]))]))
  }
}

/** Kinds of account that spending can come out of. */
const spent: ReadonlySet<Account["kind"]> = new Set<Account["kind"]>(["chequing", "savings", "cash", "investment", "creditCard"])

/** The household's money from today through a day. The same input always gives the same forecast. */
export const forecast = (given: ForecastInput): Forecast => {
  const input = { ...given, items: besideMortgage(given) }
  const { ledger, mortgage, retirement: ahead, scenario, through, today } = input
  const accounts = new Map(ledger.accounts.map((a) => [a.id, a]))
  // A skip of the mortgage's payment is kept with the item that stands for it.
  const settled = settledIn(given), sale = ahead && saleAhead(ahead, accounts, today)
  const contextTo = (end: Day): ScheduledContext => ({
    today, through: end, calendar: input.calendar, accounts, settled, rows, ends: sale && { from: sale.day, items: sale.stops }
  })
  const rows = register(ledger), context = contextTo(through)
  const { dayToDay, inBalance, incomes, items: ordered, payoff, skipped, start } = expectedIn(input, context, sale)

  // Then a day at a time. The mortgage follows its own schedule.
  const followed = new Map(ledger.accounts.filter((a) => a.kind !== "mortgage").map((a) => [a.id, a]))
  const isWaiting = (i: ForecastItem): boolean => isSetAside(i, followed)
  const waiting = ordered.filter(isWaiting), growing = growingAmong([...followed.values()], scenario), category = roleIn(input)

  // GIS goes by all of next year's income as scheduled, also when this forecast ends before next year does.
  const firstTest = ({ benefits, plan }: PlanAhead): Retirement["firstTest"] => {
    const year = Days.civil(today).year + 1, end = Days.day(year, 12, 31)
    return testIncome(through < end && benefits.some((b) => b.oas(through) > 0) ? expectedIn({ ...input, through: end }, contextTo(end), sale).incomes : incomes, year, plan, today)
  }
  const retirement: Retirement | undefined = ahead && {
    ...ahead,
    sale: sale && { day: sale.day, home: sale.home, at: (price) => proceedsOf(sale, price, payoff, mortgage?.balance ?? Money.zero) },
    taxed: [...followed.values()].filter(isTaxed).map((account) => ({
      account, minimumFrom: firstMinimumYear(account.registration, birthOf(ahead.plan, holderOf(ahead.plan, account.owner)), today)
    })),
    ...ownWithdrawals(input, context, waiting, start),
    firstTest: firstTest(ahead),
    toSpend: [...followed.values()].filter((a) => spent.has(a.kind) && a.registration !== "lira")
  }
  const plan: Plan = {
    today,
    through,
    accounts: followed,
    changes: changesByDay(ordered.filter((i) => !isWaiting(i))),
    setAside: Map.groupBy(waiting, (i) => i.day),
    wholeTransfers: openTransfers("wholeBalance", input, context, followed),
    asNeeded: openTransfers("asNeeded", input, context, followed).filter(({ from, to }) => [from.id, to.id].some((id) => id === ahead?.everyday?.id)),
    isSkippedOn: settled.isSkippedOn,
    standIn: standInAmong([...followed.values()], ahead?.everyday),
    growing,
    scenario,
    interestCategory: category("interest"),
    taxCategory: category("incomeTax"),
    retirement
  }
  const days = Array.from({ length: through - today + 1 }, (_, i) => Days.addDays(today, i))
  let now: Known = {
    balances: new Map([...followed.keys()].map((id) => [id, start.get(id) ?? Money.zero])),
    building: new Map(growing.map(({ account, daily }) =>
      [account.id, growthSoFar(account, daily, start.get(account.id) ?? Money.zero, today)])),
    years: new Map(), incomes, taxDue: undefined,
    items: [], skipped: [], isShort: false
  }
  const run = days.map((day) => (now = runDay(plan, day, now)))

  return {
    today,
    through,
    items: [...ordered.filter((i) => !isWaiting(i)), ...run.flatMap((k) => k.items)].toSorted(inForecastOrder),
    daily: new Map([
      ...[...followed.keys()].map((id) => [id, run.map((k) => k.balances.get(id) ?? Money.zero)] as const),
      ...(mortgage && payoff ? [[mortgage.accountID, mortgageDaily(mortgage, payoff, days, sale?.day)] as const] : [])
    ]),
    skipped: [...skipped, ...run.flatMap((k) => k.skipped)].toSorted(byDayThenName),
    inBalance,
    shortDays: days.filter((_, i) => run[i]?.isShort),
    payoff,
    dayToDay
  }
}

const byDayThenName = (a: ForecastItem, b: ForecastItem): number =>
  a.day - b.day || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0)
