import { Result } from "effect"
import { type Bill, type BillHistory, billHistory, type BillParts, type BillTemplateLine, changeOf } from "../../../contexts/billing/index.ts"
import type { Household } from "../../../contexts/household/index.ts"
import { type Day, Money, nameKey } from "../../../shared-kernel/index.ts"
import { type BillerHere, billersHere, changesShown, estimateOf, nextOf } from "../../bills/history.ts"
import { type NotDealt, refuse } from "../../dealing.ts"
import { day, type Given, text } from "../arguments.ts"
import { howOften } from "../how-often.ts"
import { type Asked, dollars, shows, tool } from "../tool.ts"
import { iso } from "../words.ts"

/* What each bill was made of, as the Bills screen shows it. */

/** The most listed line by line: a year of monthly ones, and the same month a year earlier. */
const mostBills = 13

/** Without a long number in it, together or in groups: an account number typed into a name isn't passed on. */
const clean = (name: string): string => name.replace(/\d(?:[\s.\p{Pd}/()_]*\d){5,}/gu, "…")

const wholePercent = (share: number): number => Math.sign(share) * Math.round(Math.abs(share) * 100)
/** Cents for one unit, in dollars, to the thousandth of a cent. */
const perUnit = (cents: number): number => Number((cents / 100).toFixed(5))
const quantity = (q: number): number => Number(q.toFixed(3))

const takes = {
  biller: text("One biller by name, as the overview lists it. Every biller, in short, when left out."),
  through: day("yyyy-mm-dd, with `biller`: list only bills dated up to this day, to reach ones older than the 13 newest.")
}

// ── Which biller ────────────────────────────────────────────────────────────────────────────────────────────────────

const quoted = (names: ReadonlyArray<string>): string => names.map((n) => `“${clean(n)}”`).join(", ")
/** A name fits as it is, and without its long number. */
const keysOf = (name: string): ReadonlyArray<string> => [name, clean(name)].map(nameKey).filter((k) => k !== "")

/** Every biller called that, or else the only one whose name has it in it or is in it. */
const billersNamed = (h: Household, all: ReadonlyArray<BillerHere>, sent: string): Result.Result<ReadonlyArray<BillerHere>, NotDealt> => {
  const key = nameKey(sent), names = all.map((b) => b.item.name), same = all.filter((b) => keysOf(b.item.name).includes(key))
  if (same.length > 0) return Result.succeed(same)
  // Before a part of a name: “Enmax” without a breakdown isn't “Enmax Home”.
  const without = h.scheduling.items.find((i) => keysOf(i.name).includes(key))
  if (without) return refuse(`${clean(without.name)} is scheduled but has no bill breakdown, so there are no bills to show. get_calendar shows its payments. Billers with one: ${quoted(names)}.`)
  const near = key === "" ? [] : all.filter((b) => keysOf(b.item.name).some((k) => k.includes(key) || key.includes(k)))
  if (near.length === 1) return Result.succeed(near)
  return refuse(near.length > 1 ? `\`biller\` “${clean(sent)}” could be ${quoted(near.map((b) => b.item.name))}. Give the whole name.`
    : `No biller is called “${clean(sent)}”. The billers are ${quoted(names)}.`)
}

// ── One biller ──────────────────────────────────────────────────────────────────────────────────────────────────────

const inShort = (h: Household, b: BillerHere, { average, bills, changes, recent, useShare }: BillHistory, today: Day) => {
  const last = bills.at(-1), next = nextOf(h, b, today), { biller: { template: { meters } }, item } = b
  return {
    biller: clean(item.name), howOften: howOften(item.schedule), bills: bills.length, meters: meters.length > 0 ? meters.map((m) => clean(m.name)) : undefined,
    lastBill: last && { date: iso(last.bill.date), total: dollars(last.total) },
    averageBill: average === undefined ? undefined : { amount: dollars(average), ofLastBills: recent.length },
    shareForUsePercent: useShare === undefined ? undefined : wholePercent(useShare),
    nextPayment: next && { due: iso(next.day), amount: dollars(Money.negate(next.amount)), estimated: !next.isBilled },
    priceChanges: changes.length === 0 ? undefined : changes.slice(0, changesShown).map((c) => ({
      line: clean(c.line), per: c.per, before: perUnit(c.from), now: perUnit(c.to), changePercent: wholePercent(changeOf(c)), fromBillDated: iso(c.day)
    }))
  }
}

const oneBill = ({ biller: { template: { meters } } }: BillerHere) => ({ bill, fees, meters: used, tax, total, use }: BillParts) => {
  const { date, from, lines, to }: Bill = bill
  return {
    date: iso(date), total: dollars(total), use: dollars(use), deliveryAndFees: dollars(fees), tax: dollars(tax),
    ...(from === undefined || to === undefined ? {} : { from: iso(from), to: iso(to), days: to - from + 1 }),
    readings: used.length === 0 ? undefined : used.map((u) => {
      const meter = meters.find((m) => m.id === u.meter)
      return { meter: clean(meter?.name ?? ""), unit: meter?.unit, used: quantity(u.used), pricePerUnit: u.price === undefined ? undefined : perUnit(u.price) }
    }),
    lines: lines.map((l) => ({
      name: clean(l.name), amount: dollars(l.amount), quantity: l.quantity === undefined ? undefined : quantity(l.quantity),
      unit: l.quantity === undefined ? undefined : l.unit || undefined, pricePerUnit: l.quantity === undefined || l.quantity <= 0 ? undefined : perUnit(l.amount / l.quantity)
    }))
  }
}

