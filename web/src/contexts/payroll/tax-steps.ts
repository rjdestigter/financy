import { Array as Arr } from "effect"
import { whatIf, yearsTaxAt } from "./what-if.ts"
import type { PayAhead } from "./years-pays.ts"

/** Dollars of a year's taxable income that are taxed alike, federal and provincial together. The rate is of each dollar. */
export interface TaxStep {
  readonly from: number
  readonly to: number
  readonly rate: number
  readonly tax: number
}

type Tax = (taxable: number) => number

/** Rates that differ by less than this are one: it's what tells a step from the cents a tax is rounded to. */
const alike = (tax: Tax, from: number, to: number): number => (to > from ? Math.round((tax(to) - tax(from)) / (to - from) * 2000) / 2000 : 0)

/** No bracket or credit begins or ends above this, so there's little to look for. */
const lastEdge = 2_000_000

/** Where to look: by the hundred dollars, and by the million above the last edge. */
const piecesOf = (from: number, to: number) => {
  const by = (size: number, a: number, b: number) => Array.from({ length: Math.max(Math.ceil((b - a) / size), 0) }, (_, i) => ({ start: a + i * size, end: Math.min(a + (i + 1) * size, b) }))
  return [...by(100, from, Math.min(to, lastEdge)), ...by(1_000_000, Math.max(from, lastEdge), to)]
}

/** Where one rate ends and the next begins: found in its piece by the dollar. */
const edges = (tax: Tax, from: number, to: number): ReadonlyArray<number> => {
  const pieces = piecesOf(from, to)
  const rates = pieces.map(({ end, start }) => alike(tax, start, end))
  const starts = pieces.flatMap(({ end, start }, i) => {
    const last = rates[i - 1]
    if (last === undefined || rates[i] === last) return []
    const dollars = Array.from({ length: Math.ceil(end - start) }, (_, d) => start + d)
    return [dollars.find((x) => alike(tax, x, Math.min(x + 1, end)) !== last) ?? end]
  })
  return [...new Set([from, ...starts, to])]
}

/** Too few dollars to be a step: where two rates meet inside a dollar. */
const sliver = 5

const stepsBetween = (tax: Tax, from: number, to: number): ReadonlyArray<TaxStep> => {
  if (to <= from + 1) return []
  const step = (start: number, end: number): TaxStep => {
    const of = tax(end) - tax(start)
    return { from: start, to: end, rate: Math.abs(of) < 0.005 ? 0 : of / (end - start), tax: of }
  }
  const starts = edges(tax, from, to)
  const { steps } = Arr.zip(starts, starts.slice(1)).reduce<{ readonly steps: ReadonlyArray<TaxStep>; readonly start: number }>(({ start, steps }, [a, b]) => {
    const last = steps.at(-1), before = steps.slice(0, -1)
    if (b - a < sliver) {
      // It goes with the step before, unless that one has no tax: then with the one after.
      if (last && last.rate !== 0) return { steps: [...before, step(last.from, b)], start: b }
      if (b < to) return { steps, start }
    }
    return last && alike(tax, last.from, last.to) === alike(tax, a, b) ? { steps: [...before, step(last.from, b)], start: b } : { steps: [...steps, step(start, b)], start: b }
  }, { steps: [], start: from })
  return steps
}

/** None for a job in Quebec, whose own tax isn't built. */
const hasSteps = ({ working: { employment, withholding } }: PayAhead): boolean => employment !== "QC" && withholding.taxable > 1

/** The year's taxable income, by what each dollar of it is taxed. Credits show as the first ones that aren't, and a surtax as the step it makes. */
export const taxSteps = (it: PayAhead): ReadonlyArray<TaxStep> =>
  hasSteps(it) ? stepsBetween((taxable) => yearsTaxAt(it, taxable), 0, it.working.withholding.taxable) : []

/** The same for the dollars of a raise, which bring CPP and EI, their credits and RRSP with them. */
export const stepsOfRaise = (it: PayAhead, raise: number): ReadonlyArray<TaxStep> => {
  const { taxable } = it.working.withholding
  return hasSteps(it) ? stepsBetween((at) => whatIf(it, at - taxable).tax, taxable, taxable + raise) : []
}
