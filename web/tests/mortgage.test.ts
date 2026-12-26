import * as fc from "fast-check"
import { describe, expect, it } from "vitest"
import { balanceAt, itemsFor } from "../src/contexts/forecast/index.ts"
import { type Entry, register } from "../src/contexts/ledger/index.ts"
import { dailyRate, type Mortgage, owedOn, payoffSchedule, type RegularPaymentMade, splitter } from "../src/contexts/mortgage/index.ts"
import { Days, Money } from "../src/shared-kernel/index.ts"
import {
  $, account, alberta, d, days, extra, forecastOf, ledger, monthly, mortgageOf, on, paymentTerms, row, settling, twiceMonthly
} from "./support/build.ts"

/* The worked figures of chapter 06: $200,000 owed after 1 January 2027 at 5% fixed, $1,500 on the 1st, $200 of it tax. */

const chequing = account("Chequing", 20_000, "2027-01-05")
const home = account("Mortgage", -200_000, "2027-01-01", { kind: "mortgage" })
const terms = (more: Partial<Mortgage> = {}) => mortgageOf(home, chequing, more)
const small = () => terms({ balance: $(5000), payments: [paymentTerms("2025-01-01", 1000, 100)] })
const run = (m: Mortgage, options = {}) => payoffSchedule(m, alberta, options)
const at = (m: Mortgage, day: string, kind = "regular") => run(m).rows.find((r) => r.day === d(day) && r.kind === kind)!
const split = (m: Mortgage, payment: { nominal: string; amount?: number } & Omit<RegularPaymentMade, "nominal" | "amount">, entries: ReadonlyArray<Entry> = []) =>
  splitter(m, register(ledger([chequing, home], entries)), alberta)({ ...payment, nominal: d(payment.nominal), amount: $(payment.amount ?? 1500) })
const paid = (m: Mortgage, nominal: string, day = nominal, dollars = 1500) =>
  row(chequing, -dollars, day, { item: m.paymentRuleID, nominal: d(nominal) }, home)
const ofMortgage = (m: Mortgage, months: number) =>
  forecastOf({ today: "2027-01-05", months, accounts: [chequing, home], mortgage: m }).items
    .filter((i) => i.source.kind === "mortgagePayment" || i.source.kind === "mortgageExtra")

