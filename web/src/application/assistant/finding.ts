import { Result } from "effect"
import type { Household } from "../../contexts/household/index.ts"
import { type Account, categoryCalled, register, type RegisterRow, tell, type Told } from "../../contexts/ledger/index.ts"
import { type CatalogueItem, itemCalled } from "../../contexts/purchases/index.ts"
import type { CategoryId } from "../../shared-kernel/index.ts"
import { type NotDealt, refuse } from "../dealing.ts"

/* What an assistant means by a name it sends. A name that could be two things is refused, never guessed at. */

type Found<T> = Result.Result<T, NotDealt>

/** By its name, or by a part of it that only one has. */
export const accountNamed = ({ ledger: { accounts } }: Household, name: string): Found<Account> => {
  const want = name.trim().toLowerCase(), same = accounts.filter((a) => a.name.toLowerCase() === want)
  const [close, ...more] = same.length > 0 ? same : accounts.filter((a) => a.name.toLowerCase().includes(want)), one = more.length === 0 ? close : undefined
  return one ? Result.succeed(one) : refuse(`${close ? "More than one account is" : "No account is"} called “${name}”. The accounts: ${accounts.map((a) => a.name).join(", ")}.`)
}

/** `field` is what it was sent as. */
export const categoryNamed = ({ ledger: { categories } }: Household, field: string, name: string, { orArchived = false } = {}): Found<CategoryId> => {
  const id = categoryCalled(categories, { orArchived })(name)
  return id === undefined ? refuse(`\`${field}\` “${name}” isn't a category the app has. get_finance_context lists them; use the path when two share a name.`) : Result.succeed(id)
}

/** One that may be left out. */
export const maybe = <A, B>(sent: A | undefined, find: (a: A) => Found<B>): Found<B | undefined> => (sent === undefined ? Result.succeed(undefined) : find(sent))

export const itemNamed = ({ purchases: { catalogue = [] } }: Household, name: string): Found<CatalogueItem> => {
  const item = itemCalled(catalogue, name)
  return item ? Result.succeed(item) : refuse(`No catalogue item is called or written “${name}”. list_items lists them.`)
}

/** A recorded transaction by its id: the row it is in its account, and the whole of it as it would be told. */
export interface Transaction { readonly row: RegisterRow; readonly told: Told }
export const transactionBy = ({ ledger }: Household, id: string): Found<Transaction> => {
  const row = register(ledger).find((r) => r.row.toLowerCase() === id.toLowerCase()), told = row && tell(ledger, row.row)
  return row && told ? Result.succeed({ row, told }) : refuse(`No recorded transaction has the id ${id}. get_calendar or list_receipts give the ids.`)
}
/** The other side of a transfer, when it's known. */
export const otherSide = ({ ledger }: Household, { entry, row }: RegisterRow): RegisterRow | undefined => register(ledger).find((r) => r.entry === entry && r.row !== row)
