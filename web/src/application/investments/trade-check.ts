import { lowPoint } from "../../contexts/forecast/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import {
  type Avoidable, exchangeCost, exchangeRate, gainOnSale, hasTaxedInvesting, type HeldAccount, heldNamed, heldRegistration, heldThere, isAvoided, isSavings, isTaxed, shareAfter, taxFiguresOf, type Thing, type ThingKind, thingOf, type Trade, tradedIn, type TradeLimits, uninvestedIn, type WealthsimpleLink
} from "../../contexts/investments/index.ts"
import { type Account, findAccount, rateFor } from "../../contexts/ledger/index.ts"
import { type AccountId, type Cents, type Day, Days, type Moment, Money } from "../../shared-kernel/index.ts"
import { canRunLow } from "../alerts.ts"
import { type Dealing, doing } from "../dealing.ts"
import { outlook } from "../household-forecast.ts"
import { dayName, relativeDayInline } from "../relative-day.ts"
import { nameOf } from "./report.ts"
import { carriedOver, contributionRoom } from "./room.ts"
import { percent, wholeMoney } from "./words.ts"

/*
 * A trade someone has in mind, against their own limits and what the household has coming: what goes against it, what isn't known, and
 * what's only worth knowing. It never says to buy or to sell, and places nothing.
 */

/** "against": it breaks a limit, or something would run short. "unknown": Financy can't tell. "fact": neither for nor against. */
export type Stands = "against" | "unknown" | "fine" | "fact"
export interface Check { readonly id: "avoided" | "share" | "held" | "cash" | "low" | "room" | "exchange" | "tax" | "lossRule"; readonly stands: Stands; readonly title: string; readonly says: string }

/** What's bought with money that's in the account, or from another account here. */
export type PaidFrom = "inside" | AccountId

export interface TradeIdea {
  readonly way: Trade["way"]
  readonly thing: Thing
  readonly amount: Cents
  readonly account: HeldAccount
  /** For a sale it doesn't matter. */
  readonly paidFrom: PaidFrom
}

export interface TradeCheck {
  /** What goes against it first, then what isn't known. */
  readonly checks: ReadonlyArray<Check>
  readonly answer: string
  readonly isAgainst: boolean
  /** When it goes by figures from a while ago, or there's no limit set. */
  readonly notes: ReadonlyArray<string>
}

export const kindNames: Readonly<Record<ThingKind, string>> = { fund: "A fund (ETF)", company: "One company", crypto: "Crypto", option: "An option", other: "Something else" }
export const avoidedNames: Readonly<Record<Avoidable, string>> = { company: "Single companies", crypto: "Crypto", option: "Options" }

export const tradeSays = "Try an idea against your own limits, your bills ahead and your contribution room, before you place it at Wealthsimple. Financy doesn't place it, and doesn't say whether it will do well."
export const tradeIsNot = "This isn't advice. It only knows what's in Financy: not what the price will do, and not accounts anywhere else."
export const limitsSay = "These are yours, and only for checking: nothing stops a trade at Wealthsimple. How much to keep in an account is its low-balance alert, in Settings."

/** "5%", or "2.5%" */
const tidyPercent = (share: number): string => `${Number((share * 100).toFixed(2))}%`
const check = (id: Check["id"], stands: Stands, title: string, says: string): Check => ({ id, stands, title, says })

// ── What it's checked against ───────────────────────────────────────────────────────────────────────────────────────

const avoidedCheck = ({ thing, way }: TradeIdea, limits: TradeLimits | undefined): ReadonlyArray<Check> => {
  const isOn = thing.kind !== "fund" && thing.kind !== "other" && isAvoided({ thing, way }, limits)
  return isOn ? [check("avoided", "against", "On your list", `You said you won't buy ${avoidedNames[thing.kind as Avoidable].toLowerCase()}.`)] : []
}

const shareCheck = (link: WealthsimpleLink, trade: Trade, limits: TradeLimits | undefined): ReadonlyArray<Check> => {
  const { symbol, kind } = trade.thing, title = "How much in one thing"
  if (kind === "fund") return []
  const share = shareAfter(link, trade, limits)
  if (!share) return trade.way === "sell" ? [] : [check("share", "unknown", title, `Financy can't tell what share ${symbol} would be: part of what you hold hasn't come in.`)]
  const goes = `${symbol} would go from ${percent(share.before)} to ${percent(share.after)} of your investments`
  return [trade.way === "sell" || share.most === undefined ? check("share", "fact", title, `${goes}.`)
    : share.isOver ? check("share", "against", title, `${goes}, over your limit of ${tidyPercent(share.most)}.`)
    : check("share", "fine", title, `${goes}, within your limit of ${tidyPercent(share.most)}.`)]
}

