import { Result } from "effect"
import {
  handlePayroll, type Job, netOf, type PaidBy, type PayLineKind, type Payroll, type PayrollCommand, type PayStatement, paysOf
} from "../../src/contexts/payroll/index.ts"
import { type Day, Money, type PartId } from "../../src/shared-kernel/index.ts"
import { $, alberta, d, twiceMonthly } from "./build.ts"

/* Made-up pay statements and jobs, said in as few words as the check needs. */

let next = 0
export const partId = () => `00000000-0000-4000-a000-${String(++next).padStart(12, "0")}` as PartId

export type Said = readonly [name: string, kind: PayLineKind, dollars: number, yearToDate?: number]
/** A statement that adds up, whatever is on it. */
export const statement = (day: string, ...lines: ReadonlyArray<Said>): PayStatement => {
  const items = lines.map(([name, kind, dollars, toDate]) =>
    ({ id: partId(), name, kind, amount: $(dollars), ...(toDate === undefined ? {} : { yearToDate: $(toDate) }) }))
  return { id: partId(), payDate: d(day), items, net: netOf({ items }), note: "" }
}

export const jobOf = (more: Partial<Job> = {}): Job => ({
  employer: "Maple Widgets", periodsPerYear: 24, salary: [], rrspRate: 0, employerRRSPRate: 0, statements: [], otherIncome: Money.zero, extraRRSP: Money.zero, ...more
})

/** Twice a month, on the 15th and the last business day, before a weekend or holiday. */
export const paidTwiceMonthly = (start: string): PaidBy =>
  ({ schedule: { ...twiceMonthly(15, "last"), shift: "before", start: d(start) }, calendar: alberta, home: "AB" })

export const doing = (payroll: Payroll, ...commands: ReadonlyArray<PayrollCommand>): Payroll =>
  commands.reduce((so, command) => Result.getOrThrow(handlePayroll(so, command)), payroll)
export const filed = (job: Job, ...statements: ReadonlyArray<PayStatement>): Job =>
  doing({ main: job }, ...statements.map((statement) => ({ kind: "fileStatement", at: 0, statement }) as const)).main!

/** The pays that are worked out, not on a statement. */
export const coming = (job: Job, by: PaidBy, through: Day) => paysOf(job, by, through).filter((p) => p.working !== undefined)
