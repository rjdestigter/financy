import { type BudgetMonth, type BudgetNode, daysIn, flattened, isUnclear, pace, type Pace } from "../../contexts/budgeting/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { type CategoryId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { colourKey } from "../colour.ts"
import { budgetFor } from "./budget.ts"
import { type Said, unsortedWords } from "./words.ts"

/* This month's day to day in short: what's left, how it goes, and the largest plans. */

export interface GlanceRow {
  readonly id: CategoryId
  readonly name: string
  readonly colour: string | undefined
  readonly planned: Cents
  readonly spent: Cents
  readonly scheduled: Cents
}
export interface BudgetGlance {
  readonly left: Cents
  /** Whether it's over can't be told yet. */
  readonly isUnclear: boolean
  readonly line: Said
  /** How far through the month it is, from 0 to 1. */
  readonly gone: number
  readonly rows: ReadonlyArray<GlanceRow>
}

const rowsShown = 6

const lineOf = (b: BudgetMonth, { perWeek, status }: Pace): Said => {
  switch (status.kind) {
    case "over": return { text: "More is spent and scheduled than you have this month.", isWarning: true }
    case "unclear": return { text: unsortedWords(b), isWarning: false }
    case "fast": return { text: `A bit ahead of pace${status.mostly === undefined ? "" : `, mostly in ${status.mostly}`}.`, isWarning: true }
    case "nothingToSpend": return { text: "Bills and set-asides take everything coming in.", isWarning: true }
    default: return { text: `About ${Money.formatMoney(perWeek, { decimals: false })} a week to the end of the month.`, isWarning: false }
  }
}

export const budgetGlance = (h: Household, today: Day): BudgetGlance => {
  const b = budgetFor(h, today)(today), colour = colourKey(h.ledger.categories)
  const rows = b.tops.map((top): GlanceRow => {
    const daily = flattened(top).filter((n) => n.section === "dayToDay"), all = (of: (n: BudgetNode) => Cents): Cents => Money.sum(daily.map(of))
    return { id: top.category.id, name: top.category.name, colour: colour(top.category.id, false), planned: all((n) => n.planned), spent: all((n) => n.spent), scheduled: all((n) => n.scheduled) }
  })
  return {
    left: b.left, isUnclear: isUnclear(b), line: lineOf(b, pace(b, today)), gone: Days.civil(today).day / daysIn(today),
    rows: rows.filter((r) => r.planned > 0).toSorted((x, y) => y.planned - x.planned).slice(0, rowsShown)
  }
}
