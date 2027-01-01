import { balanceAt, type Forecast, type ForecastItem, itemsFor, type LowPoint, lowPoint } from "../contexts/forecast/index.ts"
import type { Household } from "../contexts/household/index.ts"
import {
  type Account, balanceOn, type Category, categoryPath, findAccount, isCash, isImported, lineage, type RateScenario, register, type RegisterRow, type RowPart, runsLow, statement
} from "../contexts/ledger/index.ts"
import { type AccountId, type CategoryId, type Cents, type Day, Days, Money, type RowId } from "../shared-kernel/index.ts"
import { colourKey } from "./colour.ts"
import { fold } from "./find.ts"
import { type Choices, choicesFor } from "./dealing.ts"
import { notCounted, outlook } from "./household-forecast.ts"

/*
 * Cash flow: an account's past and future in one list, a month at a time, or what's happened in all of them together. A
 * filter narrows only what has happened. Worked out from the household each time; nothing here is saved.
 */

// ── What's asked for ────────────────────────────────────────────────────────────────────────────────────────────────

export interface PastFilter {
  /** Those inside it too. "none" is what waits to be filed. */
  readonly category?: CategoryId | "none" | undefined
  /** Each word has to be in the name, whatever its capitals or accents. */
  readonly payee: string
  readonly direction: "both" | "in" | "out"
}
export const noFilter: PastFilter = { payee: "", direction: "both" }

export interface CashFlowChoices {
  /** Missing for every account. */
  readonly account: AccountId | undefined
  /** The last day looked ahead to. */
  readonly through: Day
  /** The first day looked back to. */
  readonly from: Day
  readonly showsTransfers: boolean
  readonly filter: PastFilter
  /** The first day of a month that was asked for, which is there also with nothing in it. */
  readonly month?: Day | undefined
}

// ── What's shown ────────────────────────────────────────────────────────────────────────────────────────────────────

/** Part of a payment, under it. */
export interface ShownPart {
  readonly name: string
  readonly category: string
  readonly amount: Cents
}

interface Shown {
  readonly key: string
  readonly day: Day
  readonly name: string
  readonly detail: string
  readonly isWarning: boolean
  /** Signed for the account it's shown for. */
  readonly amount: Cents
  /** Missing when it's skipped, or when several accounts are shown. */
  readonly balance: Cents | undefined
  readonly isLow: boolean
  /** The colour key of what it was for: missing for a transfer, "" when nothing says. */
  readonly colour: string | undefined
  /** Left out of money in and out. */
  readonly isMove: boolean
}
/** Something that happened. */
export interface PastRow extends Shown {
  readonly kind: "past"
  /** Missing for what no transaction is behind: what was there first, or a difference with a balance set by hand. */
  readonly row: RowId | undefined
  readonly needsCategory: boolean
  readonly isImported: boolean
  readonly parts: ReadonlyArray<ShownPart>
  /** Named when several accounts are shown. */
  readonly accountName: string | undefined
  /** Whether it can go before or after another of its day. Missing when it's the only one, or when the list isn't all there is. */
  readonly canMove?: { readonly up: boolean; readonly down: boolean }
  /** What the other side moved, for a transfer shown once. */
  readonly otherAmount: Cents
}
/** Something that's expected. */
export interface AheadRow extends Shown {
  readonly kind: "ahead"
  readonly item: ForecastItem
  readonly choices: Choices
  readonly isSkipped: boolean
}
export type CashFlowRow = PastRow | AheadRow

export interface Totals {
  readonly moneyIn: Cents
  readonly moneyOut: Cents
  readonly net: Cents
  readonly count: number
}
export interface CashFlowMonth {
  readonly name: string
  /** Its first day. */
  readonly start: Day
  readonly past: ReadonlyArray<PastRow>
  readonly ahead: ReadonlyArray<AheadRow>
  readonly totals: Totals
  /** The totals are of what a filter kept. */
  readonly isFiltered: boolean
  /** What's still to come in it, where the totals leave that out. */
  readonly toCome: Totals | undefined
  /** The balance it ends with. */
  readonly closing: Cents | undefined
  /** Today is in it. */
  readonly isNow: boolean
}

