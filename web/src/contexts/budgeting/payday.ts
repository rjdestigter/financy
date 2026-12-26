import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"

/* A payday, and what an account can spare after one. */

/** Less than this is no pay. */
export const smallestPay = 10_000
/** A pay that isn't in the statements after so many days isn't waited for, so older paydays are left alone too. */
export const paydayLasts = 6

const roundedTo = 1_000
const smallestExtra = 5_000

export interface Spare {
  /** The lowest the account gets while looking ahead, and when. */
  readonly lowest: Cents
  readonly lowestOn: Day
  /** What always stays in it. */
  readonly keep: Cents
  /** What came in that day. */
  readonly landed: Cents
  /** A year, as a fraction: the most the account earns. */
  readonly rate: number
}

/** Moving money gives up what it would have earned by the lowest day, so that stays too. */
const interestGivenUp = (amount: Cents, rate: number, days: number): Cents =>
  rate <= 0 || amount <= 0 || days <= 0 ? Money.zero : Money.cents(Math.ceil(amount * (Math.pow(1 + rate / 365, days) - 1)))

/** What can go elsewhere without the account getting below what's kept in it, in whole tens. Undefined when that's too little to ask about. */
export const extraAfterPay = ({ keep, landed, lowest, lowestOn, rate }: Spare, today: Day): Cents | undefined => {
  const spare = Money.cents(Math.min(lowest - keep, landed)), extra = Math.trunc((spare - interestGivenUp(spare, rate, lowestOn - today)) / roundedTo) * roundedTo
  return extra < smallestExtra ? undefined : Money.cents(extra)
}

/** A balance already has everything up to its day, so a move goes on a later one than either account's. */
export const moveDay = (today: Day, ...balanceDays: ReadonlyArray<Day>): Day => balanceDays.map((d) => Days.addDays(d, 1)).reduce(Days.latest, today)

