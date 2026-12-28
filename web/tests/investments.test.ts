import * as fc from "fast-check"
import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { setCost } from "../src/application/investments/costs.ts"
import { hasNextToPlan, nextToPlan } from "../src/application/investments/next-to-plan.ts"
import { planOf } from "../src/application/retirement/plan-ahead.ts"
import { planView } from "../src/application/retirement/plan-view.ts"
import { incomeYears, investmentIncome, investmentReport } from "../src/application/investments/report.ts"
import { contributionRoom, setTfsaRoom } from "../src/application/investments/room.ts"
import { setSplit } from "../src/application/investments/splits.ts"
import { whichAccountFirst } from "../src/application/investments/which-account-first.ts"
import { inOnePlaceSays, percent, planLasts } from "../src/application/investments/words.ts"
import { rrspUsed, yearsTax } from "../src/application/pay/year-tax.ts"
import { howLongAgo } from "../src/application/relative-day.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import {
  type ActivityRow, addedUp, costsOf, goneInSince, guidelineFor, type HeldAccount, histories, type HistoryPoint, type Holding, holdingsOf, inOnePlace, madeOf, performances, readWords, returnOver, sharesOf, timeWeighted, type TypedSplit, type WealthsimpleLink, wholeHistory, wordsOf,
  yearlyFeeRate, yearsIncome
} from "../src/contexts/investments/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type Day, Days, type Moment, Money } from "../src/shared-kernel/index.ts"
import { demo } from "./support/fixtures.ts"

const d = (iso: string): Day => Days.fromIso(iso)!, $ = (dollars: number) => Money.centsFromDollars(dollars)!
const at = (iso: string, value: number, put: number): HistoryPoint => ({ date: d(iso), value: $(value), netDeposits: $(put) })
const account = (id: string, type: string, value: number | undefined, put?: number, more: Partial<HeldAccount> = {}): HeldAccount =>
  ({ id, name: id, type, currency: "CAD", status: "open", ...(value === undefined ? {} : { value: $(value) }), ...(put === undefined ? {} : { netDeposits: $(put) }), ...more })
const linkOf = (accounts: ReadonlyArray<HeldAccount>, more: Partial<WealthsimpleLink> = {}): WealthsimpleLink => ({ accounts, throughPayroll: [], tax: [], ...more })
const history = (accountID: string, ...points: ReadonlyArray<HistoryPoint>) => ({ accountID, points })
const today = d("2026-12-05")

const rrsp = history("rrsp", at("2020-06-05", 10_000, 10_000), at("2021-12-03", 12_000, 11_000), at("2023-12-01", 15_000, 14_000), at("2025-12-05", 20_000, 18_000), at("2025-12-26", 20_400, 18_000), at("2026-06-05", 21_000, 19_500), at("2026-12-04", 23_000, 20_000))
const tfsa = history("tfsa", at("2024-01-05", 6000, 6000), at("2025-12-05", 10_000, 9000), at("2025-12-26", 10_100, 9000), at("2026-06-05", 12_000, 12_000), at("2026-12-04", 12_600, 12_000))
const cash = history("cash", at("2025-12-05", 4000, 4000), at("2026-12-04", 5100, 5000))
const three = linkOf([
  account("rrsp", "SELF_DIRECTED_RRSP", 23_000, 20_000), account("tfsa", "SELF_DIRECTED_TFSA", 12_600, 12_000), account("cash", "CASH", 5100),
  account("usd", "SELF_DIRECTED_NON_REGISTERED", 3000, 3000, { currency: "USD" }), account("card", "CREDIT_CARD", -450)
], { history: [rrsp, tfsa, cash] })

describe("how the investments did", () => {
  it("tells growth from what was put in, for each and together (RI-67)", () => {
    const { each, together } = performances(three, today, today)
    expect(each.map((p) => [p.account.id, p.value, p.netDeposits, p.growth])).toEqual([["rrsp", $(23_000), $(20_000), $(3000)], ["tfsa", $(12_600), $(12_000), $(600)], ["cash", $(5100), $(5000), $(100)]])
    expect(each[0]!.growthRate).toBeCloseTo(0.15, 10)
    expect([together?.value, together?.netDeposits, together?.growth]).toEqual([$(40_700), $(37_000), $(3700)])
    expect(together?.growthRate).toBeCloseTo(0.1, 10)
  })
  it("doesn't take money for growth when nobody said what was put in", () => {
    const untold = account("untold", "SELF_DIRECTED_TFSA", 10_000), { each: [one], together } = performances(linkOf([untold]), today, today)
    expect([one?.value, one?.netDeposits, one?.growth, one?.growthRate, together]).toEqual([$(10_000), undefined, undefined, undefined, undefined])
    const { together: whole } = performances({ ...three, accounts: [...three.accounts, untold] }, today, today)
    expect([whole?.value, whole?.netDeposits, whole?.growth]).toEqual([$(50_700), undefined, undefined])
  })
  it("weighs money that went in during a period by half (RI-68)", () => {
    const over = (years: number) => returnOver(rrsp.points, Days.addDays(today, -365 * years), today)!
    expect([over(1).from, over(1).to, over(1).gain]).toEqual([d("2025-12-05"), d("2026-12-04"), $(1000)])
    expect([over(1).rate, over(3).rate, over(5).rate, over(30).rate].map((r) => r!.toFixed(6))).toEqual([1000 / 21_000, 2000 / 18_000, 2000 / 16_500, 3000 / 15_000].map((r) => r.toFixed(6)))
    const { together } = performances(three, today, today)
    expect([together?.thisYear?.gain, together?.lastYear?.gain]).toEqual([$(200), $(700)])
    expect(together?.lastYear?.rate).toBeCloseTo(700 / 37_000, 10)
    expect(together?.lastYear?.timeWeighted).toBeCloseTo((1 + 500 / 34_000) * (1 - 2000 / 36_750) * (1 + 2200 / 37_750) - 1, 10)
  })
  it("doesn't scale up the return of a young account (RI-69)", () => {
    const link = linkOf([account("new", "MANAGED_NON_REGISTERED", 10_500, 10_000)], { history: [history("new", at("2026-06-05", 10_000, 10_000), at("2026-12-04", 10_500, 10_000))] })
    const { each: [one], together } = performances(link, today, today)
    expect(together).toBeUndefined()
    expect(one?.lastYear?.rate).toBeCloseTo(0.05, 10)
    expect(one?.thisYear).toEqual(one?.lastYear)
  })
  it("doesn't take a deposit for growth in what the investments did (RI-70, UB-30)", () => {
    const weeks = [at("2026-01-02", 1000, 1000), at("2026-01-09", 1100, 1000), at("2026-01-16", 6100, 6000), at("2026-01-23", 6710, 6000)]
    const r = returnOver(weeks, d("2026-01-01"), d("2026-01-24"))!
    expect(r.gain).toBe($(710))
    expect(r.rate).toBeCloseTo(710 / 3500, 10)
    expect(r.timeWeighted).toBeCloseTo(0.21, 10)
    expect(timeWeighted(weeks.slice(1, 3))).toBe(0)
    const loss = returnOver([at("2026-01-02", 1000, 1000), at("2026-01-09", 900, 1000), at("2026-01-16", 1900, 2000), at("2026-01-23", 2090, 2000)], d("2026-01-02"), d("2026-01-23"))!
    expect(loss.timeWeighted).toBeCloseTo(-0.01, 10)
    expect(loss.rate).toBeCloseTo(0.06, 10)
  })
  it("says the same both ways when no money moved (RI-71)", async () => {
    await fc.assert(fc.property(fc.array(fc.integer({ min: 100, max: 1_000_000 }), { minLength: 2, maxLength: 20 }), (values) => {
      const weeks = values.map((v, i): HistoryPoint => ({ date: Days.addDays(d("2026-01-02"), i * 7), value: Money.cents(v), netDeposits: $(1000) })), r = returnOver(weeks, weeks[0]!.date, weeks.at(-1)!.date)!
      // Of what it grew to, as a cent can become thousands of dollars.
      expect((1 + r.timeWeighted!) / (1 + r.rate!)).toBeCloseTo(1, 8)
    }))
  })
  it("gives no figure for weeks it can't tell (RI-72)", () => {
    expect([timeWeighted([]), timeWeighted([at("2026-01-02", 1000, 1000)]), timeWeighted([at("2026-01-02", 0, 0), at("2026-01-09", 0, 0)]), returnOver([], today, today)]).toEqual([undefined, undefined, undefined, undefined])
    expect(timeWeighted([at("2026-01-02", 1000, 1000), at("2026-01-09", 1100, 1000), at("2026-01-16", 0, -2000)])).toBeUndefined()
    expect(timeWeighted([at("2026-01-02", 1000, 1000), at("2026-01-09", 1000, 11_000), at("2026-01-16", 1100, 11_000)])).toBeUndefined()
    // Emptied at what it was worth: that week, and the empty ones after it, are no change.
    expect(timeWeighted([at("2026-01-02", 1000, 1000), at("2026-01-09", 1100, 1000), at("2026-01-16", 0, -100), at("2026-01-23", 0, -100)])).toBeCloseTo(0.1, 10)
  })
})