export interface Stat {
  readonly label: string
  readonly value: Cents
  readonly note?: string
  readonly isWarning?: boolean
}

export interface CashFlow {
  readonly account: Account | undefined
  readonly stats: ReadonlyArray<Stat>
  /** Oldest first. */
  readonly months: ReadonlyArray<CashFlowMonth>
  readonly balance: Cents | undefined
  /** The balance without what's due by today and hasn't been recorded, which is the one a bank shows. Missing when nothing is. */
  readonly beforeDue: Cents | undefined
  /** Earlier ones that fit, and the first day of them. */
  readonly older: { readonly count: number; readonly since: Day } | undefined
  /** The categories something here is under, to pick from. */
  readonly categories: ReadonlyArray<{ readonly id: CategoryId; readonly name: string }>
  readonly isFiltered: boolean
  readonly notCounted: ReadonlyArray<string>
  /** Days something has to be paid that no account of the household can. */
  readonly shortDays: ReadonlyArray<Day>
}

// ── The past ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** What of a payment fits: all of it, or the parts under a category. */
interface Fit {
  readonly amount: Cents
  readonly parts: ReadonlyArray<RowPart>
  readonly isWhole: boolean
  readonly isMove: boolean
}

export const isFilterOn = ({ category, direction, payee }: PastFilter): boolean =>
  category !== undefined || direction !== "both" || payee.trim() !== ""

/** What a filter leaves, as in "only what's …". */
export const filterWords = ({ category, direction, payee }: PastFilter, categories: CashFlow["categories"]): string => [
  ...(direction === "both" ? [] : [direction === "in" ? "money in" : "money out"]),
  ...(category === undefined ? [] : [category === "none" ? "in no category" : `in ${categories.find((c) => c.id === category)?.name ?? "one category"}`]),
  ...(payee.trim() === "" ? [] : [`from or to “${payee.trim()}”`])
].join(" ")

/** Tells what of a row fits a filter, or that nothing does. */
const fitting = (filter: PastFilter, categories: ReadonlyArray<Category>) => {
  const up = lineage(categories), words = fold(filter.payee).split(/\s+/).filter((w) => w)
  const isOn = isFilterOn(filter)
  const isUnder = ({ category }: RowPart): boolean =>
    filter.category === "none" ? category === undefined : category !== undefined && up(category).some((c) => c.id === filter.category)
  return (r: RegisterRow): Fit | undefined => {
    if (!isOn) return { amount: r.amount, parts: r.parts, isWhole: true, isMove: r.isMove }
    // What a budget counts as spending, such as a loan's payment, is money out here too.
    const isMove = r.isMove && r.parts.every((p) => p.category === undefined)
    const name = fold(r.payee)
    if (!words.every((w) => name.includes(w))) return undefined
    // A transfer needs no category, so it isn't waiting for one.
    const parts = filter.category === undefined ? r.parts : filter.category === "none" && r.isMove ? [] : r.parts.filter(isUnder)
    if (parts.length === 0) return undefined
    const amount = filter.category === undefined ? r.amount : Money.sum(parts.map((p) => p.amount))
    if (filter.direction !== "both" && (isMove || (filter.direction === "in" ? amount <= 0 : amount >= 0))) return undefined
    return { amount, parts, isMove, isWhole: parts.length === r.parts.length }
  }
}

const joined = (...words: ReadonlyArray<string | undefined>): string => words.filter((w) => w).join(" · ")

