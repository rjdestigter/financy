import { type CatalogueItemId, type CategoryId, type Cents, Money, nameKey } from "../../shared-kernel/index.ts"
import { aheadOf, alsoWritten, type Catalogue, type CatalogueItem, itemCalled, notWritten, withItem } from "./catalogue.ts"
import { inCents, type Receipt, totalOf } from "./receipt-file.ts"

/* What a receipt's lines are: each with its item, and where it goes. */

/** What happens when a line's name isn't what the item with its printed text is called. */
export type Naming =
  /** The item gets the name while nothing else is it, or else the name is a new item. */
  | "auto"
  | "rename"
  | "newItem"

export interface BoughtLine {
  readonly name: string
  /** In the payment's own direction: a coupon is below zero, and what a refund gives back isn't. */
  readonly amount: Cents
  readonly category: CategoryId | undefined
  readonly quantity: number | undefined
  readonly unit: string | undefined
  readonly item: CatalogueItemId | undefined
}

export interface Told {
  /** A category in use that text names. */
  readonly categoryCalled: (text: string) => CategoryId | undefined
  readonly isInUse: (category: CategoryId) => boolean
  /** How many lines of other payments are this item. */
  readonly uses: (item: CatalogueItemId) => number
  readonly newId: () => string
  readonly naming?: Naming
}

interface Read {
  readonly catalogue: Catalogue
  readonly lines: ReadonlyArray<BoughtLine>
}

const trimmed = (text: string | undefined): string | undefined => text?.trim() || undefined

/** A receipt's lines in the order they're printed, then its taxes, and the catalogue with what they add to it. */
export const boughtLines = (before: Catalogue, receipt: Receipt, { categoryCalled, isInUse, naming = "auto", newId, uses }: Told): Read => {
  const isRefund = totalOf(receipt) < 0, signed = (dollars: number): Cents => (isRefund ? Money.negate(inCents(dollars)) : inCents(dollars))
  const read = receipt.lines.reduce<Read>(({ catalogue, lines }, l) => {
    const given = trimmed(l.name), category = l.category === undefined ? undefined : categoryCalled(l.category), unit = trimmed(l.unit)
    // Coupons, and what goes the other way on a receipt, aren't things that were bought.
    const buys = isRefund ? l.amount < 0 : l.amount > 0
    const found = itemCalled(catalogue, l.text) ?? (given === undefined ? undefined : itemCalled(catalogue, given))
    const made = (from?: CatalogueItem): CatalogueItem => {
      const its = category ?? from?.categoryID, counted = unit ?? from?.unit
      return {
        id: newId() as CatalogueItemId, name: given!, aliases: nameKey(l.text) === "" || nameKey(l.text) === nameKey(given!) ? [] : [l.text], note: "",
        ...(its && { categoryID: its }), ...(counted && { unit: counted })
      }
    }
    const [next, item] = ((): readonly [Catalogue, CatalogueItemId | undefined] => {
      if (!found) {
        if (!buys || given === undefined || nameKey(given) === "") return [catalogue, undefined]
        const one = made()
        return [[...catalogue, one], one.id]
      }
      if (!buys || given === undefined || nameKey(given) === "" || nameKey(found.name) === nameKey(given)) return [alsoWritten(catalogue, found.id, l.text), found.id]
      const other = itemCalled(catalogue, given)
      // What's printed can be the name of the one that was found, which keeps it: from now on the text means the other.
      const now = (so: Catalogue, id: CatalogueItemId): readonly [Catalogue, CatalogueItemId] => [nameKey(found.name) === nameKey(l.text) ? aheadOf(so, id, found.id) : so, id]
      if (other && other.id !== found.id) return now(alsoWritten(notWritten(catalogue, found.id, l.text), other.id, l.text), other.id)
      // This receipt's own lines count too: two printed alike and called something else aren't one thing.
      const used = uses(found.id) + lines.filter((x) => x.item === found.id).length
      if (naming === "rename" || (naming === "auto" && used === 0)) {
        return [alsoWritten(withItem(catalogue, found.id, (i) => ({ ...i, name: given, aliases: i.aliases.filter((a) => nameKey(a) !== nameKey(given)) })), found.id, l.text), found.id]
      }
      const one = made(found)
      return now([...notWritten(notWritten(catalogue, found.id, l.text), found.id, given), one], one.id)
    })()
    const its = next.find((i) => i.id === item)
    return {
      catalogue: next,
      lines: [...lines, {
        name: given ?? its?.name ?? l.text, amount: signed(l.amount), category: category ?? (its?.categoryID && isInUse(its.categoryID) ? its.categoryID : undefined),
        quantity: l.quantity, unit: unit ?? its?.unit, item
      }]
    }
  }, { catalogue: before, lines: [] })
  const taxes = (receipt.taxes ?? []).filter((t) => inCents(t.amount) !== 0)
    .map((t): BoughtLine => ({ name: t.name, amount: signed(t.amount), category: undefined, quantity: undefined, unit: undefined, item: undefined }))
  return { ...read, lines: [...read.lines, ...taxes] }
}

/** Where most of it goes. A coupon takes from its own category's share, only what's above nothing counts, and the first wins a tie. */
export const mainCategory = (lines: ReadonlyArray<Pick<BoughtLine, "amount" | "category">>): CategoryId | undefined => {
  const shares = lines.reduce<ReadonlyMap<CategoryId, Cents>>((so, { amount, category }) =>
    category === undefined ? so : new Map([...so, [category, Money.add(so.get(category) ?? Money.zero, amount)]]), new Map())
  return [...shares].reduce<readonly [CategoryId | undefined, number]>((best, [category, share]) => (share > best[1] ? [category, share] : best), [undefined, 0])[0]
}
