import { type Household } from "../../contexts/household/index.ts"
import {
  type AmongOthers, amongOthers, type Job, type JobPay, type PayAhead, type Reach, reachOf, regularGross, stepsOfRaise, taxedPart, taxSteps, type TaxStep, totalOf,
  withhold
} from "../../contexts/payroll/index.ts"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { type Change, changesFrom } from "./changes.ts"
import { depositOf, paysThrough } from "./job-pays.ts"
import { roomLeft } from "./year-tax.ts"
import { type WorkedLine, worksheet } from "./worksheet.ts"

/** A coming pay told for someone who's no payroll expert: why it differs from the last, where each dollar goes, and the year around it. */
export interface PayStory extends AmongOthers {
  readonly job: Job
  /** The newest statement with regular pay, which the salary and what's taken off come from. */
  readonly basedOn: Day | undefined
  readonly changes: ReadonlyArray<Change>
  readonly shares: Shares
  readonly lines: ReadonlyArray<WorkedLine>
  readonly steps: ReadonlyArray<TaxStep>
  /** Those of a raise as large as the slider goes. */
  readonly above: ReadonlyArray<TaxStep>
  /** What's left of the RRSP limit for the pay's year. Below zero when it's past it, undefined when none is known. */
  readonly room: Cents | undefined
  readonly reach: Reach
  /** How much less income tax this pay has for its RRSP. */
  readonly rrspSaves: Cents
  /** What $100 more into the RRSP would take from the deposit. */
  readonly hundredMoreCosts: Cents
}

export const shareKinds = ["net", "rrsp", "incomeTax", "contributions", "other"] as const
export type ShareKind = typeof shareKinds[number]
/** Of every $100 of pay, to the dime. */
export type Shares = Readonly<Record<ShareKind, Cents>>

/** Where a pay goes. */
export const partsOf = ({ pay }: Pick<JobPay, "pay">): Shares => ({
  net: pay.net, rrsp: totalOf(pay, "rrsp"), incomeTax: totalOf(pay, "incomeTax"), contributions: totalOf(pay, "cpp", "cpp2", "ei", "qpip"), other: totalOf(pay, "deduction")
})

/** In dimes that add up to $100 exactly: the ones rounded down the most get what's over. */
const ofEachHundred = (it: PayAhead): Shares => {
  const parts = partsOf(it), whole = Money.sum(shareKinds.map((k) => parts[k]))
  const exact = shareKinds.map((kind) => ({ kind, dimes: whole > 0 ? parts[kind] / whole * 1000 : 0 })), over = (e: { readonly dimes: number }): number => e.dimes - Math.floor(e.dimes)
  const short = whole > 0 ? 1000 - exact.reduce((n, e) => n + Math.floor(e.dimes), 0) : 0
  const up = new Set(exact.toSorted((a, b) => over(b) - over(a)).slice(0, short).map((e) => e.kind))
  return Object.fromEntries(exact.map(({ dimes, kind }) => [kind, Money.cents((Math.floor(dimes) + (up.has(kind) ? 1 : 0)) * 10)])) as unknown as Shares
}

/** The pay's income tax with this much more, or less, going into the RRSP. */
const taxWith = ({ pay, working: { soFar, tables, withholding } }: PayAhead, more: Cents): Cents => {
  const taxed = taxedPart(pay)
  return withhold({ ...taxed, rrsp: Money.cents(Math.max(0, taxed.rrsp + more)) }, soFar, withholding.periods, tables).incomeTax
}

/** Told once for each pay that's opened. Undefined when the day is no payday, or has its statement. */
export const payStory = (h: Household, job: Job, payday: Day, turn = 1): PayStory | undefined => {
  const deposit = depositOf(h, job), pays = paysThrough(h, job, Days.day(Days.civil(payday).year + 1, 2, 1))
  const among = amongOthers(pays, payday, turn)
  if (!deposit || !among) return undefined
  const { before, it } = among, hundred = Money.cents(10_000), tax = it.working.withholding.incomeTax
  const room = roomLeft(h, Days.civil(it.pay.payDate).year), reach = reachOf(it, room === undefined ? undefined : room / 100)
  return {
    ...among, job, room, reach,
    basedOn: job.statements.filter((s) => regularGross(s) > 0).map((s) => s.payDate).toSorted((a, b) => b - a)[0],
    changes: before ? changesFrom(before, among, job, deposit.schedule.start) : [],
    shares: ofEachHundred(it), lines: worksheet(job, among), steps: taxSteps(it), above: stepsOfRaise(it, reach.raise),
    rrspSaves: Money.subtract(taxWith(it, Money.negate(totalOf(it.pay, "rrsp"))), tax),
    hundredMoreCosts: Money.subtract(hundred, Money.subtract(tax, taxWith(it, hundred)))
  }
}