/** The words and the colour a household gives a row. */
const describing = (h: Household) => {
  const path = categoryPath(h.ledger.categories), up = lineage(h.ledger.categories)
  const colour = colourKey(h.ledger.categories)
  /** "Split 3 ways: Groceries, Household" */
  const split = (parts: ReadonlyArray<RowPart>): string => {
    const names = [...new Set(parts.map((p) => (p.category === undefined ? "No category" : up(p.category)[0]?.name ?? "No category")))]
    return `Split ${parts.length} ways: ${names.slice(0, 3).join(", ")}${names.length > 3 ? "…" : ""}`
  }
  const about = (r: RegisterRow, other: RegisterRow | undefined): string | undefined => {
    if (r.isMove) {
      const name = other && findAccount(h.ledger, other.account)?.name
      return name === undefined ? "Transfer" : `Transfer ${r.amount > 0 ? "from" : "to"} ${name}`
    }
    const category = r.category ?? r.parts[0]?.category
    return r.parts.length > 1 ? split(r.parts) : category === undefined ? undefined : path(category)
  }
  const past = (r: RegisterRow, fit: Fit, other: RegisterRow | undefined, balance: Cents | undefined, isLow: boolean, accountName?: string): PastRow => {
    const what = about(r, other), typed = !isImported(r.posting)
    const needsCategory = !r.isMove && r.parts.some((p) => p.category === undefined)
    const hasParts = r.parts.length > 1 || r.parts.some((p) => p.line)
    return {
      kind: "past", key: r.row, row: r.row, day: r.day, name: r.payee || "No name",
      detail: joined(
        fit.isWhole ? undefined : `Part of ${Money.formatMoney(Money.cents(Math.abs(r.amount)))}`,
        what ?? "Needs a category", typed ? "Added in Financy" : undefined,
        r.posting.settles ? "Matched to a scheduled item" : undefined, r.posting.bank?.foreignAmount, typed ? r.memo : undefined
      ),
      isWarning: needsCategory, needsCategory, isImported: !typed,
      amount: fit.amount, balance, isLow, isMove: fit.isMove, colour: colour(r.category ?? fit.parts[0]?.category, r.isMove),
      parts: hasParts ? fit.parts.map((p) => ({
        name: p.line?.name ?? (r.parts.some((x) => x.line) ? "Rest of it" : what ?? ""), amount: p.amount,
        category: p.category === undefined ? "" : path(p.category)
      })) : [],
      accountName, otherAmount: other?.amount ?? Money.zero
    }
  }
  return { colour, past }
}

const isLowIn = (account: Account) => (balance: Cents | undefined): boolean =>
  balance !== undefined && runsLow(account, balance)

/** The other side of each transfer, by the row on this one. */
const otherSides = (rows: ReadonlyArray<RegisterRow>): ReadonlyMap<RowId, RegisterRow> =>
  new Map([...Map.groupBy(rows, (r) => r.entry).values()].flatMap(([a, b]) => (a && b ? [[a.row, b] as const, [b.row, a] as const] : [])))