describe("an account that's empty now, or gone", () => {
  const kept = [account("rrsp", "SELF_DIRECTED_RRSP", 23_000, 20_000), account("cash", "CASH", 5000, 5000)]
  const past = [history("rrsp", at("2026-01-02", 20_000, 20_000), at("2026-12-04", 23_000, 20_000)), history("cash", at("2026-01-02", 5000, 5000), at("2026-12-04", 5000, 5000)), history("tfsa", at("2026-01-02", 10_000, 10_000), at("2026-06-12", 11_000, 10_000))]
  const emptied = linkOf([...kept, account("tfsa", "SELF_DIRECTED_TFSA", 0, -1000)], { history: past }), gone = linkOf(kept, { history: past })
  it.each([["emptied", emptied], ["gone from the sync", gone]])("still counts in the whole and on the chart: %s (RI-73, UB-26)", (_, link) => {
    const { each, together } = performances(link, today, today), end = wholeHistory(link, today).at(-1)!
    expect(each.map((p) => p.account.id)).toEqual(["rrsp", "cash"])
    expect([together?.value, together?.netDeposits, together?.growth, together?.thisYear?.gain]).toEqual([$(28_000), $(24_000), $(4000), $(4000)])
    expect(end).toEqual(at("2026-12-04", 28_000, 24_000))
  })
  it("ends on the day of the sync when no other account has a later point", () => {
    const alone = linkOf([account("tfsa", "SELF_DIRECTED_TFSA", 0, -1000)], { history: [history("tfsa", at("2026-12-04", 11_000, 10_000))] }), ends = (on: Day | undefined) => histories(alone, on)[0]!.points.at(-1)!
    expect([ends(today), ends(d("2026-12-04")), ends(undefined)]).toEqual([at("2026-12-05", 0, -1000), at("2026-12-05", 0, -1000), at("2026-12-05", 0, -1000)])
    expect(performances(alone, today, today).together?.growth).toBe($(1000))
  })
  it("counts what it made also when none of its weeks came in", () => {
    const { together } = performances(linkOf([...kept, account("tfsa", "SELF_DIRECTED_TFSA", 0, -1000), account("unused", "CASH", 0, 0)], { history: past.slice(0, 2) }), today, today)
    expect([together?.growth, together?.thisYear?.gain]).toEqual([$(4000), $(3000)])
  })
  it("isn't taken for empty while its value isn't known", () => {
    const link = linkOf([account("tfsa", "SELF_DIRECTED_TFSA", undefined)], { history: [history("tfsa", at("2026-12-04", 11_000, 10_000))] })
    expect(histories(link, today)[0]!.points).toHaveLength(1)
  })
  it("always leaves the whole and the chart's end the same", async () => {
    const weeks = ["2026-01-02", "2026-06-12", "2026-12-04"]
    await fc.assert(fc.property(fc.array(fc.record({ values: fc.array(fc.integer({ min: 1, max: 9000 }), { minLength: 3, maxLength: 3 }), put: fc.integer({ min: 1, max: 9000 }), state: fc.constantFrom("open", "empty", "gone"), weeks: fc.integer({ min: 1, max: 3 }) }), { minLength: 2, maxLength: 5 }), (all) => {
      const link = linkOf(
        all.flatMap((a, i) => (a.state === "gone" ? [] : [account(`${i}`, "MANAGED_TFSA", a.state === "empty" ? 0 : a.values[a.weeks - 1]!)])),
        { history: all.map((a, i) => history(`${i}`, ...weeks.slice(0, a.weeks).map((w, n) => at(w, a.values[n]!, a.put)))) }
      )
      const { each, together } = performances(link, today, today), end = wholeHistory(link, today).at(-1)!, whole = together ?? each[0]!
      expect([whole.value, whole.netDeposits]).toEqual([end.value, end.netDeposits])
    }))
  })
  it("adds accounts up by carrying each one on", () => {
    expect(addedUp([rrsp.points, tfsa.points, cash.points]).find((p) => p.date === d("2025-12-26"))).toEqual(at("2025-12-26", 34_500, 31_000))
  })
})

