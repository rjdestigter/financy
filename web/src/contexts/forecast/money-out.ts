import { type Cents, Money } from "../../shared-kernel/index.ts"
import { type Account, isCash, type Registration } from "../ledger/index.ts"

/*
 * Money leaving an account. Every way out of one asks here, so a rule holds for all of them at once: what counts as a
 * withdrawal, what's locked in, and the tax a bank keeps. A year's minimum and maximum come with the retirement plan.
 */

/** What was taken out of an account. */
export interface Taken {
  readonly gross: Cents
  /** Tax kept back from it. */
  readonly held: Cents
  /** There was less than was asked for. */
  readonly isCut: boolean
}
export const nothing: Taken = { gross: Money.zero, held: Money.zero, isCut: false }
/** What arrives. */
export const net = (t: Taken): Cents => Money.subtract(t.gross, t.held)

/** Withdrawals are income and the bank keeps tax from them: everything registered but a TFSA. */
const isTaxed = (a: Account): boolean => a.registration !== undefined && a.registration !== "tfsa"

/** Nothing more comes out once it's empty. Any other account can go below zero: that's how a forecast says it's short. */
export const stopsAtZero = (a: Account): boolean => a.kind === "investment" || isTaxed(a)

/** What a LIRA can go to: it's locked in until then. */
const lockedInGoesTo: ReadonlySet<Registration | undefined> = new Set<Registration>(["lif", "lira"])

/** What money leaving one account for another is. With no `to`, it pays for something. */
export const wayOut = (from: Account, to: Account | undefined): "withdrawal" | "move" | "nowhere" => {
  if (from.registration === "lira") return lockedInGoesTo.has(to?.registration) ? "move" : "nowhere"
  if (isTaxed(from)) return to && isTaxed(to) ? "move" : "withdrawal"
  return to && isCash(to) ? "withdrawal" : "move"
}

/** What a bank keeps from one withdrawal, outside Quebec: a rate for the whole of it, by its size. */
const brackets = [
  { rate: 0.1, most: 500_000 },
  { rate: 0.2, most: 1_500_000 },
  { rate: 0.3, most: Infinity }
] as const

export const withholding = (gross: Cents): Cents =>
  Money.rounded(gross * (brackets.find((b) => gross <= b.most) ?? brackets[2]).rate)

/**
 * The withdrawal that leaves `wanted` after the tax kept from it. Like the Mac app's, it can be a cent more than the least
 * that does, where the tax rounds down: the bank's own rounding isn't known, and the two forecasts stay comparable.
 */
export const grossFor = (wanted: Cents): Cents => {
  if (wanted <= 0) return Money.zero
  for (const { most, rate } of brackets) {
    let gross = Math.ceil(wanted / (1 - rate))
    // Rounding can leave it a cent short.
    while (gross <= most && gross - withholding(Money.cents(gross)) < wanted) gross += 1
    if (gross <= most) return Money.cents(gross)
  }
  return wanted
}

/** Whether a bank keeps tax from what leaves one account for another, or pays for something. */
export const keepsTax = (from: Account, to: Account | undefined): boolean => isTaxed(from) && wayOut(from, to) === "withdrawal"

/** Takes `wanted` out, or as much of it as there is. */
export const take = (wanted: Cents, from: Account, to: Account | undefined, holding: Cents): Taken => {
  const way = wayOut(from, to)
  if (way === "nowhere") return nothing
  const there = Money.cents(Math.max(0, holding))
  const isCut = stopsAtZero(from) && wanted > there
  const gross = isCut ? there : wanted
  return { gross, isCut, held: keepsTax(from, to) ? withholding(gross) : Money.zero }
}

/** Takes what `wanted` needs to arrive, the tax on top. Less arrives when there isn't enough. */
export const pay = (wanted: Cents, from: Account, to: Account | undefined, holding: Cents): Taken => {
  const taken = take(keepsTax(from, to) ? grossFor(wanted) : wanted, from, to, holding)
  // What a round amount takes can come out a few cents over.
  return net(taken) > wanted ? { ...taken, held: Money.subtract(taken.gross, wanted) } : taken
}

/** What leaves an account for an amount to arrive, whatever's in it: what went through was there. */
export const withTax = (wanted: Cents, from: Account, to: Account | undefined): Taken =>
  pay(wanted, from, to, Money.cents(Number.MAX_SAFE_INTEGER))
