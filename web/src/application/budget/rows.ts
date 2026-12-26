import {
  type BudgetMonth, type BudgetNode, elsewhereIn, type PlanRow, placeOf, planOf, plannedIn, sectionName
} from "../../contexts/budgeting/index.ts"
import { type Household, isRegular, schedulingFacts } from "../../contexts/household/index.ts"
import { categoryPath, register } from "../../contexts/ledger/index.ts"
import { itemOccurrences, scheduledAmount, timesAYear } from "../../contexts/scheduling/index.ts"
import { type CategoryId, type Cents, type Day, Days, Money, type RowId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { expectedBefore } from "../bills/expected-bills.ts"
import { outlook } from "../household-forecast.ts"
import { inflationOf } from "../looking-ahead.ts"
import { recordedIn, scheduledIn } from "./counting.ts"

/* What's behind each row of a month's budget: the payments in it, and what sets the bills. */

// ── What's in a row ─────────────────────────────────────────────────────────────────────────────────────────────────

/** One part of a payment, as far as a row counts it. */
export interface BudgetEntry {
  readonly key: string
  readonly day: Day
  readonly name: string
  /** Its line, when it's a part of a payment. */
  readonly part: string | undefined
  /** Money out. Below zero is money in. */
  readonly out: Cents
  readonly category: CategoryId | undefined
  /** What to open. Undefined while it's still to come. */
  readonly row: RowId | undefined
}

/** Everything that counts under some categories in a month, the newest first, and then what's still to come. They add up to the row. */
export const entriesIn = (h: Household, today: Day, month: Day, categories: ReadonlySet<CategoryId | undefined>): ReadonlyArray<BudgetEntry> => {
  const rows = new Map(register(h.ledger).map((r) => [r.row as string, r])), items = outlook(h, today).items, ahead = new Map(items.map((i) => [i.id, i]))
  const counts = (p: { readonly category: CategoryId | undefined; readonly out: Cents }): boolean => categories.has(p.category) && (p.category !== undefined || p.out > 0)
  const seen = new Map<string, number>(), keyOf = (payment: string): string => {
    const n = (seen.get(payment) ?? 0) + 1
    seen.set(payment, n)
    return `${payment}|${n}`
  }
  const lineOf = (r: ReturnType<typeof register>[number], { category, out }: { readonly category: CategoryId | undefined; readonly out: Cents }): string | undefined => {
    if (r.parts.length < 2) return undefined
    const line = r.parts.find((p) => p.category === category && p.amount === -out)?.line
    return line?.name ?? "Rest of it"
  }
  return [
    ...recordedIn(h)(month).parts.filter(counts).map((p): BudgetEntry => {
      const r = rows.get(p.payment)!
      return { key: keyOf(p.payment), day: p.day, name: r.payee || "No name", part: lineOf(r, p), out: p.out, category: p.category, row: r.row }
    }).toSorted((a, b) => b.day - a.day),
    ...scheduledIn(h, items)(month).parts.filter(counts).map((p): BudgetEntry => (
      { key: keyOf(p.payment), day: p.day, name: ahead.get(p.payment)?.name ?? "", part: undefined, out: p.out, category: p.category, row: undefined })).toSorted((a, b) => a.day - b.day)
  ]
}

// ── Bills and fixed ─────────────────────────────────────────────────────────────────────────────────────────────────

/** One payment of a month, all of its parts together. */
export interface BudgetPayment {
  readonly key: string
  readonly day: Day
  readonly name: string
  readonly amount: Cents
  readonly isPaid: boolean
}

const paymentOf = (key: string): string => key.slice(0, key.lastIndexOf("|"))
const fixedNodes = (b: BudgetMonth): ReadonlyArray<BudgetNode> => b.nodes.filter((n) => n.section === "fixed")

/** The month's bills and fixed payments, done and to come, by day and then by name. */
export const fixedPayments = (h: Household, today: Day, b: BudgetMonth, only: ReadonlyArray<BudgetNode> = fixedNodes(b)): ReadonlyArray<BudgetPayment> => {
  const offThePay = new Set(b.nodes.filter((n) => n.setBy === "pay").map((n) => n.category.id))
  return [...Map.groupBy(entriesIn(h, today, b.month, new Set(only.map((n) => n.category.id))), (e) => paymentOf(e.key))].map(([key, parts]): BudgetPayment => {
    const [first] = parts
    return {
      key, day: first!.day, isPaid: first!.row !== undefined, amount: Money.sum(parts.map((p) => p.out)),
      // What comes off a pay isn't the employer's bill.
      name: first!.category !== undefined && offThePay.has(first!.category) ? `Off your pay from ${first!.name}` : first!.name
    }
  }).toSorted((x, y) => x.day - y.day || (x.name < y.name ? -1 : x.name > y.name ? 1 : 0))
}

export interface FixedRow {
  readonly node: BudgetNode
  /** "Home › Insurance" */
  readonly path: string
  /** Its plan, or what it comes to once that's more. */
  readonly counted: Cents
  readonly paid: Cents
  readonly toCome: Cents
  readonly next: Day | undefined
  /** "Set by its bills" */
  readonly setBy: string
  /** It's here because someone put it here. */
  readonly isMoved: boolean
}

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })

/** What each of the regular payments under a category is. */
const regularOf = (h: Household, category: CategoryId) => h.scheduling.items.filter((i) => i.category === category && isRegular(i))

export const fixedRows = (h: Household, today: Day, b: BudgetMonth): ReadonlyArray<FixedRow> => {
  const path = categoryPath(h.ledger.categories), ahead = scheduledIn(h, outlook(h, today).items)(b.month).parts
  return fixedNodes(b).flatMap((node): ReadonlyArray<FixedRow> => {
    const { category: { id }, inside, planned, scheduled, setBy, spent } = node, plan = planOf(h.budget, id), isMoved = plan.placement === "fixed", counted = Money.cents(Math.max(planned, spent + scheduled))
    if (planned === 0 && spent === 0 && scheduled === 0 && inside.length > 0 && !isMoved) return []
    const regular = regularOf(h, id), own = plannedIn(h.budget, id, b.month), dates = ahead.filter((p) => p.category === id).map((p) => p.day)
    return [{
      node, path: path(id), counted, paid: spent, toCome: Money.subtract(counted, spent), next: dates.length === 0 ? undefined : dates.reduce(Days.earliest), isMoved,
      setBy: setBy === "pay" ? "Set by your pay" : setBy === "mortgage" ? "Set by your mortgage" : setBy === "bills" ? "Set by its bills"
        : isMoved ? "Moved here by you"
        : regular.length > 0 && !(own > 0 && own >= planned) ? `Set by its payment${regular.length === 1 ? "" : "s"}` : `Planned at ${whole(planned)}`
    }]
  })
}

/** "Home › Insurance is under Bills and fixed. Its monthly payment to Acme Insurance sets its plan." */
const fixedNote = (h: Household, { category: { id, name }, planned, setBy }: BudgetNode, month: Day): string => {
  const under = `${name} is under ${sectionName("fixed")}`, regular = regularOf(h, id), own = plannedIn(h.budget, id, month)
  if (setBy) return `${under}. ${setBy === "bills" ? "Its bills set its plan." : setBy === "mortgage" ? "The mortgage's payments set its plan." : "What comes off your pay sets its plan."}`
  const often = regular.every((i) => timesAYear(i.schedule) === 12) ? "monthly" : "regular", payment = regular.length === 1 ? `its ${often} payment to ${regular[0]!.name}` : `its ${often} payments`
  return regular.length === 0 ? `${under}, planned at ${whole(planned)}.`
    : own > 0 && own >= planned ? `${under}, planned at ${whole(planned)}, its own plan, which covers ${payment}.`
    : `${under}. I${payment.slice(1)} ${regular.length === 1 ? "sets" : "set"} its plan.`
}

// ── Where the rest is ───────────────────────────────────────────────────────────────────────────────────────────────

/** Under a day-to-day row: "Insurance is under Bills and fixed." */
export const elsewhereWords = (row: PlanRow): string | undefined => {
  const nodes = elsewhereIn(row), said = (["fixed", "setAside"] as const).flatMap((section) => {
    const names = nodes.filter((n) => n.section === section).map((n) => n.category.name), last = names.at(-1)
    return last === undefined ? [] : [`${names.length === 1 ? last : `${names.slice(0, -1).join(", ")} and ${last}`} ${names.length === 1 ? "is" : "are"} under ${sectionName(section)}.`]
  })
  return said.length === 0 ? undefined : said.join(" ")
}