describe("what was paid and charged", () => {
  const row = (iso: string, words: string, amount: number): ActivityRow => ({ day: d(iso), words, amount: $(amount) })
  const rows = [
    row("2026-03-27", "Dividend: VEQT", 45), row("2026-06-26", "Dividend", 75), row("2026-06-26", "Non-resident tax", -1.8), row("2026-06-30", "Interest", 60), row("2026-11-30", "Interest", 40), row("2026-11-30", "Stock lending earnings", 2.5),
    row("2026-02-10", "Fee", -150), row("2026-02-20", "Reimbursement: account transfer fee", 100), row("2026-02-21", "Reimbursement", -5), row("2025-12-19", "Dividend: VEQT", 30), row("2026-05-01", "Coffee", -4)
  ]
  it("goes by the words the sync files it under", () => {
    const y = yearsIncome(rows, 2026)
    expect([y.dividends[2], y.dividends[5], y.interest[5], y.interest[10]]).toEqual([$(45), $(75), $(60), $(42.5)])
    expect([y.allDividends, y.allInterest, y.fees, y.rebates, y.netFees, y.foreignTax]).toEqual([$(120), $(102.5), $(-150), $(100), $(50), $(-1.8)])
    expect(yearsIncome(rows, 2025).allDividends).toBe($(30))
    for (const was of [{ kind: "dividend", fund: "XEQT" }, { kind: "dividend" }, { kind: "interest" }, { kind: "stockLending" }, { kind: "managementFee" }, { kind: "otherFee" }, { kind: "reimbursement", of: "a fee" }, { kind: "nonResidentTax" }] as const) expect(readWords(wordsOf(was))).toEqual(was)
    expect(readWords("My dividend")).toBeUndefined()
  })
  it("tells a year's fees against the average value (RI-75)", () => {
    const one = account("managed", "MANAGED_TFSA", 10_000), points = history("managed", at("2025-11-07", 9000, 9000), at("2026-03-06", 9500, 9000), at("2026-12-04", 10_500, 9000))
    expect(yearlyFeeRate(one, points, [row("2026-03-31", "Management fee", -30), row("2026-04-30", "Reimbursement: fee", 6), row("2026-05-01", "Fee", -100), row("2025-12-05", "Management fee", -50)], today)).toBeCloseTo(0.0024, 10)
    expect(yearlyFeeRate(one, points, [row("2026-05-01", "Fee", -100)], today)).toBe(0)
    expect(yearlyFeeRate(one, points, [], today)).toBeUndefined()
    // What moving the account here cost isn't a yearly fee, and nor is getting it back.
    expect(yearlyFeeRate(one, points, [row("2025-12-06", "Management fee", -24), row("2026-02-20", "Reimbursement: account transfer fee", 100)], today)).toBeCloseTo(0.0024, 10)
  })
  it("scales the fees of an account that isn't a year old (RI-74, UB-27)", () => {
    const fees = ["2026-06-30", "2026-07-31", "2026-08-31", "2026-09-30", "2026-10-30", "2026-11-30"].map((on) => row(on, "Management fee", -4))
    const rate = yearlyFeeRate(account("new", "MANAGED_NON_REGISTERED", 10_500), history("new", at("2026-06-05", 10_000, 10_000), at("2026-09-04", 10_300, 10_000), at("2026-12-04", 10_500, 10_000)), fees, today)
    expect(rate).toBeCloseTo((24 / (30_800 / 3)) * (365 / 183), 10)
  })
  it("doesn't take the months before its activity is known for months without fees", () => {
    const one = account("managed", "MANAGED_TFSA", 12_000), points = history("managed", at("2024-01-05", 6000, 6000), at("2026-06-05", 10_000, 9000), at("2026-12-04", 12_000, 9000))
    const fees = ["2026-07-31", "2026-08-31", "2026-09-30", "2026-10-30", "2026-11-30"].map((on) => row(on, "Management fee", -5))
    // Brought in from June 1: 187 days' fees, against what it was worth in them.
    expect(yearlyFeeRate(one, points, fees, today, d("2026-06-01"))).toBeCloseTo((25 / 11_000) * (365 / 187), 10)
    // Brought in from November 1, that's too short to tell, with a fee in it or without.
    expect([fees.slice(-1), [row("2026-11-20", "Interest", 1)]].map((rows) => yearlyFeeRate(one, points, rows, today, d("2026-11-01")))).toEqual([undefined, undefined])
    // From before the year, or for an account opened since, nothing is missing.
    expect(yearlyFeeRate(one, points, fees, today, d("2020-01-01"))).toBe(yearlyFeeRate(one, points, fees, today))
    // None yet in an account that's just open says nothing. A fee it did have is told.
    const isNew = history("managed", at("2026-11-13", 10_000, 10_000), at("2026-12-04", 10_000, 10_000))
    expect(yearlyFeeRate(one, isNew, [row("2026-11-13", "Deposit", 10_000)], today)).toBeUndefined()
    const young = history("managed", at("2026-10-02", 10_000, 10_000), at("2026-12-04", 10_000, 10_000))
    expect(yearlyFeeRate(one, young, fees.slice(-1), today, d("2026-06-01"))).toBe(yearlyFeeRate(one, young, fees.slice(-1), today))
  })
})

