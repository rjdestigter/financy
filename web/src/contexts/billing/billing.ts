import { Match, Result, Schema } from "effect"
import type { Day, PartId, ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import type { Schedule } from "../scheduling/index.ts"
import { Bill, type Biller } from "./bill.ts"
import { isEstimable } from "./estimate.ts"
import { fitted } from "./fitting.ts"
import { byDate } from "./terms.ts"

/* Changing what's known of the bills. Each time one comes or goes, the template is worked out from them again. */

export type Billing = ReadonlyArray<Biller>

export type BillingCommand =
  /**
   * Adds a bill, or puts one in place of itself. The newest one of what's paid for a term says when that starts, and as of `today` its
   * payments keep to that.
   */
  | { readonly kind: "keepBill"; readonly item: ScheduledItemId; readonly bill: Bill; readonly today: Day }
  | { readonly kind: "removeBill"; readonly item: ScheduledItemId; readonly bill: PartId }

export class BillingRefusal extends Schema.TaggedError<BillingRefusal>()("BillingRefusal", { message: Schema.String }) {}

/** What's decided here rests on when the bills are paid, which scheduling knows. */
export interface BillingFacts {
  readonly scheduleOf: (item: ScheduledItemId) => Schedule | undefined
  readonly calendar: BusinessCalendar
}

const changed = (biller: Biller, received: ReadonlyArray<Bill>, schedule: Schedule, calendar: BusinessCalendar): Biller => {
  const now: Biller = { ...biller, received: received.toSorted(byDate) }, template = fitted(now, schedule, calendar)
  return template ? { ...now, template } : now
}

export const handleBilling = (billing: Billing, command: BillingCommand, { calendar, scheduleOf }: BillingFacts): Result.Result<Billing, BillingRefusal> => {
  const biller = billing.find((b) => b.item === command.item), schedule = scheduleOf(command.item)
  if (!biller || !schedule) return Result.fail(new BillingRefusal({ message: "That scheduled item has no bills." }))
  if (command.kind === "removeBill" && !biller.received?.some((b) => b.id === command.bill)) return Result.fail(new BillingRefusal({ message: "That bill isn't there any more." }))
  const others = (id: PartId) => (biller.received ?? []).filter((b) => b.id !== id)
  const received = Match.value(command).pipe(Match.discriminatorsExhaustive("kind")({
    keepBill: ({ bill }) => [...others(bill.id), bill],
    removeBill: ({ bill }) => others(bill)
  }))
  const now = changed(biller, received, schedule, calendar)
  if (now.template && !isEstimable(now.template)) {
    return Result.fail(new BillingRefusal({
      message: command.kind === "keepBill"
        ? "The bills after it can't be estimated from this one. Check how much it says was used."
        : "Without that bill, the ones to come can't be estimated. Check how much the others say was used."
    }))
  }
  return Result.succeed(billing.map((b) => (b === biller ? now : b)))
}

/** Without the bills of items that aren't there any more. */
export const withoutBillers = (billing: Billing, items: ReadonlyArray<ScheduledItemId>): Billing => billing.filter((b) => !items.includes(b.item))
