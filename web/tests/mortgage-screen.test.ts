import { Result } from "effect"
import { describe, expect, it } from "vitest"
import type { Dealing } from "../src/application/dealing.ts"
import { importFile } from "../src/application/import-file.ts"
import { addExtra, addPayment, editExtra, editPayment, editTerms, heldWords, nextExtras, paymentsOf, removeExtra, removePayment, setOwed, setOwedOn, setPrepaymentLimit } from "../src/application/mortgage/changing.ts"
import { balanceOverTime, extraNextYear, figures, headline, paidAhead, paidLately, payoffOf, rateRows, subtitleOf, yearsAndMonths } from "../src/application/mortgage/payoff.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { balancesOn, type Entry, findAccount, register, unsound } from "../src/contexts/ledger/index.ts"
import { dailyRate, heldBalance, interestOwedAtBalance, interestPerPayment, knownDay, type Mortgage, owedOn, payoffSchedule, uncoveredPayment, withBalance } from "../src/contexts/mortgage/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { Days, type EntryId, type Moment, Money, type PartId, type RowId } from "../src/shared-kernel/index.ts"
import { $, account, alberta, d, extra, mortgageOf, on, paymentTerms, row, settling, twiceMonthly } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* Changing the mortgage, and what its screen tells. The sample household owes $318,642.77 as of Dec 1, 2026 at 4.29%. */

let made = 0
const id = () => `ABCDEFAB-0000-4000-B000-${String(++made).padStart(12, "0")}`
const fresh = { now: 900_000_000 as Moment, id }, today = d("2026-12-10")
const does = (h: Household, dealt: Dealing): { readonly h: Household; readonly says: string } => {
  const { command, says } = Result.getOrThrow(dealt), after = Result.getOrThrow(change(h, command))
  expect(unsound(after.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(after))).household).toEqual(after)
  return { h: after, says }
}
const whyNot = (dealt: Dealing): string | undefined => (Result.isFailure(dealt) ? dealt.failure.message : undefined)
const of = (h: Household): Mortgage => h.mortgage!
const iso = Days.toIso
const accountOf = (h: Household) => findAccount(h.ledger, of(h).accountID)!
const owe = (h: Household, dollars: number, day: string) => does(does(h, setOwed(h, $(dollars), undefined, today, fresh)).h, setOwedOn(does(h, setOwed(h, $(dollars), undefined, today, fresh)).h, d(day), heldBalance(of(h)), today, fresh)).h
const withExtras = (h: Household, extras: Mortgage["extras"]): Household => ({ ...h, mortgage: { ...of(h), extras } })
/** A balance as a tool gives it, which isn't putting a day right. */
const given = (h: Household, dollars: number, day: string, on = today) =>
  change(h, { domain: "mortgage", command: { kind: "setBalance", owed: $(dollars), known: d(day), today: on, setAt: fresh.now, adjustment: id() as EntryId } })