describe("what's held", () => {
  const holding = (accountID: string, symbol: string, value: number, more: Partial<Holding> = {}): Holding =>
    ({ accountID, securityID: `sec-${symbol}`, symbol, name: symbol, securityType: "EXCHANGE_TRADED_FUND", quantity: 1, value: $(value), currency: "CAD", ...more })
  it("is one row for a security, with a gain only when all that was paid is known (RI-77)", () => {
    const link = linkOf(three.accounts, {
      holdings: [holding("rrsp", "VEQT", 15_000, { quantity: 500, bookValue: $(12_000) }), holding("rrsp", "XBB", 1500, { quantity: 50 }), holding("tfsa", "VEQT", 9000, { quantity: 300, bookValue: $(8100) }), holding("tfsa", "XBB", 1000, { quantity: 35, bookValue: $(980) })]
    })
    const { cash, each, mix, total } = holdingsOf(link)
    expect(each.map((h) => [h.symbol, h.quantity, h.value, h.gain, h.accounts])).toEqual([["VEQT", 800, $(24_000), $(3900), ["rrsp", "tfsa"]], ["XBB", 85, $(2500), undefined, ["rrsp", "tfsa"]]])
    expect([cash, total]).toEqual([$(6500 + 2600 + 5100), $(40_700)])
    expect(mix).toEqual([{ kind: "Funds (ETFs)", value: $(26_500) }, { kind: "Cash and savings", value: $(14_200) }])
  })
  it("shows a managed portfolio whole", () => {
    const { cash, managed, mix } = holdingsOf(linkOf([account("m", "MANAGED_TFSA", 5000), account("h", "HISA_TFSA", 200), account("s", "SELF_DIRECTED_TFSA", 100), account("p", "PORTFOLIO_LINE_OF_CREDIT", -50)]))
    expect([managed.map((a) => a.id), cash]).toEqual([["m"], $(300)])
    expect(mix.map((m) => m.kind)).toEqual(["Managed portfolios", "Cash and savings"])
  })
  it("counts a group plan with nothing listed as invested, not as cash (#476)", () => {
    const own = [account("group-1", "GROUP_RRSP", 5000), account("cash", "CASH", 200), account("s", "SELF_DIRECTED_TFSA", 100)]
    const { cash, group, mix, total } = holdingsOf(linkOf(own))
    expect([group.map((a) => a.id), cash, total]).toEqual([["group-1"], $(300), $(5300)])
    expect(mix.map((m) => [m.kind, m.value])).toEqual([["Group plans", $(5000)], ["Cash and savings", $(300)]])
    // Once its holdings are listed they're told one by one, and what they don't account for is cash.
    const listed = holdingsOf(linkOf(own, { holdings: [holding("group-1", "FUND", 4900)] }))
    expect([listed.group, listed.cash, listed.total]).toEqual([[], $(400), $(5300)])
    // A managed one is told as that, once.
    expect(holdingsOf(linkOf([account("group-2", "MANAGED_GROUP_RRSP", 5000)]))).toMatchObject({ managed: [{ id: "group-2" }], group: [], cash: 0, total: $(5000) })
  })
  const place = (...held: ReadonlyArray<Holding>) => inOnePlace({ each: holdingsOf(linkOf([], { holdings: held })).each, total: $(10_000) }).map(inOnePlaceSays)
  const stock = (symbol: string, value: number, more: Partial<Holding> = {}) => holding("a", symbol, value, { securityType: "EQUITY", ...more })
  it("says when one thing is more than its share, not when it's just that (RI-79, UB-28)", () => {
    expect([place(stock("NWL", 2500)), place(stock("NWL", 2500.01)), place(stock("NWL", 6200))]).toEqual([[], ["25.0% of the total here is in one holding: NWL."], ["62.0% of the total here is in one holding: NWL."]])
    expect([place(stock("A", 2500), stock("B", 2500)), place(stock("A", 2500), stock("B", 2500), stock("C", 0.01))]).toEqual([[], ["50.0% of the total here is in stocks."]])
    expect([place(holding("a", "USD", 5000, { currency: "USD" })), place(holding("a", "VTI", 5000.01, { currency: "USD" }))]).toEqual([[], ["50.0% of the total here is priced in US dollars."]])
    expect(place(stock("A", 6000, { securityType: "" }), stock("B", 1000, { securityType: "" }))).toEqual(["70.0% of the total here is in holdings of other kinds.", "60.0% of the total here is in one holding: A."])
  })
  it("counts no fund as one thing (RI-80)", () => expect(place(holding("a", "VEQT", 9000), holding("a", "VAB", 500, { securityType: "BOND_ETF" }))).toEqual([]))
})

describe("what went in", () => {
  it("counts from the last week by a day, or from nothing for an account that began later", () => {
    expect(goneInSince(rrsp.points, d("2025-12-05"))).toBe($(2000))
    expect(goneInSince(rrsp.points, d("2025-12-20"))).toBe($(2000))
    expect([goneInSince(cash.points, d("2025-01-01")), goneInSince([], today)]).toEqual([$(5000), undefined])
  })
})

