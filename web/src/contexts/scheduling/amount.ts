import { Match, Schema } from "effect"
import { Cents, Day, Days, Money } from "../../shared-kernel/index.ts"

/** A run of months with one amount. It may wrap round the year: November to March. */
export const Season = Schema.Struct({ fromMonth: Schema.Int, toMonth: Schema.Int, amount: Cents })
export type Season = typeof Season.Type

/** A new amount from a date on. */
export const AmountStep = Schema.Struct({ from: Day, amount: Cents })
export type AmountStep = typeof AmountStep.Type

/** How big each payment is. Never negative: which way it goes gives the sign. */
export const Amount = Schema.Union([
  Schema.Struct({ kind: Schema.Literal("fixed"), amount: Cents }),
  Schema.Struct({ kind: Schema.Literal("seasonal"), seasons: Schema.Array(Season) }),
  Schema.Struct({ kind: Schema.Literal("steps"), steps: Schema.Array(AmountStep) })
])
export type Amount = typeof Amount.Type

export const covers = (s: Season, month: number): boolean =>
  s.fromMonth <= s.toMonth ? month >= s.fromMonth && month <= s.toMonth : month >= s.fromMonth || month <= s.toMonth

export const amountOn = (a: Amount, day: Day): Cents =>
  Match.value(a).pipe(
    Match.discriminatorsExhaustive("kind")({
      fixed: (x) => x.amount,
      seasonal: (x) =>
        (x.seasons.find((s) => covers(s, Days.civil(day).month)) ?? x.seasons[0])?.amount ?? Money.zero,
      steps: (x) =>
        (x.steps.toSorted((p, q) => p.from - q.from).findLast((s) => s.from <= day) ?? x.steps[0])?.amount ?? Money.zero
    })
  )

const months = Array.from({ length: 12 }, (_, i) => Days.day(2001, i + 1, 1))

/** Runs of months in a row, round the year, that something is so of. */
const runs = (is: (month: number) => boolean): ReadonlyArray<ReadonlyArray<number>> => {
  const all = months.map((_, i) => i + 1), first = all.find((m) => is(m) && !is(m === 1 ? 12 : m - 1))
  if (first === undefined) return all.every(is) ? [all] : []
  return [...all.slice(first - 1), ...all.slice(0, first - 1)].reduce<ReadonlyArray<ReadonlyArray<number>>>((found, m) => {
    const last = found.at(-1)
    return !is(m) ? found : last && last.at(-1)! % 12 + 1 === m ? [...found.slice(0, -1), [...last, m]] : [...found, [m]]
  }, [])
}

/**
 * The seasons with one more: the first months none has, or else the second half of the longest. It never takes months another has, which
 * would leave it without a payment. Undefined when every month has a season of its own.
 */
export const withSeasonAdded = (seasons: ReadonlyArray<Season>): ReadonlyArray<Season> | undefined => {
  const free = runs((m) => !seasons.some((s) => covers(s, m)))[0]
  // What a month without a season uses already.
  if (free) return [...seasons, { fromMonth: free[0]!, toMonth: free.at(-1)!, amount: seasons[0]?.amount ?? Money.zero }]
  const spans = seasons.map((s) => (s.toMonth - s.fromMonth + 12) % 12 + 1), longest = Math.max(...spans), at = spans.indexOf(longest), split = seasons[at]!
  if (longest < 2) return undefined
  const middle = (split.fromMonth + Math.ceil(longest / 2) - 1) % 12 + 1
  return seasons.toSpliced(at, 1, { ...split, toMonth: middle === 1 ? 12 : middle - 1 }, { ...split, fromMonth: middle })
}

/** The months more than one season has, which use the first one's amount. */
export const inTwoSeasons = (seasons: ReadonlyArray<Season>): ReadonlyArray<number> =>
  months.map((_, i) => i + 1).filter((m) => seasons.filter((s) => covers(s, m)).length > 1)

/**
 * The amount with another one from a day on, for an item that starts on `start`. Undefined for one that goes by the season, which has no
 * one amount to change from.
 */
export const amountFrom = (a: Amount, start: Day, from: Day, amount: Cents): Amount | undefined => {
  if (a.kind === "seasonal") return undefined
  // Until the first change it's what that one says.
  const first: AmountStep = { from: start, amount: amountOn(a, start) }, before = a.kind === "steps" && a.steps.some((s) => s.from <= start) ? a.steps : [first, ...(a.kind === "steps" ? a.steps : [])]
  const kept = before.filter((s) => s.from < from).toSorted((x, y) => x.from - y.from)
  return kept.length === 0 ? { kind: "fixed", amount } : { kind: "steps", steps: [...kept, { from, amount }] }
}

/** One figure for it: what it is, what a month of the year comes to on average, or what it is in the end. */
export const typicalAmount = (a: Amount): Cents =>
  Match.value(a).pipe(
    Match.discriminatorsExhaustive("kind")({
      fixed: (x) => x.amount,
      seasonal: (x) => Money.rounded(Money.sum(months.map((m) => amountOn(x, m))) / months.length),
      steps: (x) => x.steps.toSorted((p, q) => p.from - q.from).at(-1)?.amount ?? Money.zero
    })
  )

/** An amount that grows each 1 January after `from`. With no rate of its own it follows the plan's inflation. */
export const Rise = Schema.Struct({ rate: Schema.optionalKey(Schema.Finite), from: Day })
export type Rise = typeof Rise.Type

export const riseFactor = (rise: Rise, day: Day, inflation: number): number =>
  Math.pow(1 + (rise.rate ?? inflation), Math.max(0, Days.civil(day).year - Days.civil(rise.from).year))