describe("the mortgage's schedule", () => {
  it("PT-53: each payment is interest for its days, tax, and principal", () => {
    expect(run(terms()).rows.slice(0, 12).map((r) => r.interest))
      .toEqual([83_893, 75_600, 83_471, 80_590, 83_069, 80_199, 82_663, 82_465, 79_611, 82_054, 79_212, 81_640])
    expect(at(terms(), "2027-02-01")).toMatchObject({ payment: $(1500), tax: $(200), principal: $(461.07), balance: $(199_538.93) })
    expect(at(terms(), "2028-01-01").balance).toBe($(194_144.67))
  })
  it("PT-54: the last payment is only what's left, and then only the property tax goes on", () => {
    expect(run(small())).toMatchObject({ payoffDay: d("2027-07-01"), totalInterest: $(68.12) })
    const items = ofMortgage(small(), 8)
    expect(items.map((i) => [i.name, i.amount])).toEqual([
      ...Array(5).fill(["Mortgage payment", $(-1000)]), ["Mortgage payment", $(-668.12)],
      ["Property tax", $(-100)], ["Property tax", $(-100)]
    ])
    expect(items[5]).toMatchObject({ detail: "Final payment, includes property tax", split: { interest: $(2.3), principal: $(565.82), tax: $(100) } })
    expect(items[6]).toMatchObject({ detail: "Mortgage paid off" })
    expect(items[6]?.to).toBeUndefined()
  })
  it("one with nothing owed already takes only its property tax", () => {
    expect(ofMortgage(terms({ balance: Money.zero }), 2).map((i) => i.name)).toEqual(["Property tax", "Property tax"])
  })
  it("PT-55: an extra payment lowers the interest from its day", () => {
    const m = terms({ extras: [extra("Bonus", 10_000, on("2027-03-15"))] })
    expect(at(m, "2027-03-15", "extra")).toMatchObject({ principal: $(10_000), interest: 0, balance: $(188_994.93) })
    expect(at(m, "2027-04-01")).toMatchObject({ interest: $(811.71), balance: $(188_506.64) })
  })
  it.each([["2027-06-01", 199_066.23, 4066.23], ["2027-03-15", 199_371.9, 1971.9]])(
    "PT-56: paying it all off on %s takes the interest since the last payment too", (day, takes, interest) => {
      const m = terms({ extras: [extra("Pay off", 250_000, on(day))] })
      expect(run(m)).toMatchObject({ payoffDay: d(day), totalInterest: $(interest) })
      expect(Money.sum(run(m).rows.filter((r) => r.day === d(day)).map((r) => r.payment))).toBe($(takes))
      expect(Money.sum(ofMortgage(m, 6).filter((i) => i.day === d(day)).map((i) => i.amount))).toBe($(-takes))
    })
  it("PT-57: an extra that covers what's owed but not all the interest pays the interest first", () => {
    const m = terms({ balance: $(228.87), extras: [extra("Last", 229, on("2027-01-20"))] })
    const owed = { ...m, balanceInterest: { owed: 0, balance: m.balance, day: m.balanceDate } }
    const [last] = run(owed).rows
    expect(last).toMatchObject({ interest: $(0.59), principal: $(228.41), balance: $(0.46) })
  })
  it("PT-58, PT-61: everything paid is what was owed, the interest and the tax; extras end it sooner for less", () =>
    fc.assert(fc.property(
      fc.integer({ min: 100, max: 40_000_000 }), fc.integer({ min: 200_000, max: 400_000 }), fc.integer({ min: 0, max: 20_000 }),
      fc.constantFrom("semiAnnual" as const, "monthly" as const, "daily" as const), fc.integer({ min: 100, max: 5000 }),
      (balance, amount, tax, compounding, more) => {
        const m = terms({
          balance: Money.cents(balance), compounding,
          payments: [paymentTerms("2025-01-01", amount / 100, tax / 100)], extras: [extra("More", more, monthly(15))]
        })
        const both = [run(m), run(m, { extras: false })] as const
        for (const s of both) {
          expect(Money.sum(s.rows.map((r) => r.payment)))
            .toBe(balance + s.totalInterest + Money.sum(s.rows.map((r) => r.tax)) - s.rows.at(-1)!.balance)
        }
        const [sooner, later] = both
        expect((sooner.payoffDay ?? Infinity) <= (later.payoffDay ?? Infinity)).toBe(true)
        expect(sooner.totalInterest <= later.totalInterest).toBe(true)
      }
    ), { numRuns: 60 }))
  it("two extra payments of one plan on the payoff day each take their own amount, and settle the interest", () => {
    const chequing = account("Chequing", 20_000, "2027-04-01"), home = account("Mortgage", -3000, "2027-04-01", { kind: "mortgage" })
    const m = mortgageOf(home, chequing, { extras: [extra("Lump", 2500, twiceMonthly(30, "last"))] })
    const f = forecastOf({ today: "2027-04-02", through: "2027-05-15", accounts: [chequing, home], mortgage: m })
    const extras = f.items.filter((i) => i.source.kind === "mortgageExtra")
    const paid = extras.reduce((n, i) => n - i.amount, 0)
    expect(extras).toHaveLength(2)
    expect(paid).toBe(run(m).rows.reduce((n, r) => n + r.payment, 0))
    expect(paid).toBeGreaterThan($(3000))
    // What each takes off the mortgage is its principal, so the lines add up to what was owed.
    expect(itemsFor(f, home.id).reduce((n, i) => n + i.amount, 0)).toBe($(3000))
    expect(balanceAt(f, home.id, d("2027-05-15"))).toBe(0)
  })
  it("PT-59: two payments moved onto the payoff day take what each has left to pay", () => {
    // Sat 1 and Sun 2 May 2027 both go to Mon 3 May.
    const m = terms({
      balance: $(150), balanceDate: d("2027-04-20"), annualRate: 0, payments: [paymentTerms("2025-01-01", 100, 0)],
      paymentSchedule: { ...twiceMonthly(1, 2), shift: "after" }
    })
    const items = forecastOf({ today: "2027-04-20", months: 1, accounts: [chequing, home], mortgage: m }).items
    expect(items.map((i) => [Days.toIso(i.day), i.amount])).toEqual([["2027-05-03", $(-100)], ["2027-05-03", $(-50)]])
  })
  it("PT-60: a higher property tax changes only the tax", () => {
    const m = terms({ payments: [paymentTerms("2025-01-01", 1500, 200), paymentTerms("2027-07-01", 1550, 250)] })
    expect(split(m, { nominal: "2027-07-01", amount: 1550 })).toEqual({ interest: $(801.99), principal: $(498.01), tax: $(250) })
  })
  it("PT-66: started again from its own balance on any day, every later payment is the same", () => {
    const m = terms({ balance: $(9000), extras: [extra("Bonus", 700, days("2027-02-10", "2027-03-20", "2027-05-31")), extra("End", 9000, on("2027-08-14"))] })
    const all = run(m).rows
    for (let day = d("2027-01-02"); day < d("2027-08-14"); day = Days.addDays(day, 1)) {
      const { balance, interest } = owedOn(m, day, alberta)
      const again = run({ ...m, balance, balanceDate: day, balanceInterest: { owed: interest, balance, day } }).rows
      expect(again.map((r) => r.payment)).toEqual(all.filter((r) => r.day > day).map((r) => r.payment))
    }
  })
  it("PT-62: a balance held on an extra payment's day still owes the interest since the regular one", () => {
    const m = terms({
      balance: $(305_000), balanceDate: d("2026-12-18"), extras: [extra("Lump sum", 2500, { ...on("2026-12-20"), shift: "before" })]
    })
    // 17 days on what was owed before the extra, 14 on what's owed after it.
    const interest = dailyRate(m) * (307_500_00 * 17 + 305_000_00 * 14)
    expect(run(m).rows.slice(0, 1)).toMatchObject([{ day: d("2027-01-01"), interest: Math.round(interest) }])
  })
})