describe("what it costs", () => {
  const fund = (accountID: string, symbol: string, value: number, more: Partial<Holding> = {}): Holding => ({ accountID, securityID: symbol, symbol, name: symbol, securityType: "EXCHANGE_TRADED_FUND", quantity: 1, value: $(value), currency: "CAD", ...more })
  const typed = (of: "security" | "account", id: string, rate: number) => ({ of, id, rate, on: today })
  const costs = (link: WealthsimpleLink, all: ReadonlyArray<ReturnType<typeof typed>>, charged: Readonly<Record<string, number>> = {}) => costsOf(link, holdingsOf(link), all, (a) => charged[a.id])
  it("adds what the funds take to what's charged, for the whole account", () => {
    const link = linkOf([account("own", "SELF_DIRECTED_RRSP", 10_000), account("m", "MANAGED_TFSA", 20_000)], { holdings: [fund("own", "A", 6000), fund("own", "B", 2000), fund("own", "S", 1000, { securityType: "EQUITY" })] })
    const c = costs(link, [typed("security", "A", 0.002), typed("security", "B", 0.001), typed("account", "m", 0.0018)], { own: 0, m: 0.005 })
    // $12 and $2 on $10,000, with the stock and the cash in it costing nothing.
    expect(c.each.map((x) => [x.account.id, x.yearly, x.isAtLeast])).toEqual([["m", $(136), false], ["own", $(14), false]])
    expect(c.each[1]!.rate).toBeCloseTo(0.0014, 10)
    expect([c.yearly, c.isAtLeast]).toEqual([$(150), false])
    expect(c.rate).toBeCloseTo(0.005, 10)
  })
  it("is at least so much while something isn't known, and never free", () => {
    const link = linkOf([account("own", "SELF_DIRECTED_RRSP", 10_000), account("m", "MANAGED_TFSA", 20_000)], { holdings: [fund("own", "A", 6000), fund("own", "B", 2000)] })
    const c = costs(link, [typed("security", "A", 0.002), typed("account", "m", 0.0018)], { own: 0 })
    expect(c.each.map((x) => [x.account.id, x.yearly, x.isAtLeast, x.untyped.map((u) => u.id)])).toEqual([["m", $(36), true, []], ["own", $(12), true, ["B"]]])
    expect([c.yearly, c.isAtLeast]).toEqual([$(48), true])
    // A fund that's typed as costing nothing is known.
    expect(costs(linkOf([account("own", "SELF_DIRECTED_RRSP", 10_000)], { holdings: [fund("own", "A", 6000)] }), [typed("security", "A", 0)], { own: 0 })).toMatchObject({ yearly: 0, isAtLeast: false })
  })
  it("doesn't take an account for free whose holdings haven't come in", () => {
    const own = [account("own", "SELF_DIRECTED_RRSP", 80_000), account("m", "MANAGED_TFSA", 20_000), account("cash", "CASH", 5000)], free = { own: 0, m: 0.005, cash: 0 }, all = [typed("account", "m", 0.002)]
    expect(costs(linkOf(own), all, free)).toMatchObject({ yearly: $(140), isAtLeast: true, each: [{ account: { id: "own" }, isUnread: true }, { account: { id: "m" }, isAtLeast: false }] })
    // Nor one that's new since they were last read. Read with the last sync, it has only cash.
    const held = { holdings: [], holdingsAsOf: 100 as Moment }
    expect([costs(linkOf(own, { ...held, lastSync: 200 as Moment }), all, free), costs(linkOf(own, { ...held, lastSync: 100 as Moment }), all, free)].map((c) => [c.each.length, c.isAtLeast])).toEqual([[2, true], [1, false]])
  })
  it("takes a group plan's cost for all of it, and leaves out what costs nothing or isn't counted", () => {
    const link = linkOf([
      account("group-1", "GROUP_RRSP", 10_000), account("cash", "CASH", 5000), account("tiny", "MANAGED_TFSA", 99), account("usd", "MANAGED_RRSP", 5000, 1, { currency: "USD" }), account("card", "CREDIT_CARD", 200), account("stocks", "SELF_DIRECTED_TFSA", 5000)
    ], { holdings: [fund("stocks", "S", 5000, { securityType: "EQUITY" })] })
    expect(costs(link, [], { cash: 0, stocks: 0 }).each.map((x) => [x.account.id, x.isAtLeast, x.yearly])).toEqual([["group-1", true, 0]])
    expect(costs(link, [typed("account", "group-1", 0.007)], { cash: 0, stocks: 0 }).each.map((x) => [x.isAllInOne, x.isAtLeast, x.yearly])).toEqual([[true, false, $(70)]])
    // One that's neither the person's own choice nor known to be free isn't taken for free.
    expect(costs(link, [], { cash: 0 }).each.map((x) => [x.account.id, x.made.length, x.isAtLeast])).toEqual([["group-1", 1, true], ["stocks", 0, true]])
    // The fee that was seen is in the plan's own figure.
    expect(costs(link, [typed("account", "group-1", 0.007)], { "group-1": 0.004 }).yearly).toBe($(70))
  })
})

describe("what it's made of", () => {
  const held = (accountID: string, symbol: string, value: number, more: Partial<Holding> = {}): Holding => ({ accountID, securityID: symbol, symbol, name: symbol, securityType: "EXCHANGE_TRADED_FUND", quantity: 1, value: $(value), currency: "CAD", ...more })
  const typed = (of: "security" | "account", id: string, stocks: number, bonds: number): TypedSplit => ({ of, id, stocks, bonds, on: today })
  const made = (link: WealthsimpleLink, ...splits: ReadonlyArray<TypedSplit>) => madeOf(link, holdingsOf(link), splits)
  it("looks inside the funds: by what an all-in-one aims for, and by what was typed", () => {
    const link = linkOf([account("own", "SELF_DIRECTED_RRSP", 10_000), account("m", "MANAGED_TFSA", 20_000), account("cash", "CASH", 5000)], {
      holdings: [held("own", "VBAL", 4000), held("own", "VEQT", 3000), held("own", "ZAG", 1000), held("own", "MPL", 1000, { securityType: "EQUITY" })]
    })
    const all = made(link, typed("account", "m", 0.6, 0.37), typed("security", "ZAG", 0, 1))
    expect(all.each.map((a) => a.account.id)).toEqual(["m", "own"])
    // $2,400 of VBAL, all of VEQT and the stock. $1,600 of VBAL and the bond fund. $1,000 isn't invested.
    expect(all.each[1]!.made).toEqual({ stocks: 640_000, bonds: 260_000, other: 100_000, unknown: 0 })
    expect([all.worth, sharesOf(all.made)!.stocks.toFixed(4), sharesOf(all.made)!.bonds.toFixed(4), sharesOf(all.made)!.other.toFixed(4)]).toEqual([$(30_000), "0.6133", "0.3333", "0.0533"])
    // What's typed comes before what a fund aims for.
    expect(made(link, typed("security", "VBAL", 1, 0)).each[1]!.made.stocks).toBe(800_000)
  })
  it("takes nothing for stocks or bonds that isn't known to be", () => {
    const link = linkOf([account("own", "SELF_DIRECTED_RRSP", 10_000), account("group-1", "GROUP_RRSP", 5000)], { holdings: [held("own", "VEQT", 6000), held("own", "ABC", 4000)] }), { each: [own, group], made: all } = made(link)
    expect([own!.untyped, own!.made.unknown, sharesOf(own!.made)!.stocks]).toEqual([[{ of: "security", id: "ABC" }], 400_000, 0.6])
    expect([group!.untyped, sharesOf(group!.made), all.unknown]).toEqual([[{ of: "account", id: "group-1" }], undefined, 900_000])
    // The same letters in another currency can be another fund, and one whose holdings haven't come in could be anything.
    expect(made(linkOf([account("own", "SELF_DIRECTED_RRSP", 100)], { holdings: [held("own", "VEQT", 100, { currency: "USD" })] })).made.unknown).toBe(10_000)
    expect(made(linkOf([account("own", "SELF_DIRECTED_RRSP", 100)])).each).toMatchObject([{ isUnread: true, made: { unknown: 10_000 } }])
  })
  it("doesn't take what came in since the holdings were read for cash", () => {
    const at = (worth: number, holdingsAsOf: number) => made(linkOf([account("own", "SELF_DIRECTED_RRSP", worth)], { holdings: [held("own", "VEQT", 6000)], lastSync: 200 as Moment, holdingsAsOf: holdingsAsOf as Moment })).each[0]!
    expect([at(11_000, 100).made, at(11_000, 100).isUnread, guidelineFor(at(11_000, 100), undefined)]).toEqual([{ stocks: 600_000, bonds: 0, other: 0, unknown: 500_000 }, true, undefined])
    // Worth less now: some was sold, or went down.
    expect([at(5000, 100).made, at(3000, 100).made]).toEqual([{ stocks: 400_000, bonds: 0, other: 0, unknown: 100_000 }, { stocks: 0, bonds: 0, other: 0, unknown: 300_000 }])
    expect([at(11_000, 200).made, at(6000, 100).made]).toEqual([{ stocks: 600_000, bonds: 0, other: 500_000, unknown: 0 }, { stocks: 600_000, bonds: 0, other: 0, unknown: 0 }])
  })
  it("knows an all-in-one fund whatever kind it came in as, and that crypto has no guideline", () => {
    const own = (...holdings: ReadonlyArray<Holding>) => made(linkOf([account("own", "SELF_DIRECTED_TFSA", 1000), account("tiny", "MANAGED_TFSA", 99)], { holdings }))
    expect(own(held("own", "VBAL", 1000, { securityType: "EQUITY" })).each.map((a) => a.made)).toEqual([{ stocks: 60_000, bonds: 40_000, other: 0, unknown: 0 }])
    const { each: [coin] } = own(held("own", "BTC", 500, { securityType: "CRYPTOCURRENCY" }), held("own", "VEQT", 500))
    expect([coin!.made.other, coin!.isUncharted, guidelineFor(coin!, undefined)]).toEqual([50_000, true, undefined])
  })
  it("has a guideline for what's known, after costs", () => {
    const of = (stocks: number, bonds: number, other = 0, unknown = 0) => ({ made: { stocks, bonds, other, unknown }, isUncharted: false })
    expect(guidelineFor(of(60, 40), { rate: 0.002, isAtLeast: false })!.rate).toBeCloseTo(0.6 * 0.064 + 0.4 * 0.032 - 0.002, 10)
    expect(guidelineFor(of(50, 30, 20), undefined)).toEqual({ rate: expect.closeTo(0.032 + 0.0096 + 0.0048, 10), isAtMost: false })
    expect(guidelineFor(of(100, 0), { rate: 0, isAtLeast: true })).toEqual({ rate: expect.closeTo(0.064, 10), isAtMost: true })
    expect([guidelineFor(of(60, 39, 0, 1), undefined), guidelineFor({ ...of(60, 40), isUncharted: true }, undefined), guidelineFor(of(0, 0), undefined)]).toEqual([undefined, undefined, undefined])
  })
})

