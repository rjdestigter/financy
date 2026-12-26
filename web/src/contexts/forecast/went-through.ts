import { Match } from "effect"
import { type Cents, type Day, Days, type EntryId, type LineId, type Moment, Money, type RowId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import {
  type AccountPosting, type Category, type CategoryRole, findAccount, isDebt, type Ledger, type Posting, type RecordedEntry,
  type RowPart, type Settles
} from "../ledger/index.ts"
import type { ForecastItem } from "./item.ts"
import { withTax } from "./money-out.ts"

/*
 * What an expected payment is once it went through: the entry that stands for it, so that nothing expected changes but
 * that it isn't expected any more.
 */

/** The word for one that went through. */
export type Verb = "paid" | "received" | "done"

export const verbOf = (ledger: Ledger, item: ForecastItem): Verb => {
  if (item.amount > 0 && !item.isTransfer) return "received"
  const to = item.to === undefined ? undefined : findAccount(ledger, item.to)
  return item.isTransfer && !(to && isDebt(to)) ? "done" : "paid"
}

/** Interest comes with a statement, tax with its withdrawal, and what has left was recorded or is in a balance already. */
export const canMark = ({ hasLeft, source }: ForecastItem): boolean =>
  !hasLeft && source.kind !== "growth" && source.kind !== "taxHeldBack"

/** The day it's taken to have gone through: when a late one was due. What's owed on a card is worked out as of now. */
export const usualDay = (item: ForecastItem, today: Day): Day =>
  item.isLate && item.source.kind !== "cardPayment" ? Days.earliest(item.lateSince ?? item.nominal, today) : today

/** The scheduled payment an entry for it stands for. What a card owes has no schedule: its payment is a plain transfer. */
export const settledBy = ({ nominal, source }: ForecastItem, regular: ScheduledItemId | undefined): Settles | undefined =>
  Match.value(source).pipe(
    Match.discriminators("kind")({
      scheduled: ({ item }): Settles | undefined => ({ item, nominal }),
      mortgageExtra: ({ plan }) => ({ item: plan, nominal }),
      mortgagePayment: () => regular && { item: regular, nominal }
    }),
    Match.orElse(() => undefined)
  )

/** What went through, for what was expected or something else. */
export interface WentThrough {
  readonly amount: Cents
  readonly day: Day
  readonly memo: string
  /** Tax the bank kept from it. */
  readonly held: Cents
}

/** What the entry is known by. There's one for each thing in it that keeps an id. */
export interface EntryIds {
  readonly entry: EntryId
  readonly left: RowId
  readonly arrived: RowId
  readonly interest: LineId
  readonly principal: LineId
  readonly tax: LineId
  readonly recordedAt: Moment
}

const inRole = (categories: ReadonlyArray<Category>, role: CategoryRole) => categories.find((c) => c.role === role)?.id

/** What a mortgage payment was made of, on the row that left. */
const mortgageParts = (
  { split }: ForecastItem, categories: ReadonlyArray<Category>, ids: EntryIds
): ReadonlyArray<RowPart> => {
  const part = (name: string, role: CategoryRole, amount: Cents, id: LineId): ReadonlyArray<RowPart> => {
    const category = inRole(categories, role)
    return amount === 0 ? [] : [{ amount: Money.negate(amount), line: { id, name }, ...(category === undefined ? {} : { category }) }]
  }
  return split === undefined ? [] : [
    ...part("Interest", "mortgageInterest", split.interest, ids.interest),
    ...part("Principal", "mortgagePrincipal", split.principal, ids.principal),
    ...part("Property tax", "propertyTax", split.tax, ids.tax)
  ]
}

/** The entry for a payment that went through, both sides of it, with the tax a bank kept back. */
export const entryFor = (
  item: ForecastItem, { amount, day, held, memo }: WentThrough, ids: EntryIds,
  { categories, mortgagePayment }: {
    readonly categories: ReadonlyArray<Category>
    /** The scheduled item that stands for the mortgage's regular payment. */
    readonly mortgagePayment: ScheduledItemId | undefined
  }
): RecordedEntry => {
  const signed = item.amount > 0 ? amount : Money.negate(amount)
  const settles = settledBy(item, mortgagePayment)
  // What it's made of was worked out for the whole of it.
  const made = amount === Math.abs(item.amount) ? mortgageParts(item, categories, ids) : []
  const incomeTax = inRole(categories, "incomeTax")
  // More left than the payment when the bank kept tax from it.
  const parts = made.length === 0 || held === 0
    ? made
    : [...made, { amount: Money.negate(held), ...(incomeTax === undefined ? {} : { category: incomeTax }) }]
  const row = (account: AccountPosting["account"], cents: Cents, id: RowId): AccountPosting => ({
    to: "account", account, amount: cents, row: id, recordedAt: ids.recordedAt
  })
  const filed = (category: Category["id"] | undefined, cents: Cents): Posting =>
    category === undefined ? { to: "unfiled", amount: cents } : { to: "category", category, amount: cents }
  const other: Posting = !item.isTransfer
    ? filed(item.category, Money.negate(signed))
    : item.to === undefined
    ? { to: "transit", amount: Money.negate(signed), ...(item.category === undefined ? {} : { category: item.category }) }
    : row(item.to, Money.negate(signed), ids.arrived)
  return {
    kind: "recorded",
    id: ids.entry,
    day,
    payee: item.name,
    memo,
    isMove: item.isTransfer,
    postings: [
      {
        ...row(item.account, Money.subtract(signed, held), ids.left),
        ...(settles ? { settles } : {}),
        // The side it arrives on isn't filed: the money is counted once, where it left.
        ...(item.isTransfer && item.to !== undefined && item.category !== undefined ? { filedUnder: item.category } : {}),
        ...(parts.length > 0 ? { parts } : {})
      },
      other,
      ...(held === 0 ? [] : [filed(incomeTax, held)])
    ]
  }
}

/** Tax kept from a withdrawal: the forecast's own figure, or what the bank would keep from another amount. */
export const heldFrom = (ledger: Ledger, item: ForecastItem, items: ReadonlyArray<ForecastItem>, amount: Cents): Cents => {
  if (item.amount > 0) return Money.zero
  if (amount === Math.abs(item.amount)) {
    const held = items.find((i) => i.source.kind === "taxHeldBack" && i.source.from === item.id)
    return held ? Money.negate(held.amount) : Money.zero
  }
  const from = findAccount(ledger, item.account), to = item.to === undefined ? undefined : findAccount(ledger, item.to)
  return from ? withTax(amount, from, to).held : Money.zero
}