describe("what's owed", () => {
  it("UB-16, PT-64: a balance that's typed is the account's too, on the same day", () => {
    const { h, says } = does(demo(), setOwed(demo(), $(309_000), undefined, today, fresh))
    expect([of(h).balance, iso(of(h).balanceDate), says]).toEqual([$(309_000), "2026-12-01", "The mortgage is $309,000.00 owed as of Dec 1, 2026."])
    expect(accountOf(h).known).toMatchObject({ amount: $(-309_000), day: d("2026-12-01") })
    expect(balancesOn(h.ledger, today).get(of(h).accountID)).toBe($(-309_000))
  })
  it("is held as of the last payment day, and keeps the day it was known", () => {
    const h = owe(demo(), 310_000, "2026-12-05")
    expect([iso(of(h).balanceDate), iso(of(h).balanceKnown!), iso(knownDay(of(h)))]).toEqual(["2026-12-01", "2026-12-05", "2026-12-05"])
    expect(heldWords(of(h).balanceDate)).toBe("Dated Dec 1, 2026, your last payment day. Your balance hasn't changed since then.")
    // Another amount alone corrects that day's.
    expect(iso(of(does(h, setOwed(h, $(309_500), undefined, today, fresh)).h).balanceKnown!)).toBe("2026-12-05")
    // Setting the same again leaves the account as it was told.
    expect(accountOf(does(h, setOwed(h, $(310_000), undefined, today, { ...fresh, now: 950_000_000 as Moment })).h).known.setAt).toBe(fresh.now)
  })
  it("PT-62: one known after an extra payment has that in it, and the next payment has the interest since the last regular one", () => {
    const later = d("2026-12-20"), h = Result.getOrThrow(given(demo(), 305_000, "2026-12-20", later)), m = of(h)
    expect(iso(m.balanceDate)).toBe("2026-12-18")
    const [first] = payoffSchedule(m, alberta).rows
    expect([iso(first!.day), first!.interest]).toEqual(["2027-01-01", Math.round(dailyRate(m) * (30_500_000 * 31 + 250_000 * 17))])
    const off = withExtras(demo(), of(demo()).extras.map((x) => ({ ...x, enabled: false })))
    expect(iso(of(Result.getOrThrow(given(off, 305_000, "2026-12-20", later))).balanceDate)).toBe("2026-12-01")
  })
  it("PT-63, UB-17: an older one isn't news, the same day's is a correction, and a person can put the day right", () => {
    const h = owe(demo(), 310_000, "2026-12-05"), older = given(h, 320_000, "2026-12-03")
    expect(Result.isFailure(older) && older.failure.message).toBe("There's a newer balance already, from Dec 5, 2026. Pick that day or a later one.")
    expect([given(h, 312_000, "2026-12-05"), given(h, 312_000, "2026-12-08")].map((r) => of(Result.getOrThrow(r)).balance)).toEqual([$(312_000), $(312_000)])
    expect(iso(knownDay(of(does(h, setOwedOn(h, d("2026-11-20"), undefined, today, fresh)).h)))).toBe("2026-11-20")
    expect(whyNot(setOwedOn(h, d("2026-12-11"), undefined, today, fresh))).toMatch(/^Pick today or an earlier day/)
  })
  it("keeps the day it was known when the extra payment it's held after is switched off or deleted", () => {
    const h = Result.getOrThrow(given(demo(), 305_000, "2026-12-20", d("2026-12-20"))), plan = of(h).extras.find((x) => x.enabled)!
    for (const after of [does(h, editExtra(h, plan, { enabled: false }, fresh)).h, does(h, removeExtra(h, plan, fresh)).h]) {
      expect([iso(of(after).balanceDate), iso(knownDay(of(after)))]).toEqual(["2026-12-18", "2026-12-20"])
      expect(Result.isFailure(given(after, 306_000, "2026-12-19", d("2026-12-20")))).toBe(true)
    }
  })
  it("changing the extra payments leaves the interest that had built up by the balance's day", () => {
    const h = Result.getOrThrow(given(demo(), 305_000, "2026-12-20", d("2026-12-20"))), plan = of(h).extras.find((x) => x.enabled)!, owed = interestOwedAtBalance(of(h), alberta)
    expect(owed).toBeGreaterThan(0)
    const off = does(h, editExtra(h, plan, { enabled: false }, fresh)).h
    for (const after of [off, does(h, removeExtra(h, plan, fresh)).h, does(off, editExtra(off, plan, { enabled: true }, fresh)).h, does(h, editExtra(h, plan, { amount: { kind: "fixed", amount: $(9000) } }, fresh)).h]) expect(interestOwedAtBalance(of(after), alberta)).toBe(owed)
  })
  it("UB-17: a bank's file from an earlier day leaves it, and one from a later day replaces it", () => {
    const m = of(demo()), linked = { ...owe(demo(), 310_000, "2026-12-05"), importing: { ...demo().importing, links: [{ account: m.accountID, importKey: "loan-1" }] } }
    const file = (day: string, owed: number) => {
      const text = `<OFX><LOANSTMTRS><CURDEF>CAD</CURDEF></LOANSTMTRS><STMTRS><BANKACCTFROM><ACCTID>loan-1</ACCTID></BANKACCTFROM><BANKTRANLIST><STMTTRN><TRNTYPE>OTHER<DTPOSTED>${day}<TRNAMT>-1.00<FITID>${day}<NAME>Interest</STMTTRN></BANKTRANLIST><LEDGERBAL><BALAMT>-${owed}.00<DTASOF>${day}</LEDGERBAL></STMTRS></OFX>`
      return Result.getOrThrow(change(linked, Result.getOrThrow(importFile(linked, { name: "loan.ofx", text }, today, fresh)).command))
    }
    expect(of(file("20261203", 320_000)).balance).toBe($(310_000))
    const after = file("20261208", 309_000)
    expect([of(after).balance, iso(knownDay(of(after))), accountOf(after).known.amount]).toEqual([$(309_000), "2026-12-08", $(-309_000)])
  })
  it("PT-65: the interest an extra payment settled is remembered from what was expected", () => {
    const home = account("Mortgage", -200_000, "2027-01-01", { kind: "mortgage" }), chequing = account("Chequing", 0, "2027-01-01")
    const m = mortgageOf(home, chequing, { extras: [extra("Most", 200_000, on("2027-01-10")), extra("Rest", 243.56, on("2027-01-20"))] })
    const now = withBalance(m, { balance: $(0.33), day: d("2027-01-20"), known: d("2027-01-25") }, alberta)
    expect(payoffSchedule(now, alberta).rows[0]).toMatchObject({ interest: 0, principal: $(0.33) })
    const { balanceInterest: _, ...without } = now
    expect(payoffSchedule(without, alberta).rows[0]!.interest).toBeGreaterThan(0)
  })
  it("PT-66: starting again from what's owed on any day comes to the same payments", () => {
    const m = of(demo()), all = payoffSchedule(m, alberta).rows
    for (let i = 0; i <= 400; i += 3) {
      const day = Days.addDays(m.balanceDate, i), again = payoffSchedule(withBalance(m, { balance: owedOn(m, day, alberta).balance, day }, alberta), alberta).rows
      expect(again.slice(0, 12).map((r) => [r.day, r.interest, r.balance]), iso(day)).toEqual(all.filter((r) => r.day > day).slice(0, 12).map((r) => [r.day, r.interest, r.balance]))
    }
  })
  it("typed before its day, compares with what was expected before either", () => {
    const h = demo(), since = heldBalance(of(h)), typed = does(h, setOwed(h, $(1), since, today, fresh)).h, back = does(typed, setOwed(typed, of(h).balance, since, today, fresh)).h
    expect(interestOwedAtBalance(of(back), alberta)).toBe(0)
    expect(of(back).balance).toBe(of(h).balance)
  })
})

