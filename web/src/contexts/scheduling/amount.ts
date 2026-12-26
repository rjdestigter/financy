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
