import { type Cents, Days, Money } from "../../shared-kernel/index.ts"
import type { Province } from "../calendar/index.ts"
import { employmentIn, type Job } from "./job.ts"
import { benefitsOf, employerRRSPOf, grossOf, hasQPIP, insurableBenefitsOf, type Pay, type PayLineKind, type PayStatement, totalOf } from "./pay.ts"
import { afterPay, employmentOf } from "./pays.ts"
import { withholdingTables } from "./tables/index.ts"
import { newYear, withhold } from "./withholding.ts"

/* A statement held against the calculator: how sure coming pays can be. */

export interface Compared {
  readonly kind: PayLineKind
  readonly stated: Cents
  readonly calculated: Cents
}

/** Where a statement's pay was taxed. */
export const employmentOn = (s: PayStatement, job: Job, home: Province): Province => (hasQPIP(s) ? "QC" : employmentIn(job, home))

/**
 * What the calculator makes of a statement's own pay. `before` are the job's pays, of which those earlier in the year count. The
 * statement's year-to-date figures win over them, less this pay. Income tax in Quebec isn't compared: its own isn't built yet.
 */
export const comparedWithCalculator = (s: PayStatement, job: Job, before: ReadonlyArray<Pay>, home: Province): ReadonlyArray<Compared> => {
  const isEarlier = ({ payDate }: Pay): boolean => payDate < s.payDate && Days.civil(payDate).year === Days.civil(s.payDate).year
  const through = afterPay(before.filter(isEarlier).toSorted((a, b) => a.payDate - b.payDate).reduce(afterPay, newYear), s)
  const less = (toDate: Cents, own: Cents): Cents => Money.subtract(toDate, own)
  const at = employmentOn(s, job, home)
  const made = withhold(
    { gross: grossOf(s), benefits: benefitsOf(s), insurableBenefits: insurableBenefitsOf(s), rrsp: Money.add(totalOf(s, "rrsp"), employerRRSPOf(s)) },
    {
      cpp: less(through.cpp, totalOf(s, "cpp")), cpp2: less(through.cpp2, totalOf(s, "cpp2")), ei: less(through.ei, totalOf(s, "ei")),
      pensionable: less(through.pensionable, employmentOf(s))
    },
    job.periodsPerYear, withholdingTables(s.payDate, at)
  )
  const kinds = [...(at === "QC" ? [] : ["incomeTax"] as const), "cpp", "cpp2", "ei"] as const
  return kinds.map((kind) => ({ kind, stated: totalOf(s, kind), calculated: made[kind] }))
}