/** All that fits, oldest first. */
const pastOf = (h: Household, { account: id, filter, from, showsTransfers }: CashFlowChoices, today: Day): ReadonlyArray<PastRow> => {
  const rows = register(h.ledger), others = otherSides(rows), fit = fitting(filter, h.ledger.categories), { past } = describing(h)
  const account = id && findAccount(h.ledger, id)
  if (account) {
    const isLow = isLowIn(account), isPlain = !isFilterOn(filter)
    const lines = statement(h.ledger, account.id).filter((l) => l.day <= today)
    const canMove = (i: number): Pick<PastRow, "canMove"> => {
      const isMate = (x: number) => lines[x]?.kind === "row" && lines[x].day === lines[i]!.day, up = isMate(i - 1), down = isMate(i + 1)
      return isPlain && showsTransfers && (up || down) ? { canMove: { up, down } } : {}
    }
    return lines.flatMap((l, i): ReadonlyArray<PastRow> => {
      if (l.kind === "row") {
        const fits = l.row.isMove && !showsTransfers ? undefined : fit(l.row)
        return fits ? [{ ...past(l.row, fits, others.get(l.row.row), l.balance, isLow(l.balance)), ...canMove(i) }] : []
      }
      return !isPlain ? [] : [{
        kind: "past", key: `${l.kind}|${l.id}`, row: undefined, day: l.day, needsCategory: false, isImported: false, isWarning: false,
        ...(l.kind === "opening"
          ? { name: "Opening balance", detail: "Before the first transaction here" }
          : { name: "Balance set by hand", detail: "The difference with the transactions here" }),
        amount: l.amount, balance: l.balance, isLow: isLow(l.balance), isMove: true, colour: undefined, parts: [], accountName: undefined, otherAmount: Money.zero
      }]
    })
  }
  const kept = rows.flatMap((r) => {
    const fits = r.day > today || (r.isMove && !showsTransfers) ? undefined : fit(r)
    return fits ? [{ r, fits }] : []
  })
  const here = new Set(kept.map((k) => k.r.row))
  // Both sides of a transfer are one row: where it left, or the side that's in the days shown when the other isn't.
  const isShown = ({ r }: (typeof kept)[number]): boolean => {
    const other = others.get(r.row)
    if (!other || !here.has(other.row)) return true
    return (r.day < from) === (other.day < from) ? r.amount < other.amount : r.day >= from
  }
  return kept.filter(isShown)
    .map(({ fits, r }) => past(r, fits, others.get(r.row), undefined, false, findAccount(h.ledger, r.account)?.name))
    .toSorted((a, b) => a.day - b.day)
}

// ── What's ahead ────────────────────────────────────────────────────────────────────────────────────────────────────

export const lateWords = (i: ForecastItem): string | undefined =>
  i.isLate ? `Expected ${Days.shortDate(i.lateSince ?? i.moved?.to ?? i.nominal)}, not in your statements yet` : undefined

/**
 * What's recorded in an account, when something else is due by today. Not when the forecast starts from anything else, such as
 * a mortgage's own schedule or a card's payment that has left the account it's paid from: what's due wouldn't lead to today's balance.
 */
const beforeDueIn = (h: Household, f: Forecast, account: Account, today: Day): Cents | undefined => {
  const due = itemsFor(f, account.id).filter((i) => i.item.day <= today).map((i) => i.amount), recorded = balanceOn(h.ledger, account.id, today)
  return due.length > 0 && Money.sum([recorded, ...due]) === balanceAt(f, account.id, today) ? recorded : undefined
}

const aheadOf = (h: Household, f: Forecast, account: Account, { showsTransfers, through }: CashFlowChoices, today: Day): ReadonlyArray<AheadRow> => {
  const { colour } = describing(h), isLow = isLowIn(account)
  const all = itemsFor(f, account.id), due = beforeDueIn(h, f, account, today) === undefined ? [] : all.filter((i) => i.item.day <= today)
  // Today's go on one by one from what's recorded, so the list can be held against the bank's. A later day's order isn't known.
  const sofar = new Map(due.map(({ item }, i) => [item, Money.subtract(balanceAt(f, account.id, today) ?? Money.zero, Money.sum(due.slice(i + 1).map((x) => x.amount)))]))
  const row = (isSkipped: boolean) => ({ amount, item }: { readonly amount: Cents; readonly item: ForecastItem }): AheadRow => {
    const balance = isSkipped ? undefined : sofar.get(item) ?? balanceAt(f, account.id, item.day)
    return {
      // Two alike on one day have the same id; the list tells them apart by place.
      kind: "ahead", key: `${isSkipped ? "skipped|" : ""}${item.id}`, day: item.day, name: item.name, item, isSkipped, amount, balance, isLow: isLow(balance),
      detail: joined(isSkipped ? "Skipped" : undefined, item.detail, lateWords(item), item.movedReason), isWarning: item.isLate,
      choices: isSkipped ? { canSkip: false } : choicesFor(h, item, today),
      colour: colour(item.category, item.isTransfer),
      // One that's filed, such as a mortgage's payment, is money out.
      isMove: item.isTransfer && item.category === undefined
    }
  }
  const isShown = (i: { readonly item: ForecastItem }): boolean => i.item.day <= through && (showsTransfers || !i.item.isTransfer)
  return [
    ...all.filter(isShown).map(row(false)),
    ...itemsFor({ ...f, items: f.skipped }, account.id).filter(isShown).map(row(true))
  ].toSorted((a, b) => a.day - b.day || Number(a.isSkipped) - Number(b.isSkipped))
}