/** A category with no row of its own, that "Add a category" offers. */
export interface AddChoice {
  readonly category: CategoryId
  readonly path: string
  readonly under: "Sharing a plan" | "Under Bills and fixed" | "Under Set aside"
  readonly note: string
}

/** In the order of the categories. A heading that holds nothing itself isn't one. */
export const addChoices = (h: Household, b: BudgetMonth, pots: ReadonlySet<CategoryId>): ReadonlyArray<AddChoice> => {
  const path = categoryPath(h.ledger.categories)
  return b.nodes.flatMap((n): ReadonlyArray<AddChoice> => {
    const { archived, id, name } = n.category
    if (archived || (n.inside.length > 0 && n.planned === 0 && n.spent === 0 && n.scheduled === 0)) return []
    const place = placeOf(b, id), choice = (under: AddChoice["under"], note: string): ReadonlyArray<AddChoice> => [{ category: id, path: path(id), under, note }]
    return place.kind === "shares" ? choice("Sharing a plan", `${name} shares ${place.holder}'s plan. Give it one of its own:`)
      : place.kind !== "elsewhere" ? []
      : place.section === "fixed" ? choice("Under Bills and fixed", fixedNote(h, n, b.month))
      : pots.has(id) ? [] : choice("Under Set aside", `${name} is under Set aside. It shows there once something is planned or spent in it.`)
  })
}

// ── Bills that came in high ─────────────────────────────────────────────────────────────────────────────────────────

export interface BillOver {
  readonly item: ScheduledItemId
  /** The fixed category it's under. */
  readonly category: CategoryId | undefined
  readonly name: string
  readonly paid: Cents
  readonly expected: Cents
}

/** By less than this isn't worth a word. */
const leastOver = 100

/** Bills paid in a month for more than they were scheduled at, the most over first: those under a fixed category, or under none. */
export const billsOver = (h: Household, b: BudgetMonth): ReadonlyArray<BillOver> => {
  const items = new Map(h.scheduling.items.map((i) => [i.id, i])), fixed = new Set(fixedNodes(b).map((n) => n.category.id)), { calendar } = schedulingFacts(h), mortgages = new Set(h.ledger.accounts.filter((a) => a.kind === "mortgage").map((a) => a.id))
  const last = Days.addDays(Days.addMonths(b.month, 1), -1)
  const paid = register(h.ledger).filter((r) => r.day >= b.month && r.day <= last && !mortgages.has(r.account) && r.posting.settles?.nominal !== undefined)
  return [...Map.groupBy(paid, (r) => `${r.posting.settles!.item}|${r.posting.settles!.nominal!}`).values()].flatMap((rows): ReadonlyArray<BillOver> => {
    const { item: id, nominal } = rows[0]!.posting.settles!, item = items.get(id)
    if (!item || nominal === undefined || item.flow.kind !== "expense" || item.isEstimate || item.sizing !== undefined) return []
    const filed = [...rows.flatMap((r) => r.parts.map((p) => p.category)), item.category].filter((c) => c !== undefined)
    if (filed.length > 0 && !filed.some((c) => fixed.has(c))) return []
    const due = itemOccurrences(item, Days.addDays(nominal, -31), Days.addDays(nominal, 31), calendar).filter((o) => o.nominal === nominal).length
    const each = expectedBefore(h, item, nominal, inflationOf(h)) ?? scheduledAmount(item, nominal, inflationOf(h))
    // Two that are due on one day are held to what both were to be.
    const expected = Money.cents(each * Math.min(rows.length, Math.max(due, 1))), went = Money.negate(Money.sum(rows.map((r) => r.amount)))
    return expected > 0 && went - expected >= leastOver ? [{ item: id, category: filed.find((c) => fixed.has(c)), name: item.name, paid: went, expected }] : []
  }).toSorted((x, y) => (y.paid - y.expected) - (x.paid - x.expected) || (x.name < y.name ? -1 : 1))
}
