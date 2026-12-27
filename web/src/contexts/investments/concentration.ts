import { type Cents, Money } from "../../shared-kernel/index.ts"
import { type Holdings, isFund } from "./holdings.ts"

/* When a lot of what's held rests on one thing. A fact about the mix, never advice. */

/** More than this much of the whole, not just as much. */
export const aLotIn = { holding: 0.25, kind: 0.5, currency: 0.5 } as const

export interface InOnePlace {
  readonly of: "holding" | "kind" | "currency"
  /** The holding's symbol, the kind, or the currency's code. */
  readonly name: string
  readonly value: Cents
  readonly share: number
}

/** The largest share first. A fund is many things, so it's neither one holding nor part of a kind, but it's priced in one currency. */
export const inOnePlace = ({ each, total }: Pick<Holdings, "each" | "total">): ReadonlyArray<InOnePlace> => {
  if (total <= 0) return []
  const own = each.filter((h) => !isFund(h) && h.value > 0)
  const candidate = (of: InOnePlace["of"], name: string, value: Cents): ReadonlyArray<InOnePlace> => { const share = value / total; return share > aLotIn[of] ? [{ of, name, value, share }] : [] }
  const sumOf = (all: Holdings["each"]) => Money.sum(all.map((h) => h.value))
  return [
    ...own.flatMap((h) => candidate("holding", h.symbol, h.value)),
    // A kind with one holding in it is that holding.
    ...[...Map.groupBy(own, (h) => h.kind)].flatMap(([kind, all]) => (all.length > 1 ? candidate("kind", kind, sumOf(all)) : [])),
    ...[...Map.groupBy(each.filter((h) => h.currency !== "CAD"), (h) => h.currency)].flatMap(([code, all]) => candidate("currency", code, sumOf(all)))
  ].toSorted((a, b) => b.share - a.share || (a.name < b.name ? -1 : 1))
}