/** What has to be there for it: the fee for changing dollars comes on top. */
const toPay = (trade: TradeIdea): Cents => Money.add(trade.amount, exchangeCost(trade) ?? Money.zero)
const withFee = (trade: TradeIdea): string => { const fee = exchangeCost(trade); return fee === undefined ? "" : ` That counts ${wholeMoney(fee)} for changing dollars.` }

const insideCheck = (link: WealthsimpleLink, trade: TradeIdea, name: string): Check => {
  const { account } = trade, amount = toPay(trade), fee = withFee(trade), has = uninvestedIn(link, account), title = `Money in ${name}`
  return has === undefined ? check("cash", "unknown", title, "Financy can't tell how much isn't invested there. Sync Wealthsimple first.")
    : amount > has ? check("cash", "against", title, `About ${wholeMoney(has)} isn't invested there, ${wholeMoney(Money.subtract(amount, has))} short of this.${fee}`)
    : check("cash", "fine", title, `About ${wholeMoney(has)} isn't invested there, and ${wholeMoney(Money.subtract(has, amount))} would be left.${fee}`)
}

/** Interest the forecast has paid out by a day that the money wouldn't have earned: it's paid on a month's last. Rounded up. */
const forgone = (from: Account, h: Household, amount: Cents, today: Day, by: Day): Cents => {
  const next = Days.civil(Days.addDays(by, 1)), paidThrough = Days.addDays(Days.day(next.year, next.month, 1), -1), days = Math.max(0, Days.addDays(paidThrough, 1) - today)
  return Money.cents(Math.ceil((amount * Math.max(0, rateFor(from, h.preferences.rateScenario ?? "expected") ?? 0) * days) / 365))
}
const lowCheck = (h: Household, from: Account, trade: TradeIdea, today: Day): Check => {
  const { lowBalanceAlert: alert, name } = from, days = h.preferences.lookAheadDays, low = lowPoint(outlook(h, today), from.id, days, alert), title = `What's left in ${name}`
  if (!low || from.waitingForBalance) return check("low", "unknown", title, `Financy doesn't know ${name}'s balance yet.`)
  const floor = alert ?? Money.zero, amount = toPay(trade), fee = withFee(trade), after = Money.subtract(low.balance, Money.add(amount, forgone(from, h, amount, today, low.day))), under = alert === undefined ? "below zero" : `under your ${wholeMoney(alert)} alert`, when = relativeDayInline(low.day, today)
  return after >= floor ? check("low", "fine", title, `Its lowest in the next ${days} days would be ${wholeMoney(after)}, ${when}, after the bills and pay ahead.${fee}`)
    : low.balance < floor ? check("low", "against", title, `It's already expected to drop to ${wholeMoney(low.balance)} ${when}, ${under}. This would make it ${wholeMoney(after)}.${fee}`)
    : check("low", "against", title, `It would drop to ${wholeMoney(after)} ${when}, ${under}, after the bills and pay ahead.${fee}`)
}

/** What can still go into the plan an account is in, and how sure that is. Undefined when Financy doesn't keep track of it. */
const roomFor = (h: Household, account: HeldAccount, today: Day, dayOf: (at: Moment) => Day): { readonly left: Cents; readonly unsure?: "workedOut" | "unread" } | undefined => {
  const of = heldRegistration(account), { year } = Days.civil(today)
  // A spousal RRSP goes by the room of whoever puts the money in, which the sign-in doesn't say.
  if ((of !== "tfsa" && of !== "rrsp") || account.type.includes("SPOUSAL")) return undefined
  const { rrsp, tfsa } = contributionRoom(h, year), typed = (of === "tfsa" ? tfsa : rrsp).left
  if (typed !== undefined) {
    // What went in this year comes from Wealthsimple, so without a sync this year there can be less left than this.
    const link = h.investments.wealthsimple, read = link?.lastSync
    return taxFiguresOf(link, year) !== undefined || (read !== undefined && Days.civil(dayOf(read)).year === year) ? { left: typed } : { left: typed, unsure: "unread" }
  }
  const before = carriedOver(h, today, dayOf), left = of === "tfsa" ? before.tfsa && Money.subtract(before.tfsa.room, tfsa.used) : before.rrsp?.left
  return left === undefined ? undefined : { left, unsure: "workedOut" }
}
const roomCheck = (h: Household, trade: TradeIdea, name: string, today: Day, dayOf: (at: Moment) => Day): ReadonlyArray<Check> => {
  const { account } = trade, amount = toPay(trade)
  if (isTaxed(account)) return []
  const title = "Contribution room", of = heldRegistration(account)
  if (of === "rrif" || of === "lira" || of === "lif") return [check("room", "against", title, `New money can't go into a ${of.toUpperCase()}: only what's moved from another plan can.`)]
  if (account.type.includes("RESP")) return [check("room", "unknown", title, "Financy doesn't keep track of what went into an RESP. Each child has a lifetime limit of $50,000, over all plans.")]
  const room = roomFor(h, account, today, dayOf), plan = of?.toUpperCase()
  if (!room) return [check("room", "unknown", title, `Financy doesn't know how much you can still put into ${name}. Check CRA My Account first: going over is taxed each month.`)]
  const { left, unsure } = room, after = Money.subtract(left, amount)
  const how = `${withFee(trade)}${unsure === "workedOut" ? " Financy worked that out from last year, so check it with CRA My Account." : unsure === "unread" ? " What you put in this year hasn't come in, so sync Wealthsimple first." : ""}`
  return [after < 0
    ? check("room", unsure ? "unknown" : "against", title, left > 0 ? `You have ${wholeMoney(left)} of ${plan} room left, so this goes ${wholeMoney(Money.negate(after))} over.${how}` : `You have no ${plan} room left.${how}`)
    : check("room", unsure ? "unknown" : "fine", title, `You have ${wholeMoney(left)} of ${plan} room left, and ${wholeMoney(after)} after this.${how}`)]
}

