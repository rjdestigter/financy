import { type Cents, Money } from "../../shared-kernel/index.ts"
import { isGroup, isInvested, isManaged, typeName } from "./accounts.ts"
import type { HeldAccount, Holding, WealthsimpleLink } from "./link.ts"

/* What's held, across accounts. */

export const cashKind = "Cash and savings"
export const managedKind = "Managed portfolios"
export const groupKind = "Group plans"
export const otherKind = "Other"

const says = ({ securityType }: Pick<Holding, "securityType">, ...words: ReadonlyArray<string>): boolean => words.some((w) => securityType.toUpperCase().includes(w))
/** Many things in one, which the sync doesn't list. */
export const isFund = (h: Pick<Holding, "securityType">): boolean => says(h, "FUND", "ETF")
export const kindOf = (h: Pick<Holding, "securityType">): string =>
  says(h, "CRYPTO") ? "Crypto" : isFund(h) ? "Funds (ETFs)" : says(h, "EQUITY", "STOCK") ? "Stocks" : says(h, "BOND", "FIXED") ? "Bonds" : says(h, "OPTION") ? "Options"
    : h.securityType === "" ? otherKind : typeName(h.securityType)

/** One thing, in every account it's in. */
export interface CombinedHolding extends Omit<Holding, "accountID" | "bookValue"> {
  readonly accounts: ReadonlyArray<string>
  readonly kind: string
  /** Missing when what was paid isn't known for all of it. */
  readonly gain: Cents | undefined
}

export interface Holdings {
  /** The largest first, as the portfolios are. */
  readonly each: ReadonlyArray<CombinedHolding>
  /** Accounts whose funds Wealthsimple doesn't list. */
  readonly managed: ReadonlyArray<HeldAccount>
  /** Plans through work with nothing listed in them. They're invested, so they aren't cash. */
  readonly group: ReadonlyArray<HeldAccount>
  /** What no holding accounts for: savings, and what hasn't been invested. */
  readonly cash: Cents
  readonly total: Cents
  /** The parts of the total by kind, the largest first. */
  readonly mix: ReadonlyArray<{ readonly kind: string; readonly value: Cents }>
}

/** Its share of all that's held. Undefined with nothing in it. */
export const shareOf = (value: Cents, { total }: Pick<Holdings, "total">): number | undefined => (total > 0 ? value / total : undefined)

const combined = (held: ReadonlyArray<Holding>): CombinedHolding => {
  const [first] = held, value = Money.sum(held.map((h) => h.value)), paid = held.flatMap((h) => h.bookValue ?? [])
  const { bookValue: _paid, accountID: _account, ...one } = first!
  return {
    ...one, value, quantity: held.reduce((so, h) => so + h.quantity, 0), kind: kindOf(one), accounts: [...new Set(held.map((h) => h.accountID))],
    gain: paid.length === held.length ? Money.subtract(value, Money.sum(paid)) : undefined
  }
}

export const holdingsOf = ({ accounts, holdings = [] }: WealthsimpleLink): Holdings => {
  const each = [...Map.groupBy(holdings, (h) => h.securityID).values()].map(combined).toSorted((a, b) => b.value - a.value)
  const heldIn = Map.groupBy(holdings, (h) => h.accountID)
  const whole = accounts.filter((a) => (a.value ?? 0) > 0 && !heldIn.has(a.id) && isInvested(a)).toSorted((a, b) => (b.value ?? 0) - (a.value ?? 0))
  const managed = whole.filter(isManaged), group = whole.filter((a) => isGroup(a) && !isManaged(a))
  const cash = Money.sum(accounts.filter((a) => isInvested(a) && !managed.includes(a) && !group.includes(a)).map((a) => Money.cents(Math.max(0, (a.value ?? 0) - Money.sum((heldIn.get(a.id) ?? []).map((h) => h.value))))))
  const worthOf = (all: ReadonlyArray<HeldAccount>) => Money.sum(all.map((a) => a.value ?? Money.zero)), inManaged = worthOf(managed), inGroup = worthOf(group), sumOf = (all: ReadonlyArray<{ readonly value: Cents }>) => Money.sum(all.map((h) => h.value))
  return {
    each, managed, group, cash, total: Money.sum([sumOf(each), inManaged, inGroup, cash]),
    mix: [
      ...[...Map.groupBy(each, (h) => h.kind)].map(([kind, all]) => ({ kind, value: sumOf(all) })),
      ...(cash > 0 ? [{ kind: cashKind, value: cash }] : []), ...(inManaged > 0 ? [{ kind: managedKind, value: inManaged }] : []),
      ...(inGroup > 0 ? [{ kind: groupKind, value: inGroup }] : [])
    ].toSorted((a, b) => b.value - a.value || (a.kind < b.kind ? -1 : 1))
  }
}