describe("what a mortgage payment was made of", () => {
  const bank = (day: string, dollars: number, owed: number) => row(home, dollars, day, undefined, undefined, { bank: { balance: $(-owed) } })
  const asOf = (day: string, owed: number, more: Partial<Mortgage> = {}) => terms({ balance: $(owed), balanceDate: d(day), ...more })

  it("PT-67: the bank's own balances say what the interest was", () => {
    const m = asOf("2027-01-01", 155_200, { payments: [paymentTerms("2025-01-01", 1600, 250)] })
    expect(split(m, { nominal: "2027-01-01", amount: 1600 }, [bank("2026-12-01", 1600, 156_000), bank("2027-01-01", 1600, 155_200)]))
      .toEqual({ interest: $(550), principal: $(800), tax: $(250) })
  })
  it("PT-68: a gap in the statement isn't taken for one month's interest", () => {
    const m = asOf("2027-01-01", 155_200, { annualRate: 0.0425, payments: [paymentTerms("2025-01-01", 1600, 250)] })
    const s = split(m, { nominal: "2027-01-01", amount: 1600 }, [bank("2026-11-01", 1600, 156_800), bank("2027-01-01", 1600, 155_200)])!
    expect(Math.abs(s.interest - $(550))).toBeLessThan($(15))
  })
  it("PT-67: two dates that come to one Friday aren't given the bank's one figure for it", () => {
    const m = asOf("2026-12-11", 153_800, { paymentSchedule: { ...twiceMonthly(12, 13), shift: "before" } })
    const entries = [
      bank("2026-11-13", 1500, 156_000), bank("2026-12-11", 1500, 155_100), bank("2026-12-11", 1500, 153_800),
      paid(m, "2026-12-12", "2026-12-11"), paid(m, "2026-12-13", "2026-12-11")
    ]
    expect(["2026-12-12", "2026-12-13"].map((nominal) => split(m, { nominal }, entries)!.interest > $(300))).toEqual([true, false])
    // Nor are two that went through on one day because the first was late.
    const late = asOf("2026-12-15", 153_800, { paymentSchedule: twiceMonthly(1, 15) })
    const [first, second] = ["2026-12-01", "2026-12-15"].map((nominal) => split(late, { nominal, day: d("2026-12-15") }, [
      bank("2026-11-16", 1500, 156_000), bank("2026-12-15", 1500, 155_100), bank("2026-12-15", 1500, 153_800),
      paid(late, "2026-12-01", "2026-12-15"), paid(late, "2026-12-15")
    ])!.interest)
    expect(first! + second!).toBeGreaterThan($(300))
    // Nor one that went through late, the day before the next.
    const dayBefore = asOf("2026-12-15", 154_021, { paymentSchedule: twiceMonthly(1, 15) })
    expect(split(dayBefore, { nominal: "2026-12-01", day: d("2026-12-14") }, [
      bank("2026-11-16", 1500, 156_000), bank("2026-12-14", 1500, 155_300), bank("2026-12-15", 1500, 154_021),
      paid(dayBefore, "2026-12-01", "2026-12-14"), paid(dayBefore, "2026-12-15")
    ])!.interest).toBeGreaterThan($(400))
  })
  it("PT-69: worked back from the balance before it, from the schedule after it", () => {
    const m = terms()
    const entries = [paid(m, "2027-01-01"), paid(m, "2027-02-01")]
    expect(split(m, { nominal: "2027-01-01" }, entries)).toEqual({ interest: $(840.86), principal: $(459.14), tax: $(200) })
    expect(split(m, { nominal: "2027-02-01" }, entries)?.interest).toBe($(838.93))
  })
  it("PT-70: worked back from what an extra that paid it off took, not from its plan", () => {
    const off = extra("Pay off", 250_000, on("2027-06-01"))
    const m = asOf("2027-07-01", 0, { extras: [off] })
    const entries = ["02", "03", "04", "05", "06"].map((x) => paid(m, `2027-${x}-01`))
    const recorded = [...entries, row(chequing, -197_566.23, "2027-06-01", settling(off, "2027-06-01"), home)]
    expect(split(m, { nominal: "2027-05-01" }, recorded)?.interest).toBe($(805.9))
    // With nothing recorded that paid it off, nothing says what was owed.
    expect(split(m, { nominal: "2027-05-01" }, entries)).toBeUndefined()
  })
  it("PT-71: worked back from a regular payment that paid it off", () => {
    const m = { ...small(), balance: Money.zero, balanceDate: d("2027-09-01") }
    const entries = [...["02", "03", "04", "05", "06"].map((x) => paid(m, `2027-${x}-01`, undefined, 1000)), paid(m, "2027-07-01", undefined, 668.12)]
    expect(split(m, { nominal: "2027-05-01", amount: 1000 }, entries)?.interest).toBe($(9.54))
    expect(split(m, { nominal: "2027-05-01", amount: 1000 })).toBeUndefined()
  })

  /** What each payment's interest is when walked forward from what was owed, to compare working back with. */
  const forward = (m: Mortgage, from: string, owed: number, payments: ReadonlyArray<readonly [day: string, principalAndInterest: number]>) => {
    let last = d(from), left: number = $(owed)
    const interest = payments.map(([day, amount]) => {
      const i = left * dailyRate(m) * (d(day) - last)
      left += i - $(amount)
      last = d(day)
      return i
    })
    return { interest, left: Money.cents(Math.round(left)) }
  }

  it("PT-72: a payment counts on the day it went through, not the day it was due", () => {
    const off = extra("Pay off", 250_000, on("2027-06-01"))
    const went = [["2027-02-01", "2027-02-01"], ["2027-03-01", "2027-03-01"], ["2027-04-01", "2027-04-03"], ["2027-05-01", "2027-05-01"], ["2027-06-01", "2027-05-31"]] as const
    for (const asof of ["2027-07-01", "2027-05-31"]) {
      const m = asOf(asof, 0, { extras: [off] })
      const { interest, left } = forward(m, "2027-01-01", 200_000, went.map(([, day]) => [day, 1300]))
      const entries = [...went.map(([due, day]) => paid(m, due, day)), row(chequing, -left / 100, "2027-05-31", settling(off, "2027-06-01"), home)]
      went.forEach(([nominal, day], i) =>
        expect(Math.abs(split(m, { nominal, day: d(day) }, entries)!.interest - interest[i]!)).toBeLessThanOrEqual(1))
    }
  })
  it("PT-73: a deleted extra-payment plan's payments still went through", () => {
    const lump = extra("Lump sum", 10_000, on("2027-03-15")), off = extra("Pay off", 250_000, on("2027-06-01"))
    const m = asOf("2027-07-01", 0, { extras: [lump, off] })
    const due = ["2027-02-01", "2027-03-01", "2027-04-01", "2027-05-01"]
    const entries = [
      ...due.map((x) => paid(m, x)), row(chequing, -10_000, "2027-03-15", settling(lump, "2027-03-15"), home),
      row(chequing, -187_000, "2027-06-01", settling(off, "2027-06-01"), home)
    ]
    const splits = (extras: Mortgage["extras"]) => due.map((nominal) => split({ ...m, extras }, { nominal }, entries))
    const kept = splits([lump, off])
    expect(kept.every((s) => s && s.interest > 0 && s.interest + s.principal + s.tax === $(1500))).toBe(true)
    expect(splits([])).toEqual(kept)
    expect(splits([off])).toEqual(kept)
    // Nor does giving a plan another day take back what it already paid.
    expect(splits([{ ...lump, schedule: on("2027-09-15") }, off])).toEqual(kept)
  })
  it("PT-73: a monthly extra that's due on another day from now on is counted once for each month already paid", () => {
    const plan = extra("Monthly", 1000, monthly(15)), m = asOf("2027-05-10", 195_000, { extras: [{ ...plan, schedule: { ...plan.schedule, start: d("2027-02-01") } }] })
    const due = ["2027-02-01", "2027-03-01", "2027-04-01", "2027-05-01"]
    const entries = [...due.map((x) => paid(m, x)), ...["02", "03", "04"].map((x) => row(chequing, -1000, `2027-${x}-15`, settling(plan, `2027-${x}-15`), home))]
    const splits = (x: Mortgage) => due.map((nominal) => split(x, { nominal }, entries)?.interest)
    const moved = { ...m, extras: m.extras.map((p) => ({ ...p, schedule: { ...monthly(20), start: d("2027-02-01") } })) }
    expect(splits(m).every((i) => i! > 0)).toBe(true)
    expect(splits(moved)).toEqual(splits(m))
  })
  it("PT-73: of two extras due on one date, the one not recorded is still counted as planned", () => {
    const plan = extra("Twice", 1000, twiceMonthly(30, "last")), m = asOf("2027-05-10", 195_000, { extras: [plan] })
    const entries = [paid(m, "2027-04-01"), paid(m, "2027-05-01"), row(chequing, -1000, "2027-04-30", settling(plan, "2027-04-30"), home)]
    const both = [...entries, row(chequing, -1000, "2027-04-30", settling(plan, "2027-04-30"), home)]
    expect(split(m, { nominal: "2027-05-01" }, entries)).toEqual(split(m, { nominal: "2027-05-01" }, both))
  })
  it("PT-74, FC-41: two payments due on one date keep their turns by the order recorded", () => {
    const base = { paymentSchedule: twiceMonthly(30, "last"), balanceDate: d("2027-05-15") }
    // The first recorded went through after the second.
    const { interest, left } = forward(terms(), "2027-03-31", 200_000, [["2027-05-01", 1300], ["2027-05-03", 1300]])
    const m = terms({ ...base, balance: left })
    const entries = [paid(m, "2027-04-30", "2027-05-03"), paid(m, "2027-04-30", "2027-05-01")]
    expect(Math.abs(split(m, { nominal: "2027-04-30", turn: 2 }, entries)!.interest - interest[0]!)).toBeLessThanOrEqual(1)
    expect(Math.abs(split(m, { nominal: "2027-04-30", turn: 1 }, entries)!.interest - interest[1]!)).toBeLessThanOrEqual(1)
    // Still to come, the first has all the interest since the payment before.
    const ahead = run(terms({ paymentSchedule: twiceMonthly(30, "last") })).rows.filter((r) => r.nominal === d("2027-04-30"))
    expect(ahead.map((r) => r.interest > 0)).toEqual([true, false])
  })
  it("PT-75: tax is never more than what the payment took", () => {
    expect(split(terms(), { nominal: "2027-01-01", amount: 100 })).toEqual({ interest: 0, principal: 0, tax: $(100) })
  })
  it("DM-51: only a payment from the paying account counts its turns", () => {
    const savings = account("Savings", 5000, "2026-12-06", { kind: "savings" })
    const m = asOf("2026-12-01", 160_000, { payments: [paymentTerms("2025-01-01", 1600, 250)] })
    const elsewhere = row(savings, -1600, "2026-12-01", { item: m.paymentRuleID, nominal: d("2026-12-01") }, home)
    const s = (entries: ReadonlyArray<Entry>) => split(m, { nominal: "2026-12-01", amount: 1600 }, entries)
    expect(s([elsewhere, paid(m, "2026-12-01", undefined, 1600)])).toEqual(s([paid(m, "2026-12-01", undefined, 1600)]))
  })
})