const exchangeCheck = (trade: TradeIdea): ReadonlyArray<Check> => {
  const cost = exchangeCost(trade)
  return cost === undefined ? [] : [check("exchange", "fact", "Changing dollars", `About ${wholeMoney(cost)}, at Wealthsimple's ${percent(exchangeRate)}, unless the account holds US dollars.${trade.way === "buy" ? " Selling costs about as much again." : ""}`)]
}

const heldCheck = (link: WealthsimpleLink, trade: TradeIdea, name: string): Check => {
  const has = heldThere(link, trade), { amount, thing: { symbol } } = trade, title = `${symbol} in ${name}`
  return has === undefined ? check("held", "unknown", title, "Financy can't tell how much you hold there. Sync Wealthsimple first.")
    : amount > has ? check("held", "against", title, has === 0 ? `You don't hold any there.` : `You hold ${wholeMoney(has)} there, less than this.`)
    : check("held", "fine", title, `You hold ${wholeMoney(has)} there, and ${wholeMoney(Money.subtract(has, amount))} would be left.`)
}
const taxCheck = (link: WealthsimpleLink, trade: TradeIdea, name: string): Check => {
  const gain = gainOnSale(link, trade), title = "Tax"
  return gain === "sheltered" ? check("tax", "fact", title, `Nothing is taxed for selling inside ${name}.`)
    : gain === "otherMoney" ? check("tax", "unknown", title, "Tax goes by the exchange rate on the day you bought it, which Financy doesn't have, so it can't tell how much of this is gain.")
    : gain === "shared" ? check("tax", "unknown", title, "Some of it is in a joint account, and Financy doesn't know which part is yours, so it can't tell how much of this is gain.")
    : gain === undefined ? check("tax", "unknown", title, "Financy doesn't know what you paid for all of it, so it can't tell how much of this is gain.")
    : gain < 0 ? check("tax", "fact", title, `About ${wholeMoney(Money.negate(gain))} of loss, which can lower tax on other gains. Some or all of it doesn't count if you or your spouse buy the same thing within 30 days before or after, in any account, and still hold it 30 days after the sale.`)
    : check("tax", "fact", title, `About ${wholeMoney(gain)} of this is gain, and half of that counts as income.`)
}
const lossRule = (link: WealthsimpleLink): ReadonlyArray<Check> => hasTaxedInvesting(link)
  ? [check("lossRule", "fact", "If you sold it at a loss", "If you or your spouse sold it at a loss within 30 days of buying it, in any account, and still hold it 30 days after that sale, some or all of the loss doesn't count for tax. Financy doesn't see past trades.")] : []

// ── The answer ──────────────────────────────────────────────────────────────────────────────────────────────────────

const order: ReadonlyArray<Stands> = ["against", "unknown", "fine", "fact"]
const count = (n: number, one: string, more: string): string => `${n} ${n === 1 ? one : more}`
const answerFor = (checks: ReadonlyArray<Check>): string => {
  const against = checks.filter((c) => c.stands === "against").length, unknown = checks.filter((c) => c.stands === "unknown").length
  return against > 0 ? `${count(against, "thing goes", "things go")} against this${unknown > 0 ? `, and ${count(unknown, "isn't", "aren't")} certain` : ""}.`
    : unknown > 0 ? `Nothing Financy knows goes against this, but ${count(unknown, "thing isn't", "things aren't")} certain.`
    : "Nothing Financy knows goes against this."
}

