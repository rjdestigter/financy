import { type FeedItem, type HeldAccount, type HistoryPoint, type Holding, describe, isUsuallyOut, typeName, unknownType } from "../../contexts/investments/index.ts"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"

/* From Wealthsimple's words to Financy's. What can't be made out is left out, never guessed. */

export type Json = Readonly<Record<string, unknown>>
export const isJson = (v: unknown): v is Json => typeof v === "object" && v !== null && !Array.isArray(v)
/** What's at the end of a path of names. */
export const at = (v: unknown, ...path: ReadonlyArray<string>): unknown => path.reduce<unknown>((so, name) => (isJson(so) ? so[name] : undefined), v)
export const textAt = (v: unknown, ...path: ReadonlyArray<string>): string | undefined => {
  const found = at(v, ...path)
  return typeof found === "string" && found !== "" ? found : undefined
}
export const listAt = (v: unknown, ...path: ReadonlyArray<string>): ReadonlyArray<unknown> => {
  const found = at(v, ...path)
  return Array.isArray(found) ? found : []
}

const number = (v: unknown): number | undefined => {
  const n = typeof v === "string" && v.trim() !== "" ? Number(v) : typeof v === "number" ? v : NaN
  return Number.isFinite(n) ? n : undefined
}
/** Money is sent as an amount with its cents, as text or as a number. */
export const money = (v: unknown): Cents | undefined => {
  const cents = isJson(v) ? number(v.cents) : undefined
  if (cents !== undefined && Number.isSafeInteger(cents)) return Money.cents(cents)
  const dollars = number(isJson(v) ? v.amount : v)
  return dollars === undefined ? undefined : Money.centsFromDollars(dollars)
}

/** Where the person is, the day a moment is on. */
export type LocalDay = (at: Date) => Day
/** Moments are sent in UTC. A late evening here is tomorrow there. */
const dayOf = (v: unknown, localDay: LocalDay): Day | undefined => {
  const day = typeof v === "string" ? Days.fromIso(v.slice(0, 10)) : undefined
  if (typeof v !== "string" || day === undefined || v.length === 10) return day
  const moment = new Date(v.replace(/(\.\d{3})\d+/, "$1"))
  return Number.isNaN(moment.getTime()) ? day : localDay(moment)
}

export const readAccount = (a: unknown): HeldAccount | undefined => {
  const id = textAt(a, "id")
  if (id === undefined) return undefined
  const type = textAt(a, "unifiedAccountType") ?? textAt(a, "type") ?? unknownType, combined = at(a, "financials", "currentCombined")
  const number = textAt(listAt(a, "custodianAccounts").find((c) => ["WS", "TR"].includes(textAt(c, "branch") ?? "") && at(c, "status") === "open"), "id")
  const value = money(at(combined, "netLiquidationValue")), netDeposits = money(at(combined, "netDeposits"))
  return {
    id, type, name: type === "CASH" && at(a, "accountOwnerConfiguration") === "MULTI_OWNER" ? "Cash: joint" : textAt(a, "nickname") ?? typeName(type),
    currency: textAt(a, "currency") ?? "CAD", status: textAt(a, "status") ?? "",
    ...(number === undefined ? {} : { number }), ...(value === undefined ? {} : { value }), ...(netDeposits === undefined ? {} : { netDeposits })
  }
}

const others = ["spendMerchant", "billPayCompanyName", "eTransferName", "counterPartyName", "p2pHandle", "aftOriginatorName", "institutionName"]
/** Undefined for one without its amount: that isn't nothing, so it says nothing of what's here. One that never happened is read too, as it can have looked otherwise before. */
export const readFeedItem = (accounts: ReadonlyArray<HeldAccount>, localDay: LocalDay) => (a: unknown): FeedItem | undefined => {
  const id = textAt(a, "canonicalId") ?? textAt(a, "externalCanonicalId"), accountID = textAt(a, "accountId"), type = textAt(a, "type"), day = dayOf(at(a, "occurredAt"), localDay)
  const status = (textAt(a, "status") ?? "").toLowerCase(), subType = textAt(a, "subType") ?? "", dollars = money(at(a, "amount"))
  if (id === undefined || accountID === undefined || type === undefined || day === undefined || dollars === undefined) return undefined
  const size = Money.cents(Math.abs(dollars)), sign = textAt(a, "amountSign")?.toLowerCase()
  const otherAccountID = textAt(a, "opposingAccountId"), sender = textAt(a, "aftOriginatorName")
  return {
    id, accountID, type, subType, status, day, currency: textAt(a, "currency") ?? "CAD",
    amount: sign === "negative" || (sign === undefined && isUsuallyOut({ type, subType })) ? Money.negate(size) : size,
    words: describe({ type, subType, symbol: textAt(a, "assetSymbol"), name: others.map((k) => textAt(a, k)).find((n) => n !== undefined), other: accounts.find((o) => o.id === otherAccountID) }),
    ...(otherAccountID === undefined ? {} : { otherAccountID }), ...(sender === undefined ? {} : { sender })
  }
}

export const readHistoryPoint = (p: unknown): HistoryPoint | undefined => {
  const date = Days.fromIso((textAt(p, "date") ?? "").slice(0, 10)), value = money(at(p, "netLiquidationValueV2")), netDeposits = money(at(p, "netDepositsV2"))
  // Without what was put in, all of it would look like growth.
  return date === undefined || value === undefined || netDeposits === undefined ? undefined : { date, value, netDeposits }
}

/**
 * What's in another currency is told in Canadian dollars by its share of the account, which is a percentage, and so is
 * one without a price. Without that share there's no telling, and leaving it out would count it as cash: then none are read, and
 * the holdings known stay.
 */
export const readHolding = (account: HeldAccount) => (p: unknown): Holding => {
  const security = at(p, "security"), securityID = textAt(security, "id")
  if (securityID === undefined) throw new Error("A holding came without what it's of.")
  const currency = textAt(p, "totalValue", "currency") ?? textAt(security, "currency") ?? "CAD", asPriced = money(at(p, "totalValue")), paid = money(at(p, "bookValue"))
  // Its worth can come in Canadian dollars when it's traded in others. What crypto is traded in is no currency here.
  const securityType = textAt(security, "securityType") ?? "", traded = securityType.toUpperCase().includes("CRYPTO") ? currency : textAt(security, "currency") ?? currency
  const percentage = number(at(p, "percentageOfAccount")), share = percentage === undefined || account.value === undefined ? undefined : Money.cents(Math.round((account.value * percentage) / 100))
  const value = asPriced === 0 || currency === "CAD" ? asPriced ?? share : share
  if (value === undefined) throw new Error("A holding came without what it's worth in Canadian dollars.")
  // What was paid can be in another currency than the price. Only one in the same goes by the price's ratio.
  const paidIn = textAt(p, "bookValue", "currency") ?? currency
  const bookValue = paid === undefined || paidIn === "CAD" ? paid : paidIn !== currency || asPriced === undefined || asPriced === 0 ? undefined : Money.cents(Math.round((paid * value) / asPriced))
  return {
    accountID: account.id, securityID, symbol: textAt(security, "stock", "symbol") ?? securityID, name: textAt(security, "stock", "name") ?? "", securityType,
    quantity: number(at(p, "quantity")) ?? 0, value, currency: traded, ...(bookValue === undefined ? {} : { bookValue })
  }
}
