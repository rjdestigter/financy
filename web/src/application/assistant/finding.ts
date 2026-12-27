import { Result } from "effect"
import type { Household } from "../../contexts/household/index.ts"
import { type Account, categoryCalled, register, type RegisterRow, takesTypedIn, tell, type Told } from "../../contexts/ledger/index.ts"
import { type CatalogueItem, itemCalled } from "../../contexts/purchases/index.ts"
import type { ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type CategoryId, type Cents, type Day, nameKey } from "../../shared-kernel/index.ts"
import { NotDealt, recordedByItself, refuse } from "../dealing.ts"
import { day, money, text } from "./arguments.ts"
import { formatMoney, keysOf, mediumDate } from "./words.ts"

/* What an assistant means by a name it sends. A name that could be two things is refused, never guessed at. */

type Found<T> = Result.Result<T, NotDealt>

/** By its name, or by a part of it that only one has. */
export const accountNamed = ({ ledger: { accounts } }: Household, name: string): Found<Account> => {
  const want = name.trim().toLowerCase(), same = accounts.filter((a) => a.name.toLowerCase() === want)
  const [close, ...more] = same.length > 0 ? same : accounts.filter((a) => a.name.toLowerCase().includes(want)), one = more.length === 0 ? close : undefined
  return one ? Result.succeed(one) : refuse(`${close ? "More than one account is" : "No account is"} called “${name}”. The accounts: ${accounts.map((a) => a.name).join(", ")}.`)
}

/** One that transactions can be typed into. */
export const accountTyped = (h: Household, name: string): Found<Account> => Result.flatMap(accountNamed(h, name), (a) =>
  (takesTypedIn(a) ? Result.succeed(a) : refuse(`${a.name} is the mortgage: its payments are recorded with mark_paid on the mortgage payment.`)))

/** The app's own note lets a pay statement change the amount, so nobody else may give it. */
export const noteGiven = (note: string | undefined): Found<string | undefined> => note?.toLowerCase() === recordedByItself.toLowerCase()
  ? refuse(`\`note\` “${recordedByItself}” is kept for what the app records by itself. Use other words, or leave it out.`) : Result.succeed(note)

/** `field` is what it was sent as. */
export const categoryNamed = ({ ledger: { categories } }: Household, field: string, name: string, { orArchived = false } = {}): Found<CategoryId> => {
  const id = categoryCalled(categories, { orArchived })(name)
  return id === undefined ? refuse(`\`${field}\` “${name}” isn't a category the app has. get_finance_context lists them; use the path when two share a name.`) : Result.succeed(id)
}

export const isIncomeCategory = (h: Household, id: CategoryId): boolean => {
  const { categories } = h.ledger, up = (at: CategoryId): boolean => {
    const c = categories.find((x) => x.id === at)
    return c?.kind === "top" ? c.isIncome : c !== undefined && up(c.parent)
  }
  return up(id)
}

/** One that may be left out. */
export const maybe = <A, B>(sent: A | undefined, find: (a: A) => Found<B>): Found<B | undefined> => (sent === undefined ? Result.succeed(undefined) : find(sent))

export const itemNamed = ({ purchases: { catalogue = [] } }: Household, name: string): Found<CatalogueItem> => {
  const item = itemCalled(catalogue, name)
  return item ? Result.succeed(item) : refuse(`No catalogue item is called or written “${name}”. list_items lists them.`)
}

/** The scheduled item a name means: the one called that, or the only one with it in its name. */
export const scheduledNamed = ({ scheduling: { items } }: Household, name: string): Found<ScheduledItem> | undefined => {
  const key = nameKey(name), same = items.filter((i) => keysOf(i.name).includes(key)), found = same.length > 0 ? same : items.filter((i) => key !== "" && keysOf(i.name).some((k) => k.includes(key))), [one] = found
  return !one ? undefined : found.length === 1 ? Result.succeed(one) : refuse(`More than one item matches: ${found.slice(0, 8).map((i) => i.name).join(", ")}. Use the full name.`)
}

/** A recorded transaction by its id: the row it is in its account, and the whole of it as it would be told. */
export interface Transaction { readonly row: RegisterRow; readonly told: Told }
export const transactionBy = ({ ledger }: Household, id: string): Found<Transaction> => {
  const row = register(ledger).find((r) => r.row.toLowerCase() === id.toLowerCase()), told = row && tell(ledger, row.row)
  return row && told ? Result.succeed({ row, told }) : refuse(`No recorded transaction has the id ${id}. get_calendar or list_receipts give the ids.`)
}

/** What picks out a transaction: its id, or enough of what it says. */
export const whichOne = {
  id: text("The transaction's id from get_calendar or record_transaction."), payee: text("The description, or part of it, e.g. \"Amazon\"."),
  date: day("yyyy-mm-dd of the transaction."), amount: money("Dollars, positive, to tell it from others that day.")
}
export interface Which { readonly id: string | undefined; readonly payee: string | undefined; readonly date: Day | undefined; readonly amount: Cents | undefined }
export const transactionMeant = (h: Household, { amount, date, id, payee }: Which): Found<Transaction> => {
  if (id !== undefined) return Result.mapError(transactionBy(h, id), () => new NotDealt({ message: "No recorded transaction has that id. Something still expected has to be marked as paid first." }))
  if (payee === undefined || date === undefined) return refuse("It needs an `id` from get_calendar, or the transaction's `payee` and `date`.")
  const cents = amount === undefined ? undefined : Math.abs(amount), rows = register(h.ledger)
  // The side a transfer arrives on stands for the same one as the side it left.
  const isArrival = (r: RegisterRow): boolean => r.isMove && r.amount > 0 && rows.some((o) => o.entry === r.entry && o.row !== r.row)
  const found = rows.filter((r) => r.day === date && r.payee.toLowerCase().includes(payee.toLowerCase()) && (cents === undefined || Math.abs(r.amount) === cents) && !isArrival(r))
  return found[0] && found.length === 1 ? transactionBy(h, found[0].row)
    : refuse(found.length === 0 ? `No transaction on ${mediumDate(date)} matches “${payee}”${cents === undefined ? "" : ` for ${formatMoney(cents as Cents)}`}. It may not be imported yet.`
      : `${found.length} transactions on ${mediumDate(date)} match. ${amount === undefined ? "Give the `amount` too." : "Use the `id` from get_calendar."}`)
}

/** The other side of a transfer, when it's known. */
export const otherSide = ({ ledger }: Household, { entry, row }: RegisterRow): RegisterRow | undefined => register(ledger).find((r) => r.entry === entry && r.row !== row)
