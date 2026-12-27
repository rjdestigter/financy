import { billsByPayment, type BillTemplate, type Charge, estimate, expectedBills, fitted, grownBy, pricedOn, typicalBill } from "../../contexts/billing/index.ts"
import type { SizeOf } from "../../contexts/forecast/index.ts"
import { type Household, schedulingFacts } from "../../contexts/household/index.ts"
import type { TypedLine } from "../../contexts/ledger/index.ts"
import { type Rise, riseFactor, type ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, type LineId, type PartId, remembered, type ScheduledItemId } from "../../shared-kernel/index.ts"

/* What the household's utilities are expected to come to: the bills that came, and what the next ones are likely to be. */

const byItem = remembered((h: Household) => {
  const { calendar } = schedulingFacts(h), items = new Map(h.scheduling.items.map((i) => [i.id, i]))
  return new Map(h.billing.flatMap((biller) => {
    const item = items.get(biller.item), expected = item?.flow.kind === "expense" ? expectedBills(biller, item.schedule, calendar) : undefined
    return item && expected ? [[item.id, { expected, template: biller.template!, priced: pricedOn(biller) }] as const] : []
  }))
})

/** Its amounts come from the bills that arrive for it. */
export const comesFromBills = (h: Household, { id }: Pick<ScheduledItem, "id">): boolean => byItem(h).has(id)

/** How an item's amounts rise. Prices worked out from the bills are the latest one's, so they rise from its year on. */
export const riseOf = (h: Household, { id, rises }: Pick<ScheduledItem, "id" | "rises">): Rise | undefined => {
  const priced = byItem(h).get(id)?.priced
  return rises && priced !== undefined ? { ...rises, from: Days.latest(rises.from, priced) } : rises
}

/** What the bill for a payment is likely to be, with prices grown as the forecast has them, also when one came for it. */
export const likelyCharges = (h: Household, item: ScheduledItem, template: BillTemplate, nominal: Day, inflation: number): ReadonlyArray<Charge> => {
  const rises = riseOf(h, item)
  return grownBy(rises ? riseFactor(rises, nominal, inflation) : 1, estimate(template, nominal))
}

/** About what one payment of it comes to, over the year ahead. Undefined when it isn't worked out from bills. */
export const typicalOf = (h: Household, { id }: Pick<ScheduledItem, "id">, today: Day): Cents | undefined => {
  const of = byItem(h).get(id)
  return of && typicalBill(of.template, today)
}

const used = new Intl.NumberFormat("en", { maximumFractionDigits: 1 })

/** "Bill of Nov 27, 2026", or before that "Estimate · 244 kWh, 4 GJ". */
export const sizeOfBill = (h: Household, inflation: number): SizeOf => {
  const bills = byItem(h)
  return (item, { nominal }) => {
    const of = bills.get(item.id)
    if (!of) return undefined
    const rises = riseOf(h, item)
    const { amount, bill, charges } = of.expected(nominal, rises ? riseFactor(rises, nominal, inflation) : 1), month = Days.civil(nominal).month
    const use = of.template.meters.map((m) => `${used.format(m.usage[month - 1] ?? 0)} ${m.unit}`).join(", ")
    return { amount, charges, detail: bill ? `Bill of ${Days.mediumDate(bill.date)}` : use === "" ? "Estimate" : `Estimate · ${use}` }
  }
}

/** The bill's lines as a payment's own. */
export const asLines = (charges: ReadonlyArray<Charge>, id: () => string): ReadonlyArray<TypedLine> => charges.map(({ amount, billLine, category, name, quantity, unit }) => ({
  amount, category,
  line: { id: id() as LineId, name, ...(quantity === undefined ? {} : { quantity }), ...(unit === undefined ? {} : { unit }), ...(billLine === undefined ? {} : { billLine }) }
}))

/** What the bill that a payment is for charged. Undefined when that hasn't come. */
export const chargedOn = (h: Household, item: ScheduledItemId, nominal: Day): { readonly amount: Cents; readonly charges: ReadonlyArray<Charge> } | undefined => {
  const found = byItem(h).get(item)?.expected(nominal)
  return found?.bill && found
}

/** The date of the payment a bill is for. Undefined when a later one is that payment's. */
export const paymentOfBill = (h: Household, item: ScheduledItemId, bill: PartId): Day | undefined => {
  const of = h.scheduling.items.find((i) => i.id === item), received = h.billing.find((b) => b.item === item)?.received ?? []
  return of && [...billsByPayment(received, of.schedule, schedulingFacts(h).calendar)].find(([, b]) => b.id === bill)?.[0]
}

/** What a payment was expected to come to before its bill came. A template that follows the bills has learned from that one too, so it's fitted to those before it. */
export const expectedBefore = (h: Household, { flow, id, rises, schedule }: ScheduledItem, nominal: Day, inflation: number): Cents | undefined => {
  const biller = flow.kind === "expense" ? h.billing.find((b) => b.item === id) : undefined, { calendar } = schedulingFacts(h)
  if (!biller?.template) return undefined
  const { received = [], template } = biller, bill = billsByPayment(received, schedule, calendar).get(nominal), before = bill ? received.filter((b) => b.date < bill.date) : []
  const then = template.followsBills && before.length > 0 ? fitted({ ...biller, received: before }, schedule, calendar) ?? template : template
  return expectedBills({ ...biller, received: [], template: then }, schedule, calendar)?.(nominal, rises ? riseFactor(rises, nominal, inflation) : 1).amount
}
