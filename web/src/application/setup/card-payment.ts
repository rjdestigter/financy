import type { Household } from "../../contexts/household/index.ts"
import { type CardHabit, findAccount, isCash, register } from "../../contexts/ledger/index.ts"
import { otherSides } from "../../contexts/regularity/index.ts"
import { type AccountId, type Day, Days } from "../../shared-kernel/index.ts"

/* How a card is paid, as it's asked while setting up. It decides when what's bought on it leaves the bank account. */

export type CardPayment =
  /** What its statement closed at, each month on this day. */
  | { readonly kind: "inFull"; readonly day: number }
  /** Each purchase, a few days after it. */
  | { readonly kind: "asYouGo" }
  /** Some other way, or not known: its payments aren't forecast. */
  | { readonly kind: "leftOut" }

const usualDay = 15
const saysPayment = /payment|paiement|pymt/i

/**
 * Paid in full on the day of the month that most payments into it fell on, the latest of those as often. A payment is money in
 * that left a bank account here, or that its statement calls one: a refund isn't.
 */
export const likelyPayment = (h: Household, card: AccountId): CardPayment => {
  const rows = register(h.ledger), sides = otherSides(rows), isBank = (id: AccountId | undefined): boolean => {
    const a = id === undefined ? undefined : findAccount(h.ledger, id)
    return a !== undefined && isCash(a)
  }
  const paid = rows.filter((r) => r.account === card && r.amount > 0 && (isBank(sides.get(r.row)?.account) || saysPayment.test(`${r.payee} ${r.memo}`)))
  const [best] = [...Map.groupBy(paid.map((r) => r.day), (d) => Days.civil(d).day)]
    .map(([day, all]) => ({ day, times: all.length, last: all.reduce<Day>(Days.latest, all[0]!) })).toSorted((a, b) => b.times - a.times || b.last - a.last)
  return { kind: "inFull", day: best?.day ?? usualDay }
}

/** A statement closes about three weeks before it's paid. */
export const habitOf = (p: CardPayment): CardHabit | undefined =>
  p.kind === "inFull" ? { kind: "statementInFull", statementDay: ((p.day + 8) % 30) + 1, dueDay: p.day } : p.kind === "asYouGo" ? { kind: "payAsYouGo", lagDays: 2 } : undefined
