import { Match, Result } from "effect"
import { type CategoryId, type Day, Days, type PartId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import type { Schedule } from "../scheduling/index.ts"
import { type Bill, type Biller, type BillTemplate, hasTemplate, mostUsed } from "./bill.ts"
import { isEstimable } from "./estimate.ts"
import { fitted } from "./fitting.ts"
import { BillingRefusal, broughtBack, changedTemplate, type TemplateChange } from "./template.ts"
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
  /** Says how an item's bills are made up, when nothing did. Bills it had stay, and a breakdown that was removed comes back instead of `template`. */
  | { readonly kind: "setUp"; readonly item: ScheduledItemId; readonly template: BillTemplate }
  | { readonly kind: "changeTemplate"; readonly item: ScheduledItemId; readonly change: TemplateChange }

/** What's decided here rests on when the bills are paid, which scheduling knows. */
export interface BillingFacts {
  readonly scheduleOf: (item: ScheduledItemId) => Schedule | undefined
  readonly calendar: BusinessCalendar
  readonly hasCategory: (category: CategoryId) => boolean
}

/** One bill a day: a file's takes the place of the one with its date, so two would leave it guessing. A bill that shared its date before can. */
const problemWithBill = (bill: Bill, { received = [] }: Biller): string | undefined => {
  const was = received.find((b) => b.id === bill.id)
  return bill.lines.length === 0 ? "A bill has at least one line."
    : bill.readings.some((r) => !Number.isFinite(r.amount)) ? "Type a number for what was used."
    : [...bill.readings.map((r) => r.amount), ...bill.lines.map((l) => l.quantity ?? 0)].some((n) => Math.abs(n) > mostUsed) ? `Something used is past ${mostUsed.toLocaleString("en-CA")}. Check it.`
    : bill.readings.some((r) => r.amount < 0) ? "Use can't be less than zero."
    : bill.from !== undefined && bill.to !== undefined && bill.to < bill.from ? "Its period ends before it starts."
    : was?.date !== bill.date && received.some((b) => b.date === bill.date) ? `There's a bill from ${Days.mediumDate(bill.date)} already. Change that one instead.` : undefined
}

const changed = (biller: Biller, received: ReadonlyArray<Bill>, schedule: Schedule, calendar: BusinessCalendar): Biller => {
  const now: Biller = received.length === 0 && biller.received === undefined ? biller : { ...biller, received: received.toSorted(byDate) }, template = fitted(now, schedule, calendar)
  return template ? { ...now, template } : now
}

export const handleBilling = (billing: Billing, command: BillingCommand, { calendar, hasCategory, scheduleOf }: BillingFacts): Result.Result<Billing, BillingRefusal> => {
  const biller = billing.find((b) => b.item === command.item), schedule = scheduleOf(command.item)
  if (command.kind === "setUp" && schedule) {
    if (hasTemplate(biller)) return Result.fail(new BillingRefusal({ message: "It has a breakdown already." }))
    const back = biller?.template && broughtBack(biller.template)
    return Result.succeed(biller ? billing.map((b) => (b !== biller ? b : back ? changed({ ...b, template: back }, b.received ?? [], schedule, calendar) : { ...b, template: command.template })) : [...billing, { item: command.item, template: command.template }])
  }
  if (!biller || !schedule || command.kind === "setUp") return Result.fail(new BillingRefusal({ message: "That scheduled item has no bills." }))
  if (command.kind === "changeTemplate") {
    if (!biller.template) return Result.fail(new BillingRefusal({ message: "Nothing says how its bills are made up." }))
    return Result.flatMap(changedTemplate(biller.template, command.change, hasCategory), (template) => {
      // Worked out from all of them again as soon as that's asked for.
      const typed: Biller = { ...biller, template }, now = command.change.kind === "follow" ? changed(typed, typed.received ?? [], schedule, calendar) : typed
      return now.template && !isEstimable(now.template) ? Result.fail(new BillingRefusal({ message: "That makes a bill more than Financy can keep. Check the figure." })) : Result.succeed(billing.map((b) => (b === biller ? now : b)))
    })
  }
  if (command.kind === "removeBill" && !biller.received?.some((b) => b.id === command.bill)) return Result.fail(new BillingRefusal({ message: "That bill isn't there any more." }))
  const wrong = command.kind === "keepBill" ? problemWithBill(command.bill, biller) : undefined
  if (wrong !== undefined) return Result.fail(new BillingRefusal({ message: wrong }))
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
/** What bills and their breakdowns file under one category, under another, or under none. */
export const refiledBilling = (billing: Billing, from: CategoryId, into: CategoryId | undefined): Billing => {
  const refiled = <L extends { readonly categoryID?: CategoryId }>(lines: ReadonlyArray<L>): ReadonlyArray<L> => lines.map((l) => {
    if (l.categoryID !== from) return l
    const { categoryID: _, ...line } = l
    return { ...line, ...(into === undefined ? {} : { categoryID: into }) } as L
  })
  return billing.map(({ received, template, ...b }) => ({
    ...b,
    ...(template && { template: { ...template, lines: refiled(template.lines), ...(template.setAside ? { setAside: refiled(template.setAside) } : {}) } }),
    ...(received && { received: received.map((bill) => ({ ...bill, lines: refiled(bill.lines) })) })
  }))
}
/** Whether a utility's bills, or how they're made up, have something under a category. */
export const billsInto = ({ received = [], template }: Biller, category: CategoryId): boolean => [...(template?.lines ?? []), ...received.flatMap((b) => b.lines)].some((l) => l.categoryID === category)

export const withoutBillers = (billing: Billing, items: ReadonlyArray<ScheduledItemId>): Billing => billing.filter((b) => !items.includes(b.item))