describe("its terms, its payment and the extra ones", () => {
  it("say what each did, and refuse what can't be", () => {
    const h = demo(), edit = (details: Parameters<typeof editTerms>[1]) => editTerms(h, details, fresh)
    expect([
      { annualRate: 0.0399 }, { compounding: "monthly" as const }, { daysPerYear: 366 }, { originalAmount: $(400_000) }, { termName: " 3-year " }, { renewalDate: d("2031-06-01") }, { prepaymentLimitPerYear: undefined }, { prepaymentLimitPerYear: $(50_000) }
    ].map((x) => does(h, edit(x)).says)).toEqual([
      "The mortgage's rate is 3.99%.", "The mortgage's interest compounds monthly.", "The mortgage's interest counts 366 days a year.", "The mortgage was $400,000.00 to start with.", "Changed the mortgage's term.",
      "The mortgage renews on Jun 1, 2031.", "The usual 20% prepayment limit is used.", "The prepayment limit is $50,000.00 a year."
    ])
    expect(of(does(h, edit({ termName: " 3-year " })).h).termName).toBe("3-year")
    expect(of(does(h, edit({ prepaymentLimitPerYear: undefined })).h).prepaymentLimitPerYear).toBeUndefined()
    expect([edit({ annualRate: 0.3 }), edit({ daysPerYear: 300 }), setPrepaymentLimit(h, $(-1), fresh)].map(whyNot)).toEqual(["A mortgage's rate is between 0% and 25%.", "A year has 360 to 366 days here.", "The amount can't be less than zero."])
    expect(of(does(h, setPrepaymentLimit(h, Money.zero, fresh)).h).prepaymentLimitPerYear).toBeUndefined()
    const { mortgage: _, ...none } = h
    expect(whyNot(editTerms(none, { termName: "x" }, fresh))).toBe("There's no mortgage set up.")
  })
  it("another payment starts next month, is typed over, and can be taken out", () => {
    const h = does(demo(), addPayment(demo(), today, fresh)).h, [added] = paymentsOf(of(h), today)
    expect([paymentsOf(of(h), today).map((p) => p.when), iso(added!.payment.from), added!.payment.taxPortion]).toEqual([["ahead", "now", "past"], "2027-01-01", $(310)])
    const raised = does(h, editPayment(h, { ...added!.payment, amount: $(2200) }, fresh))
    expect([raised.says, payoffSchedule(of(raised.h), alberta).rows.find((r) => r.kind === "regular")!.payment]).toEqual(["The mortgage payment is $2,200.00 from Jan 1, 2027.", $(2200)])
    expect(paymentsOf(of(does(raised.h, removePayment(raised.h, added!.payment, fresh)).h), today)).toHaveLength(2)
    expect(iso(paymentsOf(of(does(raised.h, addPayment(raised.h, today, fresh)).h), today)[0]!.payment.from)).toBe("2027-02-01")
    expect(whyNot(editPayment(h, { ...added!.payment, taxPortion: $(3000) }, fresh))).toBe("The property tax part is zero or more, and less than the payment.")
    // One from the same day corrects it.
    expect(of(does(h, editPayment(h, { ...added!.payment, id: id() as PartId, amount: $(2300) }, fresh)).h).payments).toHaveLength(3)
  })
  it("one to come stays between the ones around it", () => {
    const one = does(demo(), addPayment(demo(), today, fresh)).h, h = does(one, addPayment(one, today, fresh)).h, [last, next, now] = paymentsOf(of(h), today).map((p) => p.payment)
    const move = (p: typeof last, day: string) => editPayment(h, { ...p!, from: d(day) }, fresh)
    expect([move(next, "2027-02-01"), move(next, "2027-03-01"), move(last, "2027-01-01"), move({ ...next!, from: next!.from }, "2020-01-01")].map(whyNot)).toEqual([
      "Another payment starts on Feb 1, 2027. Pick a day that's before it.", "Another payment starts on Feb 1, 2027. Pick a day that's before it.",
      "Another payment starts on Jan 1, 2027. Pick a day that's after it.", expect.stringMatching(/^Another payment starts on .* Pick a day that's after it\.$/)
    ])
    expect(iso(paymentsOf(of(does(h, move(next, "2027-01-15")).h), today)[1]!.payment.from)).toBe("2027-01-15")
    // It turned out to have begun already.
    expect(paymentsOf(of(does(h, move(next, "2026-12-05")).h), today).map((p) => p.when).slice(0, 3)).toEqual(["ahead", "now", "past"])
    expect(now!.from).toBeLessThan(d("2026-12-05"))
  })
  it("splits the payments that are here again, all in one change", () => {
    const h = demo(), m = of(h), now = paymentsOf(m, today).find((p) => p.when === "now")!.payment, { h: after } = does(h, editPayment(h, { ...now, taxPortion: $(400) }, fresh))
    const taxOf = (x: Household) => register(x.ledger).filter((r) => r.posting.settles?.item === m.paymentRuleID && r.day === d("2026-12-01")).flatMap((r) => r.parts.map((p) => p.amount))
    expect([taxOf(h).includes($(-400)), taxOf(after).includes($(-400))]).toEqual([false, true])
  })
  it("UB-18: a schedule that's switched off is kept, and changes everything at once", () => {
    const h = demo(), [lump] = of(h).extras, off = does(h, editExtra(h, lump!, { enabled: false }, fresh)), before = headline(h, payoffOf(h)!), after = headline(off.h, payoffOf(off.h)!)
    expect([off.says, of(off.h).extras.length]).toEqual(["“Year-end lump sum” is left out of the projection.", 1])
    expect([before.early === undefined, after.early === undefined, before.month === after.month]).toEqual([false, true, false])
    expect([balanceOverTime(h, payoffOf(h)!).regularOnly.length > 0, balanceOverTime(off.h, payoffOf(off.h)!).regularOnly]).toEqual([true, []])
    expect([paidAhead(payoffOf(h)!, today), paidAhead(payoffOf(off.h)!, today)].map((rows) => rows.some((r) => r.isExtra))).toEqual([true, false])
  })
  it("a new one is $1,000 on the 15th from next month, changed and deleted", () => {
    const { dealt, id: added } = addExtra(demo(), today, fresh), h = does(demo(), dealt).h, x = of(h).extras.find((e) => e.id === added)!
    expect(nextExtras(h, x, today).slice(0, 3).map((o) => [iso(o.actual), o.amount])).toEqual([["2027-01-15", $(1000)], ["2027-02-12", $(1000)], ["2027-03-15", $(1000)]])
    expect([whyNot(editExtra(h, x, { name: " " }, fresh)), whyNot(editExtra(h, x, { amount: { kind: "fixed", amount: $(-1) } }, fresh))]).toEqual(["Give it a name.", "An amount can't be less than zero."])
    const gone = does(h, removeExtra(h, x, fresh))
    expect([gone.says, of(gone.h).extras.length, whyNot(removeExtra(gone.h, x, fresh))]).toEqual(["Deleted “New schedule”.", 1, "That extra payment isn't there any more."])
  })
})

describe("what the screen tells", () => {
  const h = demo(), it_ = payoffOf(h)!
  it("the headline and figures of the sample household", () => {
    expect([subtitleOf(of(h)), headline(h, it_)]).toMatchInlineSnapshot(`
      [
        "5-year fixed, renews Jun 1, 2030",
        {
          "early": "3 years 8 months early",
          "month": "October 2045",
          "warning": undefined,
          "words": [
            "Regular payments alone would finish in June 2049. The extra payments save $32,219 in interest.",
            "Your term renews on Jun 1, 2030, before it's paid off.",
          ],
        },
      ]
    `)
    expect(figures(h, of(h), today)).toMatchInlineSnapshot(`
      [
        {
          "label": "Balance today",
          "note": "Statement Dec 1, 2026",
          "value": "$318,643",
        },
        {
          "label": "Rate",
          "note": "4.34% effective",
          "value": "4.29%",
        },
        {
          "label": "Monthly payment",
          "note": "Incl. $310.00 property tax",
          "value": "$2,148.60",
        },
        {
          "label": "Original amount",
          "note": "5-year fixed",
          "value": "$372k",
        },
      ]
    `)
    expect(rateRows(of(h))).toMatchInlineSnapshot(`
      [
        {
          "label": "Daily rate",
          "value": "0.011630%",
        },
        {
          "label": "Effective annual",
          "value": "4.3360%",
        },
      ]
    `)
    expect([1, 12, 14, 62].map(yearsAndMonths)).toEqual(["1 month", "1 year", "1 year 2 months", "5 years 2 months"])
  })
  it("PT-82: warns of a payment that doesn't cover its interest, but not of one that's counted already (PT-85)", () => {
    const high = does(h, editTerms(h, { annualRate: 0.09 }, fresh)).h, told = headline(high, payoffOf(high)!)
    expect([told.month, told.warning]).toEqual([undefined, "The payment of $2,148.60 doesn't cover its interest, about $2,319.55 each time, so nothing gets paid off. Check the rate, the balance and the payment."])
    const more = does(high, editPayment(high, { ...paymentTerms("2027-01-01", 3000, 310) }, fresh)).h
    expect(uncoveredPayment(of(more), alberta)).toBeUndefined()
    // A lower payment years from now is held against what's still owed then, and one from after the payoff against nothing.
    const until = (dollars: number, from: string) => uncoveredPayment({ ...of(h), extras: [], payments: [...of(h).payments, paymentTerms(from, dollars, 310)] }, alberta)
    expect(interestPerPayment(of(h))).toBeGreaterThan($(1000))
    expect([until(1310, "2042-01-01"), until(400, "2055-01-01")]).toEqual([undefined, undefined])
    const low = until(1310, "2028-01-01")!
    expect([iso(low.payment.from), low.interest > $(1000), low.interest < interestPerPayment(of(h))!]).toEqual(["2028-01-01", true, true])
  })
  it("holds the extra payments to the limit, or to a fifth of what was borrowed", () => {
    expect(extraNextYear(it_, today)).toMatchObject({ year: 2027, planned: $(2500), isUsual: false, says: "Within your prepayment limit", of: "$2,500 of $74,400 in 2027" })
    const usual = does(h, editTerms(h, { prepaymentLimitPerYear: undefined }, fresh)).h
    expect(extraNextYear(payoffOf(usual)!, today)).toMatchObject({ says: "Within the usual 20% limit", of: "$2,500 of $74,400 (20%) in 2027" })
    const low = does(h, editTerms(h, { prepaymentLimitPerYear: $(1000) }, fresh)).h
    expect(extraNextYear(payoffOf(low)!, today)).toMatchObject({ over: $(1500), says: "$1,500 over your prepayment limit" })
  })
  it("UB-19: payments still to come add up, and the last is only what's left", () => {
    const rows = it_.planned.rows, last = rows.at(-1)!
    for (const r of rows) expect(r.payment).toBe(r.principal + r.interest + r.tax)
    expect([last.balance, last.payment < $(2148.6)]).toEqual([0, true])
    expect(paidAhead(it_, today).length).toBe(Math.min(rows.length, 400))
    // What's owed on a day has that day's payment in it.
    expect(iso(paidAhead(it_, d("2027-02-01"))[0]!.day) > "2027-02-01").toBe(true)
  })
  it("payments made lately are there once, with what they were made of", () => {
    const rows = paidLately(h, of(h), today)
    expect(rows.map((r) => [iso(r.day), r.isExtra, r.payment])).toEqual([["2026-10-01", false, $(2148.6)], ["2026-11-01", false, $(2148.6)], ["2026-12-01", false, $(2148.6)]])
    for (const r of rows) expect(r.interest! + r.principal! + $(310)).toBe(r.payment)
  })
  it("the interest by the loan's terms is there beside what the bank charged", () => {
    const before = paidLately(h, of(h), today), paidTo = accountOf(h)
    const printed = [["2026-11-01", 320_300], ["2026-12-01", 319_600]] as const
    const entries = [...h.ledger.entries, ...printed.map(([day, owed]) => row(paidTo, 2148.6, day, undefined, undefined, { bank: { balance: $(-owed) } }))]
    const last = paidLately({ ...h, ledger: { ...h.ledger, entries } }, of(h), today).at(-1)!
    expect(last.charged).toBe(Money.cents($(2148.6 - 310) - $(700)))
    expect(last.interest).toBe(before.at(-1)!.interest)
    expect(last.interest).not.toBe(last.charged)
  })
  const lately = (more: ReadonlyArray<Entry>, home = h, keeps: (e: Entry) => boolean = () => true) => paidLately({ ...home, ledger: { ...home.ledger, entries: [...home.ledger.entries.filter(keeps), ...more] } }, of(home), today)
  const isSent = (e: Entry) => e.kind === "recorded" && e.postings.some((p) => p.to === "account" && p.settles?.item === of(h).paymentRuleID)
  const payer = findAccount(h.ledger, of(h).payFromAccountID)!
  it("the interest is estimated from the mortgage's own statement alone too", () => {
    const rows = lately([row(accountOf(h), 2148.6, "2026-11-02"), row(accountOf(h), 2148.6, "2026-12-01")], h, (e) => !isSent(e)), before = paidLately(h, of(h), today)
    expect(rows.map((r) => [iso(r.day), r.interest! > $(1000)])).toEqual([["2026-11-02", true], ["2026-12-01", true]])
    expect(rows.at(-1)!.interest).toBe(before.at(-1)!.interest)
  })
  it("the estimate can be more than a payment that doesn't cover it", () => {
    const high = does(h, editTerms(h, { annualRate: 0.09 }, fresh)).h, [last] = lately([row(accountOf(h), 2148.6, "2026-12-01")], high, (e) => !isSent(e))
    expect(last!.interest).toBeGreaterThan($(2148.6 - 310))
  })
  it("two of one amount, days apart, are two on both statements", () => {
    const rule = { id: of(h).paymentRuleID }, days = [["2026-11-01", "2026-11-02"], ["2026-11-05", "2026-11-06"]] as const
    const rows = lately(days.flatMap(([out, into]) => [row(payer, -1500, out, settling(rule, "2026-11-01")), row(accountOf(h), 1500, into)]), h, (e) => !isSent(e))
    expect(rows.map((r) => iso(r.day))).toEqual(["2026-11-02", "2026-11-06"])
  })
  it("PT-74: two for one date have the same interest whichever was recorded first", () => {
    const twice: Household = { ...h, mortgage: { ...of(h), paymentSchedule: twiceMonthly(30, "last"), balanceDate: d("2026-12-10") } }, rule = { id: of(h).paymentRuleID }
    const pays = ["2026-12-01", "2026-12-08"].map((day) => row(payer, -2148.6, day, settling(rule, "2026-11-30"))), into = ["2026-12-01", "2026-12-08"].map((day) => row(accountOf(h), 2148.6, day))
    const [asMade, reversed] = [pays, pays.toReversed()].map((sent) => lately([...sent, ...into], twice, (e) => !isSent(e)).map((r) => [iso(r.day), r.interest]))
    expect(reversed).toEqual(asMade)
    expect(new Set(asMade!.map(([, interest]) => interest)).size).toBe(2)
  })
  it("an extra payment stays when its schedule is deleted, on the paying account's side alone", () => {
    const plan = of(h).extras[0]!, category = h.ledger.categories.find((c) => c.role === undefined)!.id, filed: Household = { ...h, ledger: { ...h.ledger, categories: h.ledger.categories.map((c) => (c.id === category ? { ...c, role: "extraMortgage" } : c)) } }
    const gone = does(filed, removeExtra(filed, plan, fresh)).h
    const paid: Entry = { ...row(payer, -2500, "2026-12-04", settling(plan, "2026-12-04")), postings: [{ to: "account", account: payer.id, amount: $(-2500), row: id() as RowId, settles: settling(plan, "2026-12-04") }, { to: "category", category, amount: $(2500) }] } as Entry
    expect(lately([paid], gone).filter((r) => r.isExtra)).toMatchObject([{ day: d("2026-12-04"), payment: $(2500) }])
  })
  it("one that owes nothing says so, and one that never ends too", () => {
    const paid = does(h, setOwed(h, Money.zero, undefined, today, fresh)).h, slow = does(h, editPayment(h, { ...paymentsOf(of(h), today)[0]!.payment, amount: $(1460) }, fresh)).h
    expect(headline(paid, payoffOf(paid)!)).toMatchObject({ month: "December 2026", words: ["Nothing is owed any more."] })
    expect(headline(slow, payoffOf(slow)!)).toMatchObject({ month: undefined, warning: undefined, words: ["It isn't paid off within 30 years at this rate and payment."] })
  })
})