// ── Totals and months ───────────────────────────────────────────────────────────────────────────────────────────────

/** A skipped one stays in the list, and counts for nothing. */
export const totalsOf = (rows: ReadonlyArray<CashFlowRow>): Totals => {
  const counted = rows.filter((r) => !(r.kind === "ahead" && r.isSkipped))
  const real = counted.filter((r) => !r.isMove).map((r) => r.amount)
  return {
    moneyIn: Money.sum(real.filter((a) => a > 0)),
    moneyOut: Money.negate(Money.sum(real.filter((a) => a < 0))),
    net: Money.sum(counted.flatMap((r) => (r.kind === "past" && r.isMove && r.accountName !== undefined ? [r.amount, r.otherAmount] : [r.amount]))),
    count: counted.length
  }
}

/** What a filter keeps of every account's past, or of some days of it: the same as its list adds up to. */
export const pastTotals = (h: Household, filter: PastFilter, during: { readonly first: Day; readonly last: Day } | undefined, today: Day): Totals =>
  totalsOf(pastOf(h, { account: undefined, filter, from: Days.day(1900, 1, 1), showsTransfers: true, through: today }, today)
    .filter((r) => !during || (r.day >= during.first && r.day <= during.last)))

const startOfMonth = (d: Day): Day => {
  const { month, year } = Days.civil(d)
  return Days.day(year, month, 1)
}

const monthsOf = (
  past: ReadonlyArray<PastRow>, ahead: ReadonlyArray<AheadRow>, today: Day, isFiltered: boolean, asked: Day | undefined, closing: (last: Day) => Cents | undefined
): ReadonlyArray<CashFlowMonth> => {
  const before = Map.groupBy(past, (r) => startOfMonth(r.day)), after = Map.groupBy(ahead, (r) => startOfMonth(r.day))
  const now = startOfMonth(today)
  return [...new Set([...before.keys(), now, ...(asked === undefined ? [] : [asked]), ...after.keys()])].toSorted((a, b) => a - b).map((start) => {
    const rows = { past: before.get(start) ?? [], ahead: after.get(start) ?? [] }
    const narrowed = isFiltered && start <= now
    const { month, year } = Days.civil(start)
    return {
      ...rows, start, name: Days.monthYear(start), isNow: start === now, isFiltered: narrowed,
      totals: totalsOf(narrowed ? rows.past : [...rows.past, ...rows.ahead]),
      toCome: narrowed && start === now && rows.ahead.length > 0 ? totalsOf(rows.ahead) : undefined,
      closing: closing(Days.lastOfMonth(year, month))
    }
  })
}

// ── The figures at the top ──────────────────────────────────────────────────────────────────────────────────────────

