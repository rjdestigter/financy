import type { Household } from "../../contexts/household/index.ts"
import { goneInSince, reportYear } from "../../contexts/investments/index.ts"
import { type Cents, type Day, Days } from "../../shared-kernel/index.ts"
import type { PlanView } from "../retirement/plan-view.ts"
import type { InvestmentReport } from "./report.ts"

/* The investments next to what the retirement plan counts on. Facts side by side: a year's return says little about a plan, so it isn't one of them. */

export interface NextToPlan {
  readonly id: string
  readonly name: string
  readonly note: string | undefined
  readonly worth: Cents
  /** What went in over the last 12 months, less what was taken out. Missing without its history. */
  readonly wentIn: Cents | undefined
  /** The same for the 12 months ahead, as the forecast has it. */
  readonly countsOn: Cents
  /** What the plan has it grow by, as a yearly share. Missing when no rate is set, and then it doesn't grow. */
  readonly rate: number | undefined
}

/** Each account at Wealthsimple that the plan counts as saved for retirement, in the order of the report. */
export const nextToPlan = (h: Household, { rows }: Pick<InvestmentReport, "rows">, { yearAhead }: Pick<PlanView, "yearAhead">, today: Day): ReadonlyArray<NextToPlan> => rows.flatMap(({ id, name, note, performance }) => {
  const account = h.investments.links.find((l) => l.wealthsimple === id)?.account, planned = yearAhead.find((y) => y.account === account)
  const points = h.investments.wealthsimple?.history?.find((x) => x.accountID === id)?.points ?? []
  return planned ? [{ id, name, note, worth: performance.value, wentIn: goneInSince(points, Days.addDays(today, -reportYear)), countsOn: planned.goesIn, rate: planned.rate }] : []
})