const added = (bills: ReadonlyArray<BillParts>) => {
  const first = bills[0], last = bills.at(-1)
  return first && last && { count: bills.length, total: dollars(Money.sum(bills.map((b) => b.total))), from: iso(first.bill.date), through: iso(last.bill.date) }
}

const charged: Readonly<Record<BillTemplateLine["basis"], string>> = { usage: "Per unit used", daily: "Per day", dailyAndUsage: "Per day and per unit", fixed: "Same each bill", tax: "Tax on the other lines" }

/** The rest of a biller's page: its use, each bill, and how the next one is estimated. */
const inFull = (h: Household, b: BillerHere, { bills, meters }: BillHistory, through: Day | undefined, today: Day) => {
  const { biller: { template } } = b, upTo = bills.filter((x) => through === undefined || x.bill.date <= through), shown = upTo.slice(-mostBills), estimate = estimateOf(h, b, today)
  const used = meters.filter((m) => m.points.length > 0)
  return {
    useOverLastBills: used.length === 0 ? undefined : used.map(({ meter, points, prices, total }) => ({
      meter: clean(meter.name), unit: meter.unit, used: quantity(total), ofLastBills: points.length,
      firstPricePerUnit: prices && perUnit(prices.first), lastPricePerUnit: prices && perUnit(prices.last)
    })),
    billsNewestFirst: shown.toReversed().map(oneBill(b)),
    olderBills: added(upTo.slice(0, upTo.length - shown.length)), newerBills: added(bills.slice(upTo.length)),
    nextBillEstimate: {
      total: dollars(estimate.total), forPaymentOn: iso(estimate.day), ratesAndUseFrom: template.followsBills && bills.length > 0 ? "the bills received" : "what's set on the Bills screen",
      lines: estimate.lines.map(({ amount, line, rate }) => {
        const meter = template.meters.find((m) => m.id === line.meterID)
        return { name: clean(line.name), charged: charged[line.basis], rate, amount: dollars(amount), meter: meter && clean(meter.name), ends: line.ends === undefined ? undefined : iso(line.ends) }
      }),
      typicalUseJanuaryToDecember: template.meters.length === 0 ? undefined : template.meters.map((m) => ({ meter: clean(m.name), unit: m.unit, used: Array.from({ length: 12 }, (_, i) => quantity(m.usage[i] ?? 0)) }))
    }
  }
}

const billerAsked = (h: Household, b: BillerHere, isInFull: boolean, through: Day | undefined, today: Day) => {
  const history = billHistory(b.biller), more = history.changes.length - changesShown
  const { newerBills, olderBills, ...full } = isInFull ? inFull(h, b, history, through, today) : {}
  const leftOut = { olderPriceChanges: more > 0 ? more : undefined, olderBills, newerBills }
  return { ...inShort(h, b, history, today), ...full, leftOut: Object.values(leftOut).some((x) => x !== undefined) ? leftOut : undefined }
}

const bills = ({ biller: name, through }: Given<typeof takes>, { household: h, today }: Asked) => Result.gen(function*() {
  const all = billersHere(h)
  if (through !== undefined && name === undefined) return yield* refuse("`through` needs `biller`, the one whose bills to list.")
  if (all.length === 0) {
    return yield* shows({ today: iso(today), billers: [], notes: ["No biller has a bill breakdown yet. The person sets one up on Financy's Bills screen, or an assistant does from a bill with set_up_biller."] })
  }
  const picked = name === undefined ? all : yield* billersNamed(h, all, name), billers = picked.map((b) => billerAsked(h, b, name !== undefined, through, today))
  return yield* shows({
    today: iso(today), billers, notes: [
      "A bill's lines add up to its total. A negative line is a credit, and a negative total is money the biller owes back.",
      "Prices per unit are in dollars. `priceChanges` compares a line's price with the last bill's that had it, newest first; a line under $5 is left out.",
      "A next payment with `estimated` true is worked out from the biller's rates and typical use that month, not a bill received.",
      ...(name === undefined ? ["This is the overview. Give `biller` for one biller's bills line by line, its use and the next one's estimate."] : []),
      ...(billers.some((b) => b.leftOut) ? [`Not everything is listed: \`leftOut\` counts and adds up the rest.${name === undefined ? "" : " `through` reaches older bills."}`] : []),
      ...(name !== undefined && picked.some((b) => (b.biller.received ?? []).some((r) => r.note !== "")) ? ["Some bills have a note. It isn't given, as it can hold an account number; the Bills screen shows it."] : [])
    ]
  })
})

export const seeingBills = { get_bills: tool("What each bill was made of, as the app's Bills screen shows it, to answer \"why did my hydro bill go up?\", \"what do my bills cost?\" or \"how much power did we use?\". Without `biller`, a short overview of every biller with a bill breakdown (power, gas, water, internet, phone and the like): what it meters (which says whose bill is the power bill), the last bill, the average, the next payment and the latest price changes. With `biller`, also its bills newest first, each with its total, lines, use on each meter and price per unit, and how the next bill is estimated. It's about bills received and their prices: for what's due on which day, or payments with no breakdown (rent, subscriptions), use get_calendar.", takes, bills) }
