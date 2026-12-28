import type { Household } from "../../contexts/household/index.ts"
import { goneInSince, type GuidelineGrowth, reportYear } from "../../contexts/investments/index.ts"
import { type RetirementPlan, savedForRetirement } from "../../contexts/retirement/index.ts"
import { type Cents, type Day, Days } from "../../shared-kernel/index.ts"
import type { PlanView } from "../retirement/plan-view.ts"
import type { InvestmentReport } from "./report.ts"

/* The investments next to what the retirement plan counts on. Facts side by side: a year's return says little about a plan, so it isn't one of them. */

export interface NextToPlan {
  readonly id: string
  readonly name: string
  readonly note: string | undefined
  readonly worth: Cents
  /** What went in over the last 12 months, less what was taken out. Missing without its history up to about now. */
  readonly wentIn: Cents | undefined
  /** The same for the 12 months ahead, as the forecast has it. */
  readonly countsOn: Cents
  /** What the plan has it grow by, as a yearly share. Missing when no rate is set, and then it doesn't grow. */
  readonly rate: number | undefined
  /** What planners would have what's in it grow by, after its costs. Missing while that can't be told. */
  readonly guideline: GuidelineGrowth | undefined
}

const accountOf = (h: Household, wealthsimple: string) => h.investments.links.find((l) => l.wealthsimple === wealthsimple)?.account
/** Whether there's an account to put next to the plan, which takes no forecast to tell. */
export const hasNextToPlan = (h: Household, { rows }: Pick<InvestmentReport, "rows">, plan: RetirementPlan): boolean => {
  const saved = new Set(savedForRetirement(plan, h.ledger.accounts).map((a) => a.id))
  return rows.some((r) => { const id = accountOf(h, r.id); return id !== undefined && saved.has(id) })
}

/** A history that ended longer ago than this doesn't tell the last 12 months. */
const daysStillFresh = 45

/** Each account at Wealthsimple that the plan counts as saved for retirement, in the order of the report. */
export const nextToPlan = (h: Household, { madeOf, rows }: Pick<InvestmentReport, "madeOf" | "rows">, { yearAhead }: Pick<PlanView, "yearAhead">, today: Day): ReadonlyArray<NextToPlan> => rows.flatMap(({ id, name, note, performance }) => {
  const account = accountOf(h, id), planned = yearAhead.find((y) => y.account === account)
  const points = h.investments.wealthsimple?.history?.find((x) => x.accountID === id)?.points ?? [], isFresh = points.some((p) => p.date >= Days.addDays(today, -daysStillFresh))
  return planned ? [{ id, name, note, worth: performance.value, wentIn: isFresh ? goneInSince(points, Days.addDays(today, -reportYear)) : undefined, countsOn: planned.goesIn, rate: planned.rate, guideline: madeOf.each.find((a) => a.account.id === id)?.guideline }] : []
})
