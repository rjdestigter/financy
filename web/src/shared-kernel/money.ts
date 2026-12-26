import { Schema } from "effect"

/** Money: a whole number of cents. Integers keep every sum exact. */
export const Cents = Schema.Int.pipe(Schema.brand("Cents"))
export type Cents = typeof Cents.Type

export const cents = (n: number): Cents => {
  if (!Number.isSafeInteger(n)) throw new RangeError(`Not a whole number of cents: ${n}`)
  return (n === 0 ? 0 : n) as Cents
}
export const zero = cents(0)
export const add = (a: Cents, b: Cents): Cents => cents(a + b)
export const subtract = (a: Cents, b: Cents): Cents => cents(a - b)
export const negate = (a: Cents): Cents => cents(-a)
/** Exact on the way too: figures that are each a safe number can pass through one that isn't. */
const exactSum = (all: Iterable<Cents>): bigint => {
  let total = 0n
  for (const c of all) total += BigInt(c)
  return total
}
export const sum = (all: Iterable<Cents>): Cents => cents(Number(exactSum(all)))
/** Whether figures add up to a total, whatever they are. */
export const addUpTo = (all: Iterable<Cents>, total: Cents): boolean => exactSum(all) === BigInt(total)

/** The most a figure from outside the app may be, either way: $1,000,000,000. */
export const largestDollars = 1_000_000_000

/** Dollars to the nearest cent, halves away from zero. The point is moved in the digits: 1.005 times 100 is under 100.5. */
const nearestCent = (dollars: number): number => {
  const size = String(Math.abs(dollars))
  return Math.sign(dollars) * Math.round(size.includes("e") ? Math.abs(dollars) * 100 : Number(`${size}e2`))
}

/** Dollars to cents, halves away from zero. Undefined when it isn't a number, or is past `largestDollars`. */
export const centsFromDollars = (dollars: number): Cents | undefined =>
  Number.isFinite(dollars) && Math.abs(dollars) <= largestDollars
    ? cents(nearestCent(dollars))
    : undefined

/** `toFixed`, with an exact half going to the even digit, as the Mac app's figures do. */
const fixed = (value: number, places: number): string => {
  const usual = value.toFixed(places)
  const exact = value.toFixed(Math.min(100, places + 40))
  const cut = exact.slice(0, exact.indexOf(".") + (places === 0 ? 0 : places + 1))
  const rest = exact.slice(exact.indexOf(".") + places + 1)
  const isHalf = /^50*$/.test(rest)
  return isHalf && Number(cut.at(-1)) % 2 === 0 ? cut : usual
}

const grouped = (digits: string): string => digits.replace(/\B(?=(\d{3})+(?!\d))/g, ",")

export interface MoneyFormat {
  /** A plus sign for money in. */
  readonly sign?: boolean
  /** False rounds to whole dollars. */
  readonly decimals?: boolean
}

/** "$1,234.56", or "−$1,234.56" with a real minus sign. */
export const formatMoney = (c: Cents, { sign = false, decimals = true }: MoneyFormat = {}): string => {
  const size = Math.abs(c)
  const body = decimals
    ? `${grouped(String(Math.floor(size / 100)))}.${String(size % 100).padStart(2, "0")}`
    : grouped(fixed(size / 100, 0))
  return (c < 0 ? "−$" : sign && c > 0 ? "+$" : "$") + body
}

/** "$540", "$27.7k", "$1.27M": for headings. */
export const compactMoney = (c: Cents): string => {
  const dollars = Math.abs(c) / 100
  const body = dollars >= 999_950
    ? `${fixed(dollars / 1_000_000, 2).replace(/\.?0+$/, "")}M`
    : dollars >= 1000
    ? `${fixed(dollars / 1000, 1).replace(/\.0$/, "")}k`
    : fixed(dollars, 0)
  return (c < 0 ? "−$" : "$") + body
}

/** To the nearest cent, halves away from zero: how every worked-out figure becomes money. */
export const rounded = (x: number): Cents => cents(Math.sign(x) * Math.round(Math.abs(x)))
