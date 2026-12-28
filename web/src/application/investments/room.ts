import { type Household, jobsOf } from "../../contexts/household/index.ts"
import { taxFiguresOf, tfsaRoomCarried, type TfsaRoomCarried } from "../../contexts/investments/index.ts"
import { employerRRSPOf, jobsIn, totalOf, yearOf } from "../../contexts/payroll/index.ts"
import { type Cents, type Day, Days, type Moment, Money } from "../../shared-kernel/index.ts"
import { type Dealing, doing } from "../dealing.ts"
import { paysThrough } from "../pay/job-pays.ts"
import { heldFigures, roomLeft, rrspUsed } from "../pay/year-tax.ts"

/* How much can still go into an RRSP and a TFSA: from the limits somebody typed, and at the start of a year from the year before's. */

export interface Room { readonly room: Cents | undefined; readonly used: Cents; readonly left: Cents | undefined }
export interface ContributionRoom { readonly rrsp: Room; readonly tfsa: Room; readonly takenOut: Cents; readonly hasPay: boolean }

/** A limit of $0 for an RRSP is one that isn't known, as on Pay. */
const roomOf = (room: Cents | undefined, used: Cents): Room => ({ room, used, left: room === undefined ? undefined : Money.subtract(room, used) })
export const contributionRoom = (h: Household, year: number): ContributionRoom => {
  const [main] = jobsIn(h.payroll), link = h.investments.wealthsimple, figures = taxFiguresOf(link, year)
  return {
    rrsp: roomOf(main?.rrspRoomYear === year ? main.rrspRoom || undefined : undefined, rrspUsed(h, year)),
    tfsa: roomOf(link?.tfsaRoomYear === year ? link.tfsaRoom : undefined, figures?.tfsaContributions ?? Money.zero),
    takenOut: figures?.tfsaWithdrawals ?? Money.zero, hasPay: main !== undefined
  }
}

export const setTfsaRoom = (h: Household, year: number, room: Cents | undefined): Dealing =>
  doing(h, { domain: "investments", command: { kind: "setTfsaRoom", year, room } }, room === undefined ? "Removed your TFSA room." : "Changed your TFSA room.")

// ── From the year before ────────────────────────────────────────────────────────────────────────────────────────────

/** RRSP room that was left when the year began. */
export interface RrspCarried {
  readonly leftOver: Cents
  /** Put in since, as far as Financy knows. */
  readonly since: Cents
  readonly left: Cents
  /** The last day it can still come off the year before's taxes. Undefined once that's gone by. */
  readonly deadline: Day | undefined
}
export interface Carried {
  readonly rrsp: RrspCarried | undefined
  readonly tfsa: TfsaRoomCarried | undefined
  /** Whether Wealthsimple was read after the year was over. Until then more can have gone in. */
  readonly isAllIn: boolean
  readonly readOn: Day | undefined
}

/** The year's 60th day, or the Monday after it when that's in a weekend. */
export const rrspDeadline = (year: number): Day => {
  const day = Days.addDays(Days.day(year, 1, 1), 59), after = 8 - Days.weekday(day)
  return Days.isWeekend(day) ? Days.addDays(day, after) : day
}

/** What the pays so far this year and Wealthsimple put into RRSPs. What was typed as put in besides has no day, so it isn't in it. */
const rrspSoFar = (h: Household, today: Day): Cents => {
  const { year } = Days.civil(today), pays = jobsOf(h).flatMap((job) => paysThrough(h, job, today).filter((p) => yearOf(p) === year && p.pay.payDate <= today))
  return Money.sum([heldFigures(h, year)?.rrspContributions ?? Money.zero, ...pays.flatMap(({ pay }) => [totalOf(pay, "rrsp"), employerRRSPOf(pay)])])
}

/** What the year before left, for a limit that nobody has said for this year yet. */
export const carriedOver = (h: Household, today: Day, dayOf: (at: Moment) => Day): Carried => {
  const { year } = Days.civil(today), [main] = jobsIn(h.payroll), link = h.investments.wealthsimple
  const readOn = link?.lastSync === undefined ? undefined : dayOf(link.lastSync), leftOver = main?.rrspRoom ? roomLeft(h, year - 1) : undefined, since = rrspSoFar(h, today), deadline = rrspDeadline(year)
  return {
    rrsp: leftOver === undefined ? undefined : { leftOver, since, left: Money.subtract(leftOver, since), deadline: today <= deadline ? deadline : undefined },
    tfsa: tfsaRoomCarried(link, year),
    isAllIn: readOn !== undefined && readOn >= Days.day(year, 1, 1), readOn
  }
}
