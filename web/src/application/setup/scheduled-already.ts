import { type Household, schedulingFacts } from "../../contexts/household/index.ts"
import { goesOn, type ScheduledItem, timesAYear } from "../../contexts/scheduling/index.ts"
import type { Day } from "../../shared-kernel/index.ts"

/* What a household has scheduled so far, as setting it up counts it. */

export interface Regular { readonly income: ReadonlyArray<ScheduledItem>; readonly expense: ReadonlyArray<ScheduledItem>; readonly transfer: ReadonlyArray<ScheduledItem>; readonly over: ReadonlyArray<ScheduledItem> }
/** What still repeats. A one-time item, or one past its last date, puts nothing regular in the forecast. */
export const regularIn = (h: Household, today: Day): Regular => {
  const { calendar } = schedulingFacts(h), active = h.scheduling.items.filter((i) => i.isActive), repeats = (i: ScheduledItem) => timesAYear(i.schedule) !== undefined && goesOn(i.schedule, today, calendar)
  const of = (kind: ScheduledItem["flow"]["kind"]) => active.filter((i) => i.flow.kind === kind && repeats(i))
  return { income: of("income"), expense: of("expense"), transfer: of("transfer"), over: active.filter((i) => !repeats(i)) }
}

const count = (n: number, one: string, more = `${one}s`): ReadonlyArray<string> => (n === 0 ? [] : [`${n} ${n === 1 ? one : more}`])
/** "1 income, 3 bills and payments" */
export const regularWords = ({ expense, income, transfer }: Regular): string =>
  [...count(income.length, "income"), ...count(expense.length, "bill or payment", "bills and payments"), ...count(transfer.length, "transfer")].join(", ")
