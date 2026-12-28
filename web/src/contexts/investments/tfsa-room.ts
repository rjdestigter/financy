import { type Cents, Money } from "../../shared-kernel/index.ts"
import { taxFiguresOf } from "./accounts.ts"
import type { WealthsimpleLink } from "./link.ts"

/* How a year's TFSA room follows from the year before. CRA's own way: what was left, what was taken out, and the new year's limit. */

/** What everyone's room grows by as a year begins. CRA gives the next one late in the year before. */
const limits: Readonly<Record<number, Cents>> = { 2023: Money.cents(650_000), 2024: Money.cents(700_000), 2025: Money.cents(700_000), 2026: Money.cents(700_000), 2027: Money.cents(750_000) }

export interface TfsaRoomCarried {
  /** What wasn't used in the year before, below zero when that was too much. */
  readonly leftOver: Cents
  readonly limit: Cents
  /** Taken out in the year before, which comes back as room. */
  readonly takenOut: Cents
  /** As the year began. */
  readonly room: Cents
}

/** A year's room worked out from the last one that was said. Undefined without that, for a limit that isn't known yet, or when a year between wasn't read. */
export const tfsaRoomCarried = (link: WealthsimpleLink | undefined, year: number): TfsaRoomCarried | undefined => {
  const said = link?.tfsaRoomYear, before = taxFiguresOf(link, year - 1), limit = limits[year]
  if (said === undefined || said >= year || before === undefined || limit === undefined) return undefined
  const began = said === year - 1 ? link?.tfsaRoom : tfsaRoomCarried(link, year - 1)?.room
  if (began === undefined) return undefined
  const leftOver = Money.subtract(began, before.tfsaContributions ?? Money.zero), takenOut = before.tfsaWithdrawals ?? Money.zero
  return { leftOver, limit, takenOut, room: Money.sum([leftOver, limit, takenOut]) }
}
