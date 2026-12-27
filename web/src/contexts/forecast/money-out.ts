import { type Cents, Money } from "../../shared-kernel/index.ts"
import { type Account, isCash, type Registration } from "../ledger/index.ts"

/*
 * Money leaving an account. Every way out of one asks here, so a rule holds for all of them at once: what counts as a
 * withdrawal, what's locked in, the tax a bank keeps, and with a retirement plan, a year's minimum and maximum.
 */

/** What was taken out of an account. */
export interface Taken {
  readonly gross: Cents
  /** Tax kept back from it. */
  readonly held: Cents
  /** It's income, or leaves investments for the bank: see `wayOut`. */
  readonly isWithdrawal: boolean
  /** Why it's less than what was asked for. */
  readonly cut?: "empty" | "yearlyMaximum" | undefined
}
export const nothing: Taken = { gross: Money.zero, held: Money.zero, isWithdrawal: false }
/** What arrives. */
export const net = (t: Taken): Cents => Money.subtract(t.gross, t.held)

/** Withdrawals are income and the bank keeps tax from them: everything registered but a TFSA. */
export const isTaxed = (a: Account): boolean => a.registration !== undefined && a.registration !== "tfsa"

/** Nothing more comes out once it's empty. Any other account can go below zero: that's how a forecast says it's short. */
export const stopsAtZero = (a: Account): boolean => a.kind === "investment" || isTaxed(a)

/** What a year still asks of an account, and still allows. */
export interface Limits {
  /** What's still to come out of the year's minimum. No tax is kept from that. */
  readonly owing: Cents
  /** What may still come out of a LIF. */
  readonly room?: Cents | undefined
}
export const noLimits: Limits = { owing: Money.zero }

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
 * The withdrawal that leaves `wanted` after the tax kept from it, when nothing's kept from the first `untaxed` of it. Like the
 * Mac app's, it can be a cent more than the least that does, where the tax rounds down: the bank's own rounding isn't known,
 * and the two forecasts stay comparable.
 */
export const grossFor = (wanted: Cents, untaxed: Cents = Money.zero): Cents => {
  if (wanted <= untaxed) return Money.cents(Math.max(0, wanted))
  if (untaxed > 0) return Money.add(untaxed, grossFor(Money.subtract(wanted, untaxed)))
  for (const { most, rate } of brackets) {
    let gross = Math.ceil(wanted / (1 - rate))
    // Rounding can leave it a cent short.
    while (gross <= most && gross - withholding(Money.cents(gross)) < wanted) gross += 1
    if (gross <= most) return Money.cents(gross)
  }
  return wanted
}

const least = (...all: ReadonlyArray<Cents>): Cents => Money.cents(Math.min(...all))
/** Kept from a withdrawal, on what's beyond the year's minimum. */
const kept = (gross: Cents, { owing }: Limits): Cents => withholding(Money.subtract(gross, least(gross, owing)))

/** Whether a bank keeps tax from what leaves one account for another, or pays for something. */
export const keepsTax = (from: Account, to: Account | undefined): boolean => isTaxed(from) && wayOut(from, to) === "withdrawal"

/** Takes `wanted` out, or as much of it as there is and as the year still allows. */
export const take = (wanted: Cents, from: Account, to: Account | undefined, holding: Cents, limits: Limits = noLimits): Taken => {
  const way = wayOut(from, to)
  if (way === "nowhere") return nothing
  const there = Money.cents(Math.max(0, holding)), isEmptied = stopsAtZero(from) && wanted > there, most = isEmptied ? there : wanted
  if (way === "move") return { gross: most, held: Money.zero, isWithdrawal: false, cut: isEmptied ? "empty" : undefined }
  const gross = least(most, limits.room ?? most)
  return {
    gross, held: isTaxed(from) ? kept(gross, limits) : Money.zero, isWithdrawal: true,
    cut: gross < most ? "yearlyMaximum" : isEmptied ? "empty" : undefined
  }
}

/** Takes what `wanted` needs to arrive, the tax on top. Less arrives when there isn't enough. */
export const pay = (wanted: Cents, from: Account, to: Account | undefined, holding: Cents, limits: Limits = noLimits): Taken => {
  const taken = take(keepsTax(from, to) ? grossFor(wanted, limits.owing) : wanted, from, to, holding, limits)
  // What a round amount takes can come out a few cents over.
  return net(taken) > wanted ? { ...taken, held: Money.subtract(taken.gross, wanted) } : taken
}

/** The most that can come out for an amount to arrive at the bank: less when there isn't enough, and nothing that's locked in. */
export const reachable = (wanted: Cents, from: Account, holding: Cents, limits: Limits = noLimits): Cents =>
  from.registration === "lira" ? Money.zero
    : least(holding, isTaxed(from) ? grossFor(wanted, limits.owing) : wanted, limits.room ?? holding)

/** What could still be spent from an account this year. The rest of a LIF can't be before the next January, so what's left of its maximum counts, as it would arrive. */
export const spendable = (holding: Cents, limits: Limits = noLimits): Cents => {
  if (limits.room === undefined) return holding
  const gross = Money.cents(Math.max(0, Math.min(holding, limits.room)))
  return Money.subtract(gross, kept(gross, limits))
}

/** What leaves an account for an amount to arrive, whatever's in it: what went through was there. */
export const withTax = (wanted: Cents, from: Account, to: Account | undefined): Taken =>
  pay(wanted, from, to, Money.cents(Number.MAX_SAFE_INTEGER))