const statsOf = (f: Forecast, account: Account, { through }: CashFlowChoices, today: Day, low: LowPoint | undefined, scenario: RateScenario = "expected"): ReadonlyArray<Stat> => {
  const ahead = itemsFor(f, account.id).filter((i) => i.item.day <= through)
  const total = (keep: (i: (typeof ahead)[number]) => boolean): Cents => Money.sum(ahead.filter(keep).map((i) => i.amount))
  const isGrowth = (i: (typeof ahead)[number]): boolean => i.item.source.kind === "growth"
  const now: Stat = { label: "Today", value: balanceAt(f, account.id, today) ?? Money.zero }
  const end: Stat = {
    label: `In ${spanWords(today, through)}`, value: balanceAt(f, account.id, through) ?? Money.zero,
    note: through - today > 90 ? Days.mediumDate(through) : Days.shortDate(through)
  }
  if (account.kind === "asset") return [now, { label: "Expected change in value", value: total(isGrowth) }, end]
  if (account.kind === "investment") {
    const rates = scenario === "expected" ? {} : { note: `At ${scenario} rates` }
    return [
      now, { label: "Contributions", value: total((i) => i.amount > 0 && !isGrowth(i)) }, { label: "Expected growth", value: total(isGrowth), ...rates }, end
    ]
  }
  return [
    now,
    { label: "Coming in", value: total((i) => i.amount > 0 && !i.item.isTransfer) },
    { label: "Going out", value: Money.negate(total((i) => i.amount < 0 && !i.item.isTransfer)) },
    ...(low && account.kind !== "cash"
      ? [{ label: "Lowest", value: low.balance, note: low.day === today ? "Today" : Days.shortDate(low.day), isWarning: low.isBelowAlert || low.balance < 0 }] : []),
    end
  ]
}

const spanWords = (from: Day, to: Day): string => {
  const years = Days.civil(to).year - Days.civil(from).year
  return to - from <= 90 ? `${to - from} days` : years === 1 ? "1 year" : `${years} years`
}

// ── All of it ───────────────────────────────────────────────────────────────────────────────────────────────────────

/** The categories what's recorded here is under, those above them, and the one picked, which can be from another account. */
const categoriesIn = (h: Household, account: AccountId | undefined, picked: PastFilter["category"]): CashFlow["categories"] => {
  const up = lineage(h.ledger.categories), path = categoryPath(h.ledger.categories)
  const used = new Set(register(h.ledger)
    .filter((r) => account === undefined || r.account === account)
    .flatMap((r) => r.parts.flatMap((p) => (p.category === undefined ? [] : [p.category]))))
  const all = new Set([...used, ...(picked === undefined || picked === "none" ? [] : [picked])].flatMap((c) => up(c).map((x) => x.id)))
  return h.ledger.categories.filter((c) => all.has(c.id)).map((c) => ({ id: c.id, name: path(c.id) })).toSorted((a, b) => a.name.localeCompare(b.name))
}

export const cashFlow = (h: Household, choices: CashFlowChoices, today: Day): CashFlow => {
  const account = choices.account === undefined ? undefined : findAccount(h.ledger, choices.account)
  const isFiltered = isFilterOn(choices.filter)
  const every = pastOf(h, choices, today)
  const past = every.filter((r) => r.day >= choices.from)
  const before = every.filter((r) => r.day < choices.from && r.row !== undefined), first = before[0]
  const older = first && { count: before.length, since: first.day }
  const shared = { account, older, isFiltered, categories: categoriesIn(h, account?.id, choices.filter.category) }
  if (!account) {
    return { ...shared, stats: [], months: monthsOf(past, [], today, isFiltered, choices.month, () => undefined), balance: undefined, beforeDue: undefined, notCounted: [], shortDays: [] }
  }
  const f = outlook(h, today), lines = statement(h.ledger, account.id)
  const low = isCash(account) ? lowPoint(f, account.id, choices.through - today, account.lowBalanceAlert) : undefined
  return {
    ...shared,
    stats: statsOf(f, account, choices, today, low, h.preferences.rateScenario),
    months: monthsOf(past, aheadOf(h, f, account, choices, today), today, isFiltered, choices.month, (last) =>
      last < today ? lines.findLast((l) => l.day <= last)?.balance : balanceAt(f, account.id, Days.earliest(last, choices.through))),
    balance: balanceAt(f, account.id, today),
    beforeDue: beforeDueIn(h, f, account, today),
    notCounted: notCounted(h),
    shortDays: f.shortDays.filter((d) => d <= choices.through)
  }
}
