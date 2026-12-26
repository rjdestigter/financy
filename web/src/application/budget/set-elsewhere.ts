import { lastDayOf, monthOf, type SetBy } from "../../contexts/budgeting/index.ts"
import { businessCalendar } from "../../contexts/calendar/index.ts"
import { madeOf } from "../../contexts/forecast/index.ts"
import { type Household, jobsOf, schedulingFacts } from "../../contexts/household/index.ts"
import { type CategoryRole, register, settledCount } from "../../contexts/ledger/index.ts"
import { extraPaid, extrasPaid, payoffSchedule, regularPaid, splitter } from "../../contexts/mortgage/index.ts"
import { itemOccurrences, occurrences, settlements } from "../../contexts/scheduling/index.ts"
import { type CategoryId, type Cents, type Day, Days, Money, remembered } from "../../shared-kernel/index.ts"
import { sizeOfBill } from "../bills/expected-bills.ts"
import { inflationOf, lastDayAhead } from "../looking-ahead.ts"
import { payCharges, paysThrough } from "../pay/job-pays.ts"

/* What the household's pay, its bills and its mortgage come to in a month, under each category: the plans that nobody has to set. */

type Amounts = ReadonlyMap<CategoryId, Cents>
type Part = readonly [category: CategoryId | undefined, amount: Cents]

const summed = (parts: ReadonlyArray<Part>): Amounts => {
  const all = new Map<CategoryId, Cents>()
  for (const [category, amount] of parts) if (category !== undefined) all.set(category, Money.add(all.get(category) ?? Money.zero, amount))
  return all
}

/** How far a payment can be moved off its date. */
const furthestMove = 7

/** Each payment's bill once it's in, or what it's likely to be. One that's skipped isn't paid, also once its month is over. */
const ofBills = remembered((h: Household) => {
  const { calendar } = schedulingFacts(h), size = sizeOfBill(h, inflationOf(h)), settled = settlements(settledCount(h.ledger), h.scheduling.items), billed = new Set(h.billing.map((b) => b.item))
  const items = h.scheduling.items.filter((i) => i.isActive && i.flow.kind === "expense" && billed.has(i.id))
  return (month: Day): Amounts => summed(items.flatMap((item) => itemOccurrences(item, Days.addDays(month, -furthestMove), Days.addDays(lastDayOf(month), furthestMove), calendar)
    .filter((o) => o.actual >= month && o.actual <= lastDayOf(month) && !settled.isSkipped(item.id, o))
    .flatMap((o): ReadonlyArray<Part> => {
      const of = size(item, o.nominal)
      if (!of) return []
      const charges = of.charges ?? []
      return [...charges.map((c): Part => [c.category ?? item.category, c.amount]), [item.category, Money.subtract(of.amount, Money.sum(charges.map((c) => c.amount)))]]
    })))
})

/** The parts of the payments due, and what the extra ones take. One nothing can split stays whole under the mortgage's own category. */
const ofMortgage = (h: Household, today: Day): ((month: Day) => Amounts) => {
  const { mortgage } = h
  if (!mortgage) return () => new Map()
  const calendar = businessCalendar(h.daysOff), rows = register(h.ledger), schedule = payoffSchedule(mortgage, calendar), split = splitter(mortgage, rows, calendar, lastDayAhead(h, today))
  const settled = settlements(settledCount(h.ledger), h.scheduling.items), extras = extrasPaid(mortgage, rows, calendar)
  const inRole = (role: CategoryRole) => h.ledger.categories.find((c) => c.role === role)?.id
  const whole = inRole("mortgage"), extra = inRole("extraMortgage"), paid = rows.filter((r) => r.account === mortgage.payFromAccountID && r.posting.settles?.item === mortgage.paymentRuleID)
  return (month) => {
    const last = lastDayOf(month)
    return summed([
      ...occurrences(mortgage.paymentSchedule, month, last, calendar).filter((o) => !settled.isSkipped(mortgage.paymentRuleID, o)).flatMap((o): ReadonlyArray<Part> => {
        const went = paid.filter((r) => r.posting.settles!.nominal === o.nominal)[o.turn - 1], amount = went ? Money.negate(went.amount) : regularPaid(mortgage, schedule, o)
        if (amount === undefined) return []
        const parts = split({ nominal: o.nominal, turn: o.turn, amount, ...(went ? { day: went.day } : {}) })
        return parts ? madeOf({ split: parts }, h.ledger.categories).map((p): Part => [p.category ?? whole, Money.negate(p.amount)]) : [[whole, amount]]
      }),
      // What one took that went through, whatever became of its schedule, and what each still to come will take.
      ...extras.filter((x) => x.day >= month && x.day <= last).map((x): Part => [extra, x.amount]),
      ...mortgage.extras.filter((p) => p.enabled).flatMap((plan) => occurrences(plan.schedule, month, last, calendar)
        .filter((o) => !settled.isMatched(plan.id, o) && !settled.isSkipped(plan.id, o)).map((o): Part => [extra, extraPaid(plan, schedule, o) ?? Money.zero]))
    ])
  }
}

/** What comes off the pays of a month, those between paydays too. */
const ofPays = (h: Household) => (month: Day): Amounts => {
  const last = lastDayOf(month)
  return summed(jobsOf(h).flatMap((job) => paysThrough(h, job, Days.addDays(last, furthestMove))).filter(({ pay }) => pay.payDate >= month && pay.payDate <= last)
    .flatMap(({ pay }) => payCharges(h.ledger.categories, pay)).filter((c) => c.amount > 0).map((c): Part => [c.category, c.amount]))
}

/** What the pay, the mortgage or the bills come to in a month under each category. */
export const setIn = (h: Household, today: Day): ((by: SetBy, month: Day) => Amounts) => {
  let mortgage: ((month: Day) => Amounts) | undefined
  return (by, day) => {
    const month = monthOf(day)
    return by === "bills" ? ofBills(h)(month) : by === "mortgage" ? (mortgage ??= ofMortgage(h, today))(month) : ofPays(h)(month)
  }
}
