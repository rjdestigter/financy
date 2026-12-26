import { Match, Result } from "effect"
import type { CategoryId, Day, PartId, ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import type { Schedule } from "../scheduling/index.ts"
import { type Bill, type Biller, type BillTemplate, hasTemplate } from "./bill.ts"
import { fitted } from "./fitting.ts"
import { BillingRefusal, changedTemplate, type TemplateChange } from "./template.ts"
import { byDate } from "./terms.ts"

/* Changing what's known of the bills. Each time one comes or goes, the template is worked out from them again. */

export type Billing = ReadonlyArray<Biller>

export type BillingCommand =
  /**
   * Adds a bill, or puts one in place of itself. The newest one of what's paid for a term says when that starts, and as of `movesPayments`
   * its payments keep to that. Without it they stay where they are.
   */
  | { readonly kind: "keepBill"; readonly item: ScheduledItemId; readonly bill: Bill; readonly movesPayments?: Day }
  | { readonly kind: "removeBill"; readonly item: ScheduledItemId; readonly bill: PartId }
  /** Says how an item's bills are made up, when nothing did. Bills it had stay. */
  | { readonly kind: "setUp"; readonly item: ScheduledItemId; readonly template: BillTemplate }
  | { readonly kind: "changeTemplate"; readonly item: ScheduledItemId; readonly change: TemplateChange }

/** What's decided here rests on when the bills are paid, which scheduling knows. */
export interface BillingFacts {
  readonly scheduleOf: (item: ScheduledItemId) => Schedule | undefined
  readonly calendar: BusinessCalendar
  readonly hasCategory: (category: CategoryId) => boolean
}

const changed = (biller: Biller, received: ReadonlyArray<Bill>, schedule: Schedule, calendar: BusinessCalendar): Biller => {
  const now: Biller = received.length === 0 && biller.received === undefined ? biller : { ...biller, received: received.toSorted(byDate) }, template = fitted(now, schedule, calendar)
  return template ? { ...now, template } : now
}

export const handleBilling = (billing: Billing, command: BillingCommand, { calendar, hasCategory, scheduleOf }: BillingFacts): Result.Result<Billing, BillingRefusal> => {
  const biller = billing.find((b) => b.item === command.item), schedule = scheduleOf(command.item)
  if (command.kind === "setUp" && schedule) {
    if (hasTemplate(biller)) return Result.fail(new BillingRefusal({ message: "It has a breakdown already." }))
    return Result.succeed(biller ? billing.map((b) => (b === biller ? { ...b, template: command.template } : b)) : [...billing, { item: command.item, template: command.template }])
  }
  if (!biller || !schedule || command.kind === "setUp") return Result.fail(new BillingRefusal({ message: "That scheduled item has no bills." }))
  if (command.kind === "changeTemplate") {
    if (!biller.template) return Result.fail(new BillingRefusal({ message: "Nothing says how its bills are made up." }))
    return Result.map(changedTemplate(biller.template, command.change, hasCategory), (template) => {
      const now: Biller = { ...biller, template }
      // Worked out from all of them again as soon as that's asked for.
      return billing.map((b) => (b !== biller ? b : command.change.kind === "follow" ? changed(now, now.received ?? [], schedule, calendar) : now))
    })
  }
  if (command.kind === "removeBill" && !biller.received?.some((b) => b.id === command.bill)) return Result.fail(new BillingRefusal({ message: "That bill isn't there any more." }))
  const others = (id: PartId) => (biller.received ?? []).filter((b) => b.id !== id)
  const received = Match.value(command).pipe(Match.discriminatorsExhaustive("kind")({
    keepBill: ({ bill }) => [...others(bill.id), bill],
    removeBill: ({ bill }) => others(bill)
  }))
  return Result.succeed(billing.map((b) => (b === biller ? changed(b, received, schedule, calendar) : b)))
}

/** Without the bills of items that aren't there any more. */
export const withoutBillers = (billing: Billing, items: ReadonlyArray<ScheduledItemId>): Billing => billing.filter((b) => !items.includes(b.item))