describe("which account first", () => {
  it("holds no figures and tells nobody what to do (RI-81, UB-29)", () => {
    const words = JSON.stringify(whichAccountFirst)
    expect(words).not.toMatch(/[\d$%]|you should/i)
    expect(whichAccountFirst).toMatchSnapshot()
  })
})

describe("the household's investments", () => {
  const h = demo(), on = d("2026-12-09"), dayOf = (m: Moment): Day => Math.floor((m + 978_307_200) / 86_400) as Day
  const given = (more: Partial<WealthsimpleLink>, of: Household = h): Household => ({ ...of, investments: { ...of.investments, wealthsimple: { ...of.investments.wealthsimple!, ...more } } })
  it("says everything by the names the household uses, and the parts add up", () => {
    const r = investmentReport(h, on, dayOf)!
    expect(r.rows.map((x) => [x.name, x.note])).toEqual([["All accounts", undefined], ["RRSP", "RRSP: self-directed"], ["TFSA", "TFSA: managed"], ["Group RRSP", "Group RRSP"], ["Wealthsimple Cash", "Cash"]])
    expect(r.history.at(-1)!.value).toBe(r.whole!.value)
    // Its RRSP's holdings come to a cent more than it's worth, each being rounded.
    expect(r.holdings.total).toBe(r.whole!.value + 1)
    expect([Money.sum(r.holdings.mix.map((m) => m.value)), Money.sum([...r.holdings.each.map((x) => x.value), ...[...r.holdings.managed, ...r.holdings.group].map((m) => m.account.value!), r.holdings.cash])]).toEqual([r.holdings.total, r.holdings.total])
    expect(r.holdings.managed.map((m) => [m.name, m.funds, m.growth])).toEqual([["TFSA", ["VCN", "VEQT", "ZAG"], $(5893.73)]])
    expect([r.holdings.group.map((m) => [m.name, m.growth]), r.holdings.cash]).toEqual([[["Group RRSP", Money.subtract($(27_056.79), $(30_367))]], $(2542.49)])
    expect(r.rows.map((x) => x.fees && percent(x.fees, 2))).toEqual([undefined, 0, "0.48%", undefined, 0])
    expect([r.whole!.thisYear!.gain, percent(r.whole!.thisYear!.rate!)].join()).toMatch(/^5642\d\d,5\.1%$/)
    expect(investmentReport({ ...h, investments: { links: [] } }, on, dayOf)).toBeUndefined()
  })
  it("counts an account at what it was last worth when a sync doesn't say, and names one that nobody knows", () => {
    const { wealthsimple } = h.investments, of = (more: (a: HeldAccount) => HeldAccount) => ({ accounts: wealthsimple!.accounts.map((a) => (a.type.includes("SELF_DIRECTED_RRSP") ? more(a) : a)) })
    const silent = (a: HeldAccount): HeldAccount => { const { value: _, ...rest } = a; return rest }, id = wealthsimple!.accounts.find((a) => a.type.includes("SELF_DIRECTED_RRSP"))!.id
    const r = investmentReport(given(of(silent)), on, dayOf)!, before = investmentReport(h, on, dayOf)!
    expect([r.whole!.value, r.untold]).toEqual([r.history.at(-1)!.value, []])
    expect(r.rows.find((x) => x.id === id)!.note).toMatch(/^RRSP: self-directed, worth as of \w+ \d+, 2026$/)
    const none = investmentReport(given({ ...of(silent), history: wealthsimple!.history!.filter((x) => x.accountID !== id) }), on, dayOf)!
    expect([none.untold, none.withoutHistory, none.whole!.value]).toEqual([["RRSP"], [], Money.subtract(before.whole!.value, wealthsimple!.accounts.find((a) => a.id === id)!.value!)])
  })
  it("has no returns for the whole while one account has no history", () => {
    const { wealthsimple } = h.investments, [first, ...others] = wealthsimple!.history!, r = investmentReport(given({ history: others }), on, dayOf)!
    expect([r.whole!.thisYear, r.whole!.lastYear, r.withoutHistory.length]).toEqual([undefined, undefined, 1])
    expect(r.rows.find((x) => x.id === first!.accountID)!.performance.value).toBeGreaterThan(0)
    expect(r.history.length).toBeGreaterThan(1)
  })
  it("still tells what accounts did once all of them are gone", () => {
    const r = investmentReport(given({ accounts: [] }), on, dayOf)!
    expect([r.whole!.value, r.whole!.growth! > 0, r.rows.map((x) => x.name)]).toEqual([0, true, ["All accounts"]])
    expect(investmentReport(given({ accounts: [], history: [] }), on, dayOf)).toBeUndefined()
  })
  it("leaves out an account worth less than $100, but counts it", () => {
    const small = given({ accounts: [...h.investments.wealthsimple!.accounts, account("tiny", "CASH", 99.99, 90)] }), r = investmentReport(small, on, dayOf)!
    expect(r.rows).toHaveLength(5)
    expect(r.whole!.value).toBe(investmentReport(h, on, dayOf)!.whole!.value + 9999)
  })
  it("counts only what a sync brought in", () => {
    const income = investmentIncome(h, 2026)
    expect(income.allInterest + income.allDividends).toBeGreaterThan(0)
    const typed = { ...h, ledger: { ...h.ledger, entries: h.ledger.entries.map((e) => ({ ...e, postings: "postings" in e ? e.postings.map((p) => { if (p.to !== "account" || !p.bank) return p; const { bank: _, ...own } = p; return own }) : [] })) } } as Household
    expect(investmentIncome(typed, 2026).allInterest).toBe(0)
    const { holdings, rows } = investmentReport(typed, on, dayOf)!
    expect([rows.map((x) => x.fees), holdings.managed.map((m) => m.funds)]).toEqual([[undefined, 0, undefined, undefined, 0], [[]]])
    expect(incomeYears(h, on)).toEqual([2025, 2026])
    // An account that nothing links is somebody's own business.
    expect(investmentIncome({ ...h, investments: { ...h.investments, links: [] } }, 2026).allInterest).toBe(0)
    expect(incomeYears(given({ importFrom: d("2027-02-01") }), on)).toEqual([2026])
    expect([incomeYears(given({ importFrom: d("2023-05-01") }), on), incomeYears(given({ importFrom: d("2026-05-01") }), on)]).toEqual([[2023, 2025, 2026], [2026]])
  })
  it("keeps the cost of a fund or an account in the file, and forgets it", () => {
    const before = investmentReport(h, on, dayOf)!, names = before.costs.toType.map((t) => t.name)
    expect(names).toEqual(["XEQT", "VFV", "ZAG", "CASH", "TFSA", "Group RRSP"])
    expect(before.costs.each.map((c) => [c.name, c.isAtLeast, c.without])).toEqual([["RRSP", true, ["XEQT", "VFV", "ZAG", "CASH"]], ["TFSA", true, ["TFSA"]], ["Group RRSP", true, ["Group RRSP"]]])
    const all = before.costs.toType.reduce((so: Household, t, i) => Result.getOrThrow(change(so, Result.getOrThrow(setCost(so, t, (i + 1) / 1000, on)).command)), h)
    const back = Result.getOrThrow(read(writeHousehold(all))).household, after = investmentReport(back, on, dayOf)!
    expect(after.costs.toType.map((t) => t.typed)).toEqual(before.costs.toType.map(({ id, of }, i) => ({ of, id, rate: (i + 1) / 1000, on })))
    expect([after.costs.isAtLeast, after.costs.each.flatMap((c) => c.without)]).toEqual([false, []])
    // One typed again takes the place of the first.
    const [first] = after.costs.toType, again = Result.getOrThrow(change(back, Result.getOrThrow(setCost(back, first!, 0.0019, on)).command))
    expect(again.investments.costs).toHaveLength(6)
    const none = before.costs.toType.reduce((so: Household, t) => Result.getOrThrow(change(so, Result.getOrThrow(setCost(so, t, undefined, on)).command)), again)
    expect(none.investments).toEqual(h.investments)
    expect([-0.001, 0.1001, NaN].map((rate) => Result.isFailure(setCost(h, first!, rate, on)))).toEqual([true, true, true])
  })
  it("keeps how much is in stocks and in bonds in the file, and forgets it", () => {
    const before = investmentReport(h, on, dayOf)!, splitOf = (name: string) => before.madeOf.toType.find((t) => t.name === name)!
    expect(before.madeOf.toType.map((t) => [t.name, t.aim?.stocks])).toEqual([["XEQT", 1], ["VFV", undefined], ["ZAG", undefined], ["CASH", undefined], ["TFSA", undefined], ["Group RRSP", undefined]])
    expect(before.madeOf.each.map((a) => [a.name, a.without, a.guideline])).toEqual([["RRSP", ["VFV", "ZAG", "CASH"], undefined], ["TFSA", ["TFSA"], undefined], ["Group RRSP", ["Group RRSP"], undefined]])
    const set = (so: Household, name: string, split: { readonly stocks: number; readonly bonds: number } | undefined) => Result.getOrThrow(change(so, Result.getOrThrow(setSplit(so, splitOf(name), split, on)).command))
    const all = ([["VFV", 1, 0], ["ZAG", 0, 1], ["CASH", 0, 0], ["TFSA", 0.6, 0.371], ["Group RRSP", 0.75, 0.25]] as const).reduce((so, [name, stocks, bonds]) => set(so, name, { stocks, bonds }), h)
    const back = Result.getOrThrow(read(writeHousehold(all))).household, after = investmentReport(back, on, dayOf)!
    expect(after.madeOf.each.map((a) => [a.name, percent(sharesOf(a.made)!.stocks), percent(a.guideline!.rate), a.guideline!.isAtMost])).toEqual([["RRSP", "82.0%", "5.8%", true], ["TFSA", "60.0%", "4.6%", true], ["Group RRSP", "75.0%", "5.6%", true]])
    expect(percent(sharesOf(after.madeOf.made)!.stocks)).toBe("71.9%")
    expect(nextToPlan(back, after, planView(back, on, "expected")!, on).map((r) => r.guideline)).toEqual(after.madeOf.each.map((a) => a.guideline))
    expect(["VFV", "ZAG", "CASH", "TFSA", "Group RRSP"].reduce((so, name) => set(so, name, undefined), back).investments).toEqual(h.investments)
    expect([[0.7, 0.4], [-0.1, 0.5], [NaN, 0]].map(([stocks, bonds]) => Result.isFailure(setSplit(h, splitOf("VFV"), { stocks: stocks!, bonds: bonds! }, on)))).toEqual([true, true, true])
  }, 60_000)
  it("puts each account next to what the plan counts on", () => {
    const view = planView(h, on, "expected")!, report = investmentReport(h, on, dayOf)!
    expect(nextToPlan(h, report, view, on).map((r) => [r.name, r.wentIn, r.countsOn, r.rate])).toEqual([["RRSP", 0, 0, 0.06], ["TFSA", $(6500), $(6000), 0.055], ["Group RRSP", $(7886.84), $(7774.08), 0.055]])
    expect(planLasts(view, planView(h, on, "conservative"), planOf(h)!)).toMatch(/^Your money lasts past 92 with expected returns\. With conservative ones, it runs out at \d+\.$/)
    // One that nothing here is linked to isn't one the plan knows.
    const unlinked = { ...h, investments: { ...h.investments, links: [] } }, plan = planOf(h)!
    expect(nextToPlan(unlinked, report, view, on)).toEqual([])
    expect([hasNextToPlan(h, report, plan), hasNextToPlan(unlinked, report, plan), hasNextToPlan(h, report, { ...plan, accounts: [] })]).toEqual([true, false, false])
    // A history that stopped, or never came, doesn't say what went in lately.
    expect([nextToPlan(h, report, view, d("2027-06-01")), nextToPlan(given({ history: [] }), report, view, on)].map((rows) => rows.map((r) => r.wentIn))).toEqual([[undefined, undefined, undefined], [undefined, undefined, undefined]])
  }, 60_000)
  it("tells what a plan takes out once work has stopped, and the growth it goes by", () => {
    const rrsp = h.ledger.accounts.find((a) => a.name === "RRSP")!, tfsa = h.ledger.accounts.find((a) => a.name === "TFSA")!
    const { rates: _, ...bare } = tfsa, one = { ...h, ledger: { ...h.ledger, accounts: h.ledger.accounts.map((a) => (a.id === rrsp.id ? { ...a, rates: { expected: -0.02 } } : a.id === tfsa.id ? bare : a)) } } as Household
    const rates = planView(one, on, "expected")!.yearAhead
    expect([rates.find((y) => y.account === rrsp.id)!.rate, rates.find((y) => y.account === tfsa.id)!.rate]).toEqual([0, undefined])
    expect(planView(h, d("2060-06-01"), "expected")!.yearAhead.find((y) => y.account === rrsp.id)!.goesIn).toBeLessThan(0)
    const low = planView(h, on, "conservative")!
    expect(planLasts(low, undefined, planOf(h)!)).toMatch(/^Your money runs out at \d+ with conservative returns\.$/)
  }, 60_000)
  it("tells the room that's left (RI-76)", () => {
    const { payroll: _, ...without } = h
    const figures = { year: 2026, rrspContributions: $(1500), interest: Money.zero, dividends: Money.zero, tfsaContributions: $(3500), tfsaWithdrawals: $(500) }
    const one = given({ tax: [figures], tfsaRoom: $(7000), tfsaRoomYear: 2026 }, { ...without, payroll: { main: { ...h.payroll.main!, statements: [], rrspRate: 0, employerRRSPRate: 0, gross: Money.zero, rrspRoom: $(18_450), rrspRoomYear: 2026 } } } as Household)
    const r = contributionRoom(one, 2026), unknown = { ...one, payroll: { main: { ...one.payroll.main!, rrspRoom: Money.zero } } } as Household
    expect(contributionRoom(unknown, 2026).rrsp).toMatchObject({ room: undefined, left: undefined })
    expect([r.rrsp.left, r.tfsa.left, r.takenOut]).toEqual([$(16_950), $(3500), $(500)])
    // With pays, what comes off them counts as well.
    const paying = contributionRoom(given({ tax: [figures] }), 2026).rrsp
    expect(paying.used).toBe(yearsTax(given({ tax: [figures] }), 2026)!.rrsp)
    expect(paying.used).toBeGreaterThan($(1500))
    // What was typed for a year without any isn't known to have gone in.
    const { ruleID: _rule, ...unpaid } = one.payroll.main!, typed: Household = { ...one, payroll: { main: { ...unpaid, extraRRSP: $(2000) } } }
    expect(contributionRoom(typed, 2026).rrsp.used).toBe($(1500))
    expect(contributionRoom(given({ tax: [], tfsaRoom: $(7000), tfsaRoomYear: 2025 }), 2026).tfsa).toEqual({ room: undefined, used: 0, left: undefined })
  })
  it("counts what's at Wealthsimple in the year's tax and the room it takes", () => {
    const none = given({ tax: [] }), some = given({ tax: [{ year: 2026, rrspContributions: $(1000), interest: $(300), dividends: $(200) }] }), before = yearsTax(none, 2026)!, after = yearsTax(some, 2026)!
    expect([after.rrsp - before.rrsp, after.otherIncome - before.otherIncome, after.taxable - before.taxable]).toEqual([$(1000), $(500), $(-500)])
    expect(rrspUsed(some, 2026) - rrspUsed(none, 2026)).toBe($(1000))
  })
  it("says nothing of accounts that aren't in Canadian dollars, or are owed", () => {
    const r = investmentReport(given({ accounts: [account("card", "CREDIT_CARD", -450), account("usd", "MANAGED_NON_REGISTERED", 5000, 4000, { currency: "USD" })], history: [], holdings: [] }), on, dayOf)!
    expect([r.whole, r.rows, r.history, r.holdings.managed, r.holdings.total]).toEqual([undefined, [], [], [], 0])
  })
  it("keeps the TFSA room with its year, and forgets it", () => {
    const set = Result.getOrThrow(setTfsaRoom(h, 2027, $(7000))), after = Result.getOrThrow(change(h, set.command))
    expect([contributionRoom(after, 2027).tfsa.room, contributionRoom(after, 2026).tfsa.room]).toEqual([$(7000), undefined])
    expect(contributionRoom(Result.getOrThrow(change(after, Result.getOrThrow(setTfsaRoom(after, 2027, undefined)).command)), 2027).tfsa.room).toBeUndefined()
    expect([Result.isFailure(setTfsaRoom({ ...h, investments: { links: [] } }, 2026, $(1))), Result.isFailure(setTfsaRoom(h, 2026, $(-1)))]).toEqual([true, true])
  })
  it("reads small figures plainly", () => {
    expect([percent(0.15), percent(-0.0431), percent(-0.0001), percent(0.0047, 2)]).toEqual(["15.0%", "−4.3%", "0.0%", "0.47%"])
    const ago = (seconds: number) => howLongAgo(1000 as Moment, (1000 + seconds) as Moment)
    expect([ago(5), ago(61), ago(7300), ago(90_000), ago(-5)]).toEqual(["just now", "1 minute ago", "2 hours ago", "1 day ago", "just now"])
  })
})
