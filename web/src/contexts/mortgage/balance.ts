import { type Cents, type Day, Days } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import { occurrences } from "../scheduling/index.ts"
import { owedOn } from "./payoff-schedule.ts"
import { interestOwedAtBalance, type Mortgage } from "./terms.ts"

/*
 * What's owed, and since when. Interest counts from a payment, so a balance is held as of the last payment day up to the day
 * it was known for, and that day is kept beside it.
 */

/** The balance, as the mortgage keeps it. */
export type HeldBalance = Pick<Mortgage, "balance" | "balanceDate" | "balanceInterest" | "balanceKnown">
export const heldBalance = ({ balance, balanceDate, balanceInterest, balanceKnown }: Mortgage): HeldBalance => ({
  balance, balanceDate, ...(balanceInterest === undefined ? {} : { balanceInterest }), ...(balanceKnown === undefined ? {} : { balanceKnown })
})
/** The mortgage with another balance. What the other one doesn't have, it hasn't either. */
const holding = ({ balance: _, balanceDate: __, balanceInterest: ___, balanceKnown: ____, ...m }: Mortgage, held: HeldBalance): Mortgage => ({ ...m, ...held })

/** The day a balance known on a day is held as of: the last payment by then, regular or an extra one that's on. */
export const heldDay = (m: Mortgage, known: Day, calendar: BusinessCalendar): Day => {
  const schedules = [m.paymentSchedule, ...m.extras.filter((x) => x.enabled).map((x) => x.schedule)]
  // A first payment can be made before its schedule's start, when that's on a weekend.
  const first = Days.addMonths(schedules.map((s) => s.start).reduce(Days.earliest, known), -12)
  const last = schedules.flatMap((s) => occurrences(s, first, known, calendar).map((o) => o.actual))
  return last.length === 0 ? known : last.reduce(Days.latest)
}

/** The day the balance was known for, whatever became since of the extra payments it's held after. One dated later without saying so has that as its own day. */
export const knownDay = ({ balanceDate, balanceKnown = balanceDate }: Pick<Mortgage, "balanceDate" | "balanceKnown">): Day => Days.latest(balanceKnown, balanceDate)

/** Interest that's this near what the balance alone would say, in cents, isn't kept. */
const sameAsGuess = 0.000_001

/** The interest that had built up by the balance's day, when what was expected before came to this very balance: it knows more than the balance does. */
const interestToKeep = (was: Mortgage, now: Mortgage, calendar: BusinessCalendar): Mortgage["balanceInterest"] => {
  const day = now.balanceDate
  if (day < was.balanceDate) return undefined
  const { balance, interest } = owedOn(was, day, calendar)
  return balance === now.balance && Math.abs(interest - interestOwedAtBalance(now, calendar)) > sameAsGuess ? { owed: interest, balance, day } : undefined
}

/**
 * The mortgage with what's owed on a day. `since` is the balance from before a run of changes, when the amount and its day are
 * changed one after the other: only what was expected before all of them says anything.
 */
export const withBalance = (
  m: Mortgage, { balance, day, known }: { readonly balance: Cents; readonly day: Day; readonly known?: Day | undefined }, calendar: BusinessCalendar, since: HeldBalance = heldBalance(m)
): Mortgage => {
  const now = holding(m, { balance, balanceDate: day, ...(known === undefined ? {} : { balanceKnown: known }) })
  // A fact about that day: another rate since doesn't change it.
  const kept = m.balanceInterest?.balance === balance && m.balanceInterest.day === day ? m.balanceInterest : interestToKeep(holding(m, since), now, calendar)
  return kept === undefined ? now : { ...now, balanceInterest: kept }
}
