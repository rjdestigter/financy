import { Result } from "effect"
import {
  type Bill, type BillLine, billsByPayment, type BillTemplate, type BillTemplateLine, isMetered, isPaidForATerm, type LineDetails, type Meter, type TemplateChange, totalOfBill
} from "../../contexts/billing/index.ts"
import { businessCalendar } from "../../contexts/calendar/index.ts"
import type { Household, HouseholdCommand } from "../../contexts/household/index.ts"
import { type ScheduledItem, typicalAmount } from "../../contexts/scheduling/index.ts"
import { type Day, Days, type LineId, Money, type PartId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { type Dealing, doing, type Fresh, NotDealt, refuse, together } from "../dealing.ts"
import { inflationOf } from "../looking-ahead.ts"
import { likelyCharges } from "./expected-bills.ts"
import { keepingBill } from "./file-bill.ts"
import type { BillerHere } from "./history.ts"

/* Changing a utility's bills and how they're worked out, on the Bills screen. */

const fixedLine = (id: PartId, name: string, fixed = Money.zero): BillTemplateLine => ({ id, name, basis: "fixed", perUnit: 0, perDay: 0, fixed, rate: 0, isUsage: false })
/** Days a bill covers until the ones that come say. */
const usualDays = 30.4

/** What says how an item's bills are made up. */
export const breakingDown = ({ id, isEstimate }: Pick<ScheduledItem, "id" | "isEstimate">, template: BillTemplate, today: Day): HouseholdCommand => together([
  { domain: "billing", command: { kind: "setUp", item: id, template } },
  ...(isEstimate ? [{ domain: "scheduling", command: { kind: "editItem", item: id, edit: { isEstimate: false, amountVaries: true }, today } } as const] : [])
])
/** Whether it had a breakdown that was removed, which comes back when it's set up again. */
export const wasRemoved = (h: Household, item: ScheduledItemId): boolean => (h.billing.find((b) => b.item === item)?.template?.setAside?.length ?? 0) > 0

/** Breaks its bills down, to start with into one line that's all of it, or as it was when that was removed. What has bills isn't an estimate of everyday spending any more. */
export const setUpBreakdown = (h: Household, { amount, id, isEstimate, name }: ScheduledItem, today: Day, fresh: Fresh): Dealing => {
  const line = fixedLine(fresh.id() as PartId, name, typicalAmount(amount)), template: BillTemplate = { meters: [], lines: [line], days: usualDays, followsBills: true }
  return doing(h, breakingDown({ id, isEstimate }, template, today), wasRemoved(h, id) ? `Brought back the breakdown for ${name}, as it was before you removed it.` : `Set up a breakdown for ${name}.`)
}

const changing = (h: Household, item: ScheduledItemId, change: TemplateChange, says: string): Dealing => doing(h, { domain: "billing", command: { kind: "changeTemplate", item, change } }, says)

export const editLine = (h: Household, { item }: BillerHere, { id, name }: BillTemplateLine, details: LineDetails): Dealing =>
  changing(h, item.id, { kind: "editLine", line: id, details }, details.name === undefined ? `Changed “${name}” on ${item.name}'s estimate.` : `Renamed “${name}” to “${details.name.trim()}”.`)
export const removeLine = (h: Household, { item }: BillerHere, { id, name }: BillTemplateLine): Dealing =>
  changing(h, item.id, { kind: "removeLine", line: id }, `Deleted “${name}” from ${item.name}'s estimate.`)

/** A line or a meter that's new, and the id it got: it's opened to be changed. */
interface Added { readonly id: PartId; readonly dealt: Dealing }
export const addLine = (h: Household, { item }: BillerHere, fresh: Fresh): Added => {
  const id = fresh.id() as PartId
  return { id, dealt: changing(h, item.id, { kind: "addLine", line: fixedLine(id, "New charge") }, `Added a line to ${item.name}'s estimate.`) }
}
export const addMeter = (h: Household, { item }: BillerHere, fresh: Fresh): Added => {
  const id = fresh.id() as PartId
  return { id, dealt: changing(h, item.id, { kind: "addMeter", meter: { id, name: "Meter", unit: "units", usage: Array<number>(12).fill(0) } }, `Added a meter to ${item.name}'s estimate.`) }
}
export const editMeter = (h: Household, { item }: BillerHere, { id, name }: Meter, details: Partial<Pick<Meter, "name" | "unit">>): Dealing =>
  changing(h, item.id, { kind: "editMeter", meter: id, details }, `Changed the ${details.name?.trim() ?? name} meter.`)
export const removeMeter = (h: Household, { item }: BillerHere, { id, name }: Meter): Dealing => changing(h, item.id, { kind: "removeMeter", meter: id }, `Deleted the ${name} meter.`)
export const setUse = (h: Household, { item }: BillerHere, { id, name }: Meter, month: number, used: number): Dealing =>
  changing(h, item.id, { kind: "setUse", meter: id, month, used }, `Changed ${Days.monthNames[month - 1]}'s ${name}.`)
export const followBills = (h: Household, { item }: BillerHere, follows: boolean): Dealing =>
  changing(h, item.id, { kind: "follow", follows }, follows ? `${item.name}'s rates and use are worked out from its bills.` : `${item.name}'s rates and use stay as you set them.`)
export const removeBreakdown = (h: Household, { item }: BillerHere): Dealing =>
  changing(h, item.id, { kind: "removeLines" }, `Removed the breakdown for ${item.name}; its bills are kept.`)

// ── A bill ──────────────────────────────────────────────────────────────────────────────────────────────────────────

/** How long after the period a bill usually has its date, and how long after that it's paid when its schedule doesn't say. */
const datedAfter = 14, paidAfter = 20

/**
 * A bill that says what the next one is likely to, to be written over with what it does say. What's paid for a term, such as a year,
 * starts without the days it covers: a guess that's off by much would change the price of a whole term.
 */
export const billToFill = (h: Household, { biller: { template }, item }: BillerHere, today: Day, fresh: Fresh): Bill => {
  const { schedule } = item
  const to = Days.addDays(today, -datedAfter), covers = isPaidForATerm(schedule) ? {} : { from: Days.addDays(to, 1 - Math.trunc(template.days)), to }
  const empty: Bill = { id: fresh.id() as PartId, date: today, ...covers, note: "", readings: [], lines: [] }
  const paid = [...billsByPayment([empty], schedule, businessCalendar(h.daysOff)).keys()][0] ?? Days.addDays(today, paidAfter), month = Days.civil(paid).month
  return {
    ...empty,
    readings: template.meters.map((m) => ({ meterID: m.id, amount: m.usage[month - 1] ?? 0 })),
    lines: likelyCharges(h, item, template, paid, inflationOf(h)).map(({ amount, billLine, category, name, quantity, unit }): BillLine => ({
      id: fresh.id() as LineId, name, amount, ...(billLine === undefined ? {} : { billLineID: billLine }), ...(category === undefined ? {} : { categoryID: category }),
      ...(quantity === undefined ? {} : { quantity }), ...(unit === undefined ? {} : { unit })
    }))
  }
}

/** The template's line of one that charges by a meter: its quantity is what that meter read. */
export const isReadBy = ({ biller: { template } }: BillerHere, line: PartId | undefined, meter: PartId): boolean =>
  template.lines.some((l) => l.id === line && isMetered(l) && l.meterID === meter)

/** Adds a bill, or changes one. Its payments stay on their days: only a file that says when a term starts moves them. */
export const saveBill = (h: Household, { biller, item }: BillerHere, bill: Bill, today: Day, fresh: Fresh): Dealing => {
  const was = biller.received?.find((b) => b.id === bill.id), isNew = was === undefined, date = Days.mediumDate(bill.date)
  if (bill.date !== was?.date && bill.date > Days.addMonths(today, 1)) return Result.fail(new NotDealt({ message: "That's more than a month from now. Check the date on the bill." }))
  return Result.mapBoth(keepingBill(h, item.id, bill, undefined, fresh), {
    onFailure: ({ message }) => new NotDealt({ message }),
    onSuccess: ({ command, paid }) => ({ command, says: [isNew ? `Added the ${date} bill: ${Money.formatMoney(totalOfBill(bill))}.` : `Changed the ${date} bill.`, ...(paid === undefined ? [] : [paid.full])].join(" ") })
  })
}
/** Keeps a copy of the bill itself with it. `fileName` is what the person called it. */
export const attachDocument = (h: Household, item: ScheduledItemId, id: PartId, document: string, fileName: string): Dealing => {
  const bill = h.billing.find((b) => b.item === item)?.received?.find((b) => b.id === id)
  return bill ? doing(h, { domain: "billing", command: { kind: "keepBill", item, bill: { ...bill, document } } }, `Attached ${fileName} to the ${Days.mediumDate(bill.date)} bill.`)
    : refuse("That bill isn't there any more, so nothing was attached.")
}
export const deleteBill = (h: Household, { item }: BillerHere, { date, id }: Bill): Dealing =>
  doing(h, { domain: "billing", command: { kind: "removeBill", item: item.id, bill: id } }, `Deleted the ${Days.mediumDate(date)} bill.`)
