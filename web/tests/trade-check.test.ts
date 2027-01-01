import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { warnBelow } from "../src/application/alerts.ts"
import { type Check, checkTrade, limitsWords, setTradeLimits, thingTyped, tradeChoices, type TradeIdea } from "../src/application/investments/trade-check.ts"
import { outlook } from "../src/application/household-forecast.ts"
import { lowPoint } from "../src/contexts/forecast/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { gainOnSale, type HeldAccount, type Holding, shareAfter, type Thing, type TradeLimits, uninvestedIn, type WealthsimpleLink } from "../src/contexts/investments/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type Day, Days, type Moment, Money } from "../src/shared-kernel/index.ts"
import { $, d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* A trade in mind, against someone's own limits and what's ahead. Every amount is made up. */

const today = d("2026-12-09"), at = 1_000 as Moment, dayOf = (): Day => today
const account = (id: string, type: string, value: number): HeldAccount => ({ id, name: id, type, currency: "CAD", status: "open", value: $(value) })
const holding = (accountID: string, symbol: string, value: number, more: Partial<Holding> = {}): Holding =>
  ({ accountID, securityID: `sec-${symbol}-${more.currency ?? "CAD"}`, symbol, name: symbol, securityType: "EQUITY", quantity: 1, value: $(value), currency: "CAD", ...more })
const link: WealthsimpleLink = {
  accounts: [account("tfsa", "SELF_DIRECTED_TFSA", 10_000), account("rrsp", "SELF_DIRECTED_RRSP", 60_000), account("open", "SELF_DIRECTED_NON_REGISTERED", 20_000), account("other", "SELF_DIRECTED_NON_REGISTERED", 6000), account("managed", "MANAGED_TFSA", 4000), account("cash", "CASH", 1000)],
  throughPayroll: [], tax: [{ year: 2026, rrspContributions: $(0), interest: $(0), dividends: $(0), tfsaContributions: $(2000) }], tfsaRoom: $(7000), tfsaRoomYear: 2026, lastSync: at, holdingsAsOf: at,
  holdings: [
    holding("tfsa", "VEQT", 8000, { securityType: "EXCHANGE_TRADED_FUND" }), holding("rrsp", "VBAL", 60_000, { securityType: "EXCHANGE_TRADED_FUND" }),
    holding("open", "SHOP", 3000, { bookValue: $(2000) }), holding("other", "SHOP", 1000, { bookValue: $(1000), name: "Shop Inc" }), holding("open", "DOWN", 1000, { bookValue: $(4000) })
  ]
}
const sample = demo()
const home = (limits?: TradeLimits, of = link): Household => ({ ...sample, investments: { ...sample.investments, wealthsimple: of, links: [], ...(limits ? { limits } : {}) } })
const shop: Thing = { symbol: "SHOP", kind: "company", currency: "CAD" }
const idea = (some: Partial<Omit<TradeIdea, "amount" | "account">> & { readonly amount?: number; readonly in?: string } = {}): TradeIdea => {
  const { amount = 1000, in: into = "tfsa", ...more } = some
  return { way: "buy", thing: shop, paidFrom: "inside", ...more, amount: $(amount), account: link.accounts.find((a) => a.id === into)! }
}
const checked = (h: Household, of: TradeIdea, on = today) => checkTrade(h, of, on, dayOf)!
const one = (h: Household, of: TradeIdea, id: Check["id"]) => checked(h, of).checks.find((c) => c.id === id)
const chequing = sample.ledger.accounts.find((a) => a.name === "Everyday Chequing")!

describe("a trade against someone's limits", () => {
  it("counts a company across accounts and exchanges, and only what's over the limit", () => {
    // $4,000 of $100,000 is held.
    expect(one(home({ mostInOne: 0.05 }), idea(), "share")).toMatchObject({ stands: "fine", says: "SHOP would go from 4.0% to 5.0% of your investments, within your limit of 5%." })
    expect(one(home({ mostInOne: 0.05 }), idea({ amount: 1001 }), "share")?.stands).toBe("against")
    expect(one(home(), idea(), "share")?.stands).toBe("fact")
    expect(checked(home(), idea()).notes).toContain("You haven't set the most you want in one company.")
  })
  it("counts new money in the whole, and money that's at Wealthsimple already once", () => {
    const trade = { ...idea({ amount: 10_000 }), isNewMoney: true }
    expect(shareAfter(link, trade)?.after).toBeCloseTo(14_000 / 110_000, 10)
    expect(shareAfter(link, { ...trade, isNewMoney: false })?.after).toBeCloseTo(0.14, 10)
    const linked = { ...home(), investments: { ...home().investments, links: [{ account: chequing.id, wealthsimple: "open" }] } }
    expect(one(linked, idea({ amount: 10_000, paidFrom: chequing.id }), "share")?.says).toContain("14.0%")
    expect(one(home(), idea({ amount: 10_000, paidFrom: chequing.id }), "share")?.says).toContain("12.7%")
  })
  it("has no share for a fund, and doesn't guess one while something hasn't come in", () => {
    expect(one(home({ mostInOne: 0.05 }), idea({ thing: { symbol: "VEQT", kind: "fund", currency: "CAD" } }), "share")).toBeUndefined()
    expect(one(home({ mostInOne: 0.05 }, { ...link, holdingsAsOf: 5 as Moment }), idea(), "share")?.stands).toBe("unknown")
    const untold = { ...link, accounts: link.accounts.map(({ value, ...a }) => (a.id === "rrsp" ? a : { ...a, value: value! })) }
    expect(one(home({ mostInOne: 0.05 }, untold), idea(), "share")?.stands).toBe("unknown")
  })
  it("takes the fee for changing dollars out of what's left", () => {
    const thing = { ...shop, currency: "USD" }
    expect(one(home({ mostInOne: 0.05 }), idea({ thing }), "share")?.stands).toBe("against")
    expect(shareAfter(link, { ...idea({ thing }), isNewMoney: true })?.after).toBeCloseTo(5000 / 101_000, 10)
  })
  it("leaves savings out, and counts what comes from them as new", () => {
    const unsaid = { ...link, accounts: link.accounts.map(({ value, ...a }) => (a.id === "cash" ? a : { ...a, value: value! })) }
    expect(one(home({ mostInOne: 0.04 }, unsaid), idea(), "share")?.stands).toBe("against")
    const more = { ...link, accounts: link.accounts.map((a) => (a.id === "cash" ? { ...a, value: $(900_000) } : a)) }
    const h = { ...home(undefined, more), investments: { ...home(undefined, more).investments, links: [{ account: chequing.id, wealthsimple: "cash" }] } }
    expect(one(h, idea(), "share")?.says).toContain("from 4.0% to 5.0%")
    expect(one(h, idea({ amount: 10_000, paidFrom: chequing.id }), "share")?.says).toContain("12.7%")
  })
  it("keeps two companies with one symbol apart", () => {
    const two = { ...link, holdings: [holding("open", "T", 2000, { name: "TELUS Corp" }), holding("open", "T", 3000, { name: "AT&T Inc", currency: "USD" })] }
    const h = home(undefined, two), telus = tradeChoices(h)!.held.find((x) => x.name === "TELUS Corp")!
    expect(one(h, idea({ thing: telus }), "share")?.says).toContain("from 2.0% to 3.0%")
    expect(one(h, idea({ thing: thingTyped(h, { symbol: "t", kind: "company", currency: "CAD" }) }), "share")?.says).toContain("from 2.0% to 3.0%")
    expect(one(h, idea({ way: "sell", in: "open", thing: telus, amount: 2500 }), "held")?.stands).toBe("against")
  })
  it("says what's on the list of things not to buy, but not when it's sold", () => {
    const h = home({ wontBuy: ["company"] })
    expect(one(h, idea(), "avoided")).toMatchObject({ stands: "against", says: "You said you won't buy single companies." })
    expect(one(h, idea({ way: "sell", in: "open" }), "avoided")).toBeUndefined()
    expect(one(h, idea({ thing: { symbol: "VEQT", kind: "fund", currency: "CAD" } }), "avoided")).toBeUndefined()
  })
  it("takes what's typed for what's held under that symbol", () => {
    expect(thingTyped(home(), { symbol: "veqt.to ", kind: "company", currency: "CAD" })).toEqual({ symbol: "VEQT", name: "VEQT", kind: "fund", currency: "CAD" })
    expect(thingTyped(home(), { symbol: "abc", kind: "company", currency: "USD" })).toEqual({ symbol: "ABC", kind: "company", currency: "USD" })
  })
})

describe("the money for a trade", () => {
  it("is what isn't invested in the account", () => {
    expect(uninvestedIn(link, link.accounts[0]!)).toBe($(2000))
    expect(one(home(), idea({ amount: 2000 }), "cash")?.stands).toBe("fine")
    expect(one(home(), idea({ amount: 2001 }), "cash")).toMatchObject({ stands: "against" })
    expect(one(home(undefined, { ...link, holdingsAsOf: 5 as Moment }), idea(), "cash")?.stands).toBe("unknown")
  })
  it("leaves the paying account above its alert at its lowest, or goes against it", () => {
    const h = home(), low = lowPoint(outlook(h, today), chequing.id, h.preferences.lookAheadDays, chequing.lowBalanceAlert)!, room = low.balance - chequing.lowBalanceAlert!
    expect(room).toBeGreaterThan(0)
    const from = (cents: number, of = h) => one(of, { ...idea({ paidFrom: chequing.id }), amount: Money.cents(cents) }, "low")
    expect(from(room)?.stands).toBe("fine")
    expect(from(room + 1)).toMatchObject({ stands: "against" })
    expect(from(room + 1)?.says).toContain("under your $500 alert")
    const { command } = Result.getOrThrow(warnBelow(h, chequing.id, undefined)), without = Result.getOrThrow(change(h, command))
    expect(from(low.balance, without)?.stands).toBe("fine")
    expect(from(low.balance + 1, without)?.says).toContain("below zero")
  })
  it("uses contribution room only when it comes from outside", () => {
    // $7,000 of room, $2,000 of it used.
    expect(one(home(), idea(), "room")).toBeUndefined()
    expect(one(home(), idea({ amount: 5000, paidFrom: chequing.id }), "room")?.stands).toBe("fine")
    expect(one(home(), idea({ amount: 5001, paidFrom: chequing.id }), "room")).toMatchObject({ stands: "against", says: "You have $5,000 of TFSA room left, so this goes $1 over." })
    expect(one(home(), idea({ in: "open", paidFrom: chequing.id }), "room")).toBeUndefined()
  })
  it("isn't certain of room that was worked out, or that nobody said", () => {
    const next = checkTrade(home(), idea({ paidFrom: chequing.id }), d("2027-01-04"), dayOf)!.checks.find((c) => c.id === "room")
    expect(next).toMatchObject({ stands: "unknown" })
    expect(next?.says).toContain("worked that out from last year")
    const spousal = { ...idea({ paidFrom: chequing.id }), account: account("rrsp", "SELF_DIRECTED_SPOUSAL_RRSP", 60_000) }
    expect(one(home(), spousal, "room")).toMatchObject({ stands: "unknown" })
    expect(one(home(), { ...spousal, account: account("fhsa", "SELF_DIRECTED_FHSA", 100) }, "room")).toMatchObject({ stands: "unknown" })
  })
  it("has no new money for a plan that only pays out", () => {
    const into = (type: string) => one(home(), { ...idea({ paidFrom: chequing.id }), account: account("x", type, 100) }, "room")
    expect(["SELF_DIRECTED_RRIF", "SELF_DIRECTED_LIRA", "SELF_DIRECTED_LIF"].map((t) => into(t)?.stands)).toEqual(["against", "against", "against"])
    expect(into("SELF_DIRECTED_RESP")).toMatchObject({ stands: "unknown" })
  })
  it("isn't certain of room while this year's contributions haven't come in", () => {
    const told = checkTrade(home(undefined, { ...link, tax: [] }), idea({ paidFrom: chequing.id }), today, () => d("2025-12-30"))!.checks.find((c) => c.id === "room")
    expect(told).toMatchObject({ stands: "unknown" })
    expect(told?.says).toContain("sync Wealthsimple first")
  })
  it("counts the fee for changing dollars in what has to be there", () => {
    const dollars = { ...shop, currency: "USD" }
    expect(one(home(), idea({ amount: 2000, thing: dollars }), "cash")).toMatchObject({ stands: "against" })
    expect(one(home(), idea({ amount: 1970, thing: dollars }), "cash")?.stands).toBe("fine")
    expect(one(home(), idea({ amount: 5000, thing: dollars, paidFrom: chequing.id }), "room")?.stands).toBe("against")
  })
  it("leaves out interest that the money would have earned", () => {
    const h = home(), low = (rate: number) => {
      const accounts = h.ledger.accounts.map((a) => (a.id === chequing.id ? { ...a, rates: { expected: rate } } : a)), of = { ...h, ledger: { ...h.ledger, accounts } }, from = accounts.find((a) => a.id === chequing.id)!
      const at = lowPoint(outlook(of, today), from.id, of.preferences.lookAheadDays, from.lowBalanceAlert)!
      return one(of, { ...idea({ paidFrom: from.id }), amount: Money.cents(at.balance - from.lowBalanceAlert!) }, "low")?.stands
    }
    expect([low(0), low(0.05)]).toEqual(["fine", "against"])
  })
  it("says what changing dollars takes", () => {
    expect(one(home(), idea({ thing: { ...shop, currency: "USD" } }), "exchange")?.says).toMatch(/^About \$15, at Wealthsimple's 1\.5%.*Selling costs about as much again\.$/)
    expect(one(home(), idea(), "exchange")).toBeUndefined()
  })
})

describe("selling", () => {
  it("can't be of more than is held there", () => {
    expect(one(home(), idea({ way: "sell", in: "open", amount: 3000 }), "held")?.stands).toBe("fine")
    expect(one(home(), idea({ way: "sell", in: "open", amount: 3001 }), "held")?.stands).toBe("against")
    expect(one(home(), idea({ way: "sell", in: "tfsa" }), "held")?.says).toBe("You don't hold any there.")
  })
  it("averages what was paid over the taxed accounts, and taxes nothing in a registered one", () => {
    // $4,000 held for $3,000 paid: a quarter of it is gain.
    expect(gainOnSale(link, idea({ in: "open", amount: 1000 }))).toBe($(250))
    expect(gainOnSale(link, idea({ in: "tfsa" }))).toBe("sheltered")
    const down = idea({ way: "sell", in: "open", amount: 500, thing: { symbol: "DOWN", kind: "company", currency: "CAD" } })
    expect(gainOnSale(link, down)).toBe($(-1500))
    expect(one(home(), down, "tax")?.says).toContain("within 30 days")
    const untold = { ...link, holdings: link.holdings!.map(({ bookValue: _, ...x }) => x) }
    expect(one(home(undefined, untold), down, "tax")?.stands).toBe("unknown")
    expect(one(home(undefined, { ...link, holdingsAsOf: 5 as Moment }), down, "tax")?.stands).toBe("unknown")
    const joint = { ...link, accounts: link.accounts.map((a) => (a.id === "other" ? { ...a, type: "SELF_DIRECTED_JOINT_NON_REGISTERED" } : a)) }
    expect(one(home(undefined, joint), idea({ way: "sell", in: "open" }), "tax")).toMatchObject({ stands: "unknown" })
    expect(one(home(undefined, joint), idea({ way: "sell", in: "open" }), "tax")?.says).toContain("joint account")
    expect(one(home(undefined, joint), down, "tax")?.stands).toBe("fact")
    const dollars = { ...link, holdings: link.holdings!.map((x) => ({ ...x, currency: "USD" })) }
    expect(one(home(undefined, dollars), down, "tax")).toMatchObject({ stands: "unknown" })
    expect(one(home(undefined, dollars), down, "tax")?.says).toContain("exchange rate on the day you bought it")
  })
})

describe("what a check comes to", () => {
  it("puts what goes against it first, and never says to go ahead", () => {
    const { answer, checks, isAgainst } = checked(home({ mostInOne: 0.01, wontBuy: ["company"] }), idea({ amount: 9000 }))
    expect([isAgainst, answer]).toEqual([true, "3 things go against this."])
    expect(checks.map((c) => c.stands)).toEqual(["against", "against", "against", "fact"])
    expect(checked(home({ mostInOne: 0.5 }), idea()).answer).toBe("Nothing Financy knows goes against this.")
    expect(checked(home(), { ...idea({ amount: 1, paidFrom: chequing.id }), account: account("fhsa", "SELF_DIRECTED_FHSA", 100) }).answer).toBe("Nothing Financy knows goes against this, but 1 thing isn't certain.")
  })
  it("says when the holdings are from a while ago", () => {
    expect(checked(home(), idea(), Days.addDays(today, 7)).notes.join()).not.toContain("sync of")
    expect(checked(home(), idea(), Days.addDays(today, 8)).notes).toContain("What you hold is from the sync of Dec 9.")
  })
  it("offers only accounts someone trades in, and no registered one to pay from", () => {
    const choices = tradeChoices(home())!
    expect(choices.accounts.map((a) => a.name)).toEqual(["rrsp", "open", "tfsa", "other"])
    expect(choices.payers.every((p) => p.registration === undefined)).toBe(true)
    expect(tradeChoices({ ...sample, investments: { links: [] } })).toBeUndefined()
  })
})

describe("the limits", () => {
  const set = (h: Household, limits: TradeLimits) => Result.map(setTradeLimits(h, limits), ({ command }) => Result.getOrThrow(change(h, command)))
  it("are kept in the household's file, and gone once nothing is set", () => {
    const h = Result.getOrThrow(set(sample, { mostInOne: 0.05, wontBuy: ["crypto", "option"] }))
    expect(Result.getOrThrow(read(writeHousehold(h))).household.investments.limits).toEqual({ mostInOne: 0.05, wontBuy: ["crypto", "option"] })
    expect(limitsWords(h.investments.limits)).toBe("At most 5% in one company · No crypto, options")
    const none = Result.getOrThrow(set(h, {}))
    expect("limits" in none.investments).toBe(false)
    expect(limitsWords(none.investments.limits)).toBe("None set yet")
  })
  it("refuse a share that isn't one", () => {
    expect([0, -0.1, 1.01, Number.NaN].map((mostInOne) => Result.isFailure(setTradeLimits(sample, { mostInOne })))).toEqual([true, true, true, true])
  })
})
