import { Result } from "effect"
import { change, type Household, type HouseholdCommand, jobsOf } from "../../contexts/household/index.ts"
import type { Category, CategoryRole } from "../../contexts/ledger/index.ts"
import { type Job, mostGross } from "../../contexts/payroll/index.ts"
import { type ScheduledItem, timesAYear } from "../../contexts/scheduling/index.ts"
import { type CategoryId, type Cents, type Day, Money, nameKey, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { type Dealt, type Fresh, NotDealt, refuse } from "../dealing.ts"
import { inflationOf } from "../looking-ahead.ts"

/* Adding a job: where it's deposited, and the categories that a pay is filed under. */

const together = (commands: ReadonlyArray<HouseholdCommand>): HouseholdCommand => (commands.length === 1 ? commands[0]! : { domain: "together", commands })

/** Money coming in on a schedule that no job is paid by yet. */
export const unusedDeposits = (h: Household): ReadonlyArray<ScheduledItem> => {
  const used = new Set(jobsOf(h).map((j) => j.ruleID))
  return h.scheduling.items.filter((i) => i.flow.kind === "income" && i.isActive && !used.has(i.id))
}

/** How often it pays in a year: as often as it's deposited, or twice a month for one with no rhythm. */
export const paysIn = (item: ScheduledItem | undefined): number => Math.round((item && timesAYear(item.schedule)) ?? 0) || 24

const offThePay: ReadonlyArray<readonly [CategoryRole, string]> =
  [["incomeTax", "Income tax"], ["cpp", "CPP"], ["ei", "EI"], ["rrspContribution", "RRSP"], ["payrollBenefits", "Benefit premiums"]]
const groupName = "Payroll deductions"

/** The categories that a pay needs and that aren't here yet. One that has the name already gets the job. */
export const categoriesForPay = ({ ledger: { categories } }: Household, { id }: Pick<Fresh, "id">): ReadonlyArray<HouseholdCommand> => {
  const has = (role: CategoryRole): boolean => categories.some((c) => c.role === role)
  const isNamed = (name: string) => (c: Category): boolean => c.role === undefined && nameKey(c.name) === nameKey(name)
  const inside = (group: CategoryId | undefined) => categories.filter((c) => c.kind === "inside" && c.parent === group)
  const under = (group: CategoryId, role: CategoryRole, name: string): ReadonlyArray<HouseholdCommand> => {
    const there = inside(group).find(isNamed(name))
    return has(role) ? [] : [{
      domain: "ledger", command: there ? { kind: "giveRole", category: there.id, role } : { kind: "addCategory", category: { id: id() as CategoryId, name, parent: group, role } }
    }]
  }
  const income = categories.find((c) => c.kind === "top" && c.isIncome), group = categories.find((c) => c.kind === "top" && isNamed(groupName)(c))
  const missing = offThePay.filter(([role]) => !has(role)), of = group?.id ?? (id() as CategoryId)
  return [
    ...(income ? under(income.id, "salary", "Salary") : []),
    ...(group || missing.length === 0 ? [] : [{ domain: "ledger", command: { kind: "addCategory", category: { id: of, name: groupName, parent: undefined } } } as const]),
    ...missing.flatMap(([role, name]) => under(of, role, name))
  ]
}

/** A job with nothing known of it but these. */
export const jobFor = (said: Pick<Job, "employer" | "periodsPerYear"> & Partial<Job>): Job =>
  ({ salary: [], rrspRate: 0, employerRRSPRate: 0, statements: [], otherIncome: Money.zero, extraRRSP: Money.zero, ...said })

export const adding = (h: Household, job: Job, fresh: Fresh): HouseholdCommand => together([...categoriesForPay(h, fresh), { domain: "payroll", command: { kind: "addJob", job } }])

export interface JobTyped {
  readonly deposit: ScheduledItemId
  readonly employer: string
  readonly gross: Cents
  readonly periodsPerYear: number
}

/** A new job, worked out from its gross from now on, with raises that keep up with prices. */
export const addJob = (h: Household, { deposit, employer, gross, periodsPerYear }: JobTyped, today: Day, fresh: Fresh): Result.Result<Dealt, NotDealt> => {
  if (gross <= 0) return refuse("Say what one pay comes to before anything is taken off.")
  if (gross > mostGross) return refuse("More than $10,000,000 a pay isn't forecast.")
  const command = adding(h, jobFor({ employer, periodsPerYear, ruleID: deposit, salary: [{ from: today, gross }], yearlyRaise: inflationOf(h) }), fresh)
  return Result.mapBoth(change(h, command), {
    onFailure: ({ message }) => new NotDealt({ message }), onSuccess: () => ({ command, says: `Added ${employer.trim()}: its pays are worked out from now on.` })
  })
}
