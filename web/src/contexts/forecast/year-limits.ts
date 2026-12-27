import { type Cents, Money } from "../../shared-kernel/index.ts"
import type { Limits, Taken } from "./money-out.ts"

/* What a year asks of an account that's taxed as it's emptied, and what has come out of it so far. */

export interface AccountYear {
  /** What has to come out. Zero when nothing does. */
  readonly minimum: Cents
  /** The most that may, from a LIF. */
  readonly maximum?: Cents | undefined
  readonly out: Cents
  /** Your own withdrawals this year, whenever they fall: what they're counted on for, and what they took once they went. */
  readonly planned: Cents
  /** The ones of them that went. */
  readonly plannedOut: Cents
}

const aboveZero = (n: number): Cents => Money.cents(Math.max(0, n))

export const limitsOf = ({ maximum, minimum, out }: AccountYear): Limits => ({
  owing: aboveZero(minimum - out), room: maximum === undefined ? undefined : aboveZero(maximum - out)
})

/** With a withdrawal in it. `announced` is what it was counted on for, when it's one of your own. */
export const withTaken = (year: AccountYear, taken: Taken, announced: Cents | undefined): AccountYear => {
  const gross = taken.isWithdrawal ? taken.gross : Money.zero, out = Money.add(year.out, gross)
  return announced === undefined ? { ...year, out }
    : { ...year, out, planned: Money.cents(year.planned + gross - announced), plannedOut: Money.add(year.plannedOut, gross) }
}

/**
 * What has to come out in a month for the minimum to be on track: a twelfth for each month so far of what your own withdrawals
 * don't cover, less what has come out besides those.
 */
export const dueBy = ({ minimum, out, planned, plannedOut }: AccountYear, month: number): Cents => {
  const all = Math.max(0, minimum - planned)
  return aboveZero((month === 12 ? all : Money.rounded(all * month / 12)) - (out - plannedOut))
}