/** Figures from a sync longer ago than this can have changed since. */
const freshFor = 7
const notesOn = (h: Household, link: WealthsimpleLink, { thing, way }: TradeIdea, today: Day, dayOf: (at: Moment) => Day): ReadonlyArray<string> => {
  const read = link.lastSync === undefined ? undefined : dayOf(link.lastSync)
  return [
    ...(read !== undefined && today - read > freshFor ? [`What you hold is from the sync of ${dayName(read, today)}.`] : []),
    ...(way === "buy" && thing.kind !== "fund" && h.investments.limits?.mostInOne === undefined ? ["You haven't set the most you want in one company."] : [])
  ]
}

/** Undefined until Wealthsimple is connected. */
export const checkTrade = (h: Household, idea: TradeIdea, today: Day, dayOf: (at: Moment) => Day): TradeCheck | undefined => {
  const link = h.investments.wealthsimple
  if (!link) return undefined
  const { account, paidFrom, way } = idea, name = nameOf(h, account), { limits } = h.investments, from = paidFrom === "inside" ? undefined : findAccount(h.ledger, paidFrom)
  const trade: Trade = { ...idea, isNewMoney: from !== undefined && !link.accounts.some((a) => !isSavings(a.type) && h.investments.links.some((l) => l.account === from.id && l.wealthsimple === a.id)) }
  const all = way === "sell" ? [heldCheck(link, idea, name), ...shareCheck(link, trade, limits), ...exchangeCheck(idea), taxCheck(link, idea, name)] : [
    ...avoidedCheck(idea, limits), ...shareCheck(link, trade, limits), ...(from ? [lowCheck(h, from, idea, today), ...roomCheck(h, idea, name, today, dayOf)] : [insideCheck(link, idea, name)]), ...exchangeCheck(idea), ...lossRule(link)
  ]
  const checks = all.toSorted((a, b) => order.indexOf(a.stands) - order.indexOf(b.stands))
  return { checks, answer: answerFor(checks), isAgainst: checks.some((c) => c.stands === "against"), notes: notesOn(h, link, idea, today, dayOf) }
}

// ── What to pick from ───────────────────────────────────────────────────────────────────────────────────────────────

export interface TradeChoices {
  readonly accounts: ReadonlyArray<{ readonly account: HeldAccount; readonly name: string }>
  /** Each thing that's held, once. */
  readonly held: ReadonlyArray<Thing & { readonly id: string; readonly name: string; readonly accounts: ReadonlyArray<string> }>
  readonly payers: ReadonlyArray<Account>
}
/** Undefined where there's no account that someone trades in themselves. */
export const tradeChoices = (h: Household): TradeChoices | undefined => {
  const link = h.investments.wealthsimple, accounts = link ? tradedIn(link).map((account) => ({ account, name: nameOf(h, account) })) : []
  if (!link || accounts.length === 0) return undefined
  const ids = new Set(accounts.map((a) => a.account.id)), held = (link.holdings ?? []).filter((x) => ids.has(x.accountID) && x.value > 0)
  return {
    accounts, payers: canRunLow(h).filter((a) => a.registration === undefined),
    held: [...Map.groupBy(held, (x) => x.securityID).values()].map((all) => ({ ...thingOf(all[0]!), id: all[0]!.securityID, name: all[0]!.name, accounts: all.map((x) => x.accountID) })).toSorted((a, b) => (a.symbol < b.symbol ? -1 : 1))
  }
}

/** What's typed, as what's held when it has that symbol. Of two companies with it, the one that trades in those dollars; else it counts as both. */
export const thingTyped = (h: Household, typed: Thing): Thing => {
  const all = h.investments.wealthsimple ? heldNamed(h.investments.wealthsimple, typed.symbol) : [], fit = all.length > 1 ? all.filter((x) => x.currency === typed.currency) : all, held = fit[0] ?? all[0]
  return held && fit.length === 1 ? { ...thingOf(held), currency: typed.currency } : held ? { symbol: held.symbol, kind: thingOf(held).kind, currency: typed.currency } : { ...typed, symbol: typed.symbol.trim().toUpperCase() }
}

export const setTradeLimits = (h: Household, limits: TradeLimits): Dealing => doing(h, { domain: "investments", command: { kind: "setTradeLimits", limits } }, "Changed your limits for buying.")
/** "At most 5% in one company · No crypto", or that there are none. */
export const limitsWords = ({ mostInOne, wontBuy = [] }: TradeLimits = {}): string => {
  const all = [...(mostInOne === undefined ? [] : [`At most ${tidyPercent(mostInOne)} in one company`]), ...(wontBuy.length > 0 ? [`No ${wontBuy.map((k) => avoidedNames[k].toLowerCase()).join(", ")}`] : [])]
  return all.length === 0 ? "None set yet" : all.join(" · ")
}
