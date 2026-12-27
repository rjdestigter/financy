import { Result } from "effect"
import * as fc from "fast-check"
import { describe, expect, it } from "vitest"
import { addLine, addMeter, billToFill, deleteBill, editLine, editMeter, followBills, removeBreakdown, removeLine, removeMeter, saveBill, setUpBreakdown, setUse } from "../src/application/bills/changing.ts"
import { barLabels, billersHere, type BillerHere, billFigures, estimateOf, linesOf, meterPrices, meterTotal, priceChangesOf, withoutBreakdown } from "../src/application/bills/history.ts"
import type { Dealing } from "../src/application/dealing.ts"
import { reviewList } from "../src/application/review.ts"
import { scheduledDetails } from "../src/application/scheduled.ts"
import { type Bill, billHistory, type BillTemplateLine, estimate } from "../src/contexts/billing/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { register, unsound } from "../src/contexts/ledger/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type Cents, type EntryId, Money, type Moment, type PartId, type RowId } from "../src/shared-kernel/index.ts"
import { readNumber } from "../src/ui/field-number.ts"
import { $, d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* The Bills screen: what it says of a utility, and what someone changes there. The sample's figures are the ones the design shows. */

let made = 0
const id = () => `ABCDEFAB-0000-4000-8800-${String(++made).padStart(12, "0")}`
const fresh = { now: 900_000_000 as Moment, id }, today = d("2026-12-09")
const does = (h: Household, dealing: Dealing) => {
  const { command, says } = Result.getOrThrow(dealing), after = Result.getOrThrow(change(h, command))
  expect(unsound(after.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(after))).household).toEqual(after)
  return { h: after, says }
}
const whyNot = (dealing: Dealing) => (Result.isFailure(dealing) ? dealing.failure.message : undefined)
const of = (h: Household, name = "Enmax"): BillerHere => billersHere(h).find((b) => b.item.name === name)!
const lineOf = (h: Household, name: string, biller = "Enmax"): BillTemplateLine => of(h, biller).biller.template.lines.find((l) => l.name === name)!
const figures = (h: Household, name = "Enmax") => billFigures(h, of(h, name), today).map((f) => `${f.label} ${f.value}, ${f.note}`)
const amounts = (h: Household) => scheduledDetails(h, of(h).item, today).dates.slice(0, 2).map((x) => x.amount)

describe("what it says", () => {
  it("the figures of each, and the share for what's used only where that's metered", () => {
    expect(billersHere(demo()).map((b) => b.item.name)).toEqual(["Enmax", "City of Calgary", "Telus"])
    expect(figures(demo())).toEqual(["Last bill $248.27, Nov 8, 2026", "Next, estimated $296.79, Due Dec 20, 2026", "Average bill $239.00, Last 12 bills", "Paying for what you use 47%, The rest is delivery, fees and tax"])
    expect(figures(demo(), "Telus").length).toBe(3)
  })
  it("prices that moved, the newest first, and what a meter read", () => {
    expect(priceChangesOf(of(demo()))).toEqual([
      { what: "Electricity energy: 14.5¢/kWh → 15.4¢/kWh", by: "+6% · from the Jan 8, 2026 bill", isUp: true }, { what: "Gas energy: $3.10/GJ → $2.85/GJ", by: "−8% · from the Jan 8, 2026 bill", isUp: false }
    ])
    const [power] = billHistory(of(demo()).biller).meters
    expect([meterTotal(power!), meterPrices(power!)]).toEqual(["7,104 kWh over 12 bills", "14.5¢ → 15.4¢ per kWh"])
  })
  it("small lines, and ones that moved a percent or less, are no change of price", () => {
    const here = of(demo()), [bill] = here.biller.received!, line = (amount: number, name = "Energy") => ({ id: id() as never, name, amount: amount as Cents, quantity: 100, unit: "kWh" })
    const changes = (...totals: ReadonlyArray<number>) => billHistory({ ...here.biller, received: totals.map((t, i): Bill => ({ ...bill!, id: id() as PartId, date: d(`2026-0${i + 1}-05`), lines: [line(t)] })) }).changes.map((c) => [c.from, c.to])
    expect([changes(1000, 1010), changes(1000, 1011), changes(499, 900), changes(1000, 499, 1200)]).toEqual([[], [[10, 10.11]], [], [[10, 12]]])
  })
  it("two lines of one name for two meters have prices of their own, and a tax is no price of what's used", () => {
    const { biller } = of(demo()), [a, b] = biller.template.lines, tax = biller.template.lines.find((l) => l.basis === "tax")!, line = (billLineID: PartId, amount: number) => ({ id: id() as never, name: "Energy", amount: amount as Cents, quantity: 100, unit: "kWh", billLineID })
    const bills = ["2026-01-05", "2026-02-05"].map((date): Bill => ({ ...biller.received![0]!, id: id() as PartId, date: d(date), lines: [line(a!.id, 1000), line(b!.id, 2000)] }))
    expect(billHistory({ ...biller, received: bills }).changes).toEqual([])
    const power = biller.template.meters[0]!, taxed = { ...biller, template: { ...biller.template, lines: biller.template.lines.map((l) => (l.id === tax.id ? { ...l, isUsage: true, meterID: power.id } : l)) } }
    expect(billHistory(taxed).meters[0]!.prices).toEqual(billHistory(biller).meters[0]!.prices)
  })
  it("IM-99: every bar has a name that fits, and the year where it changes", () => {
    const days = ["2025-11-08", "2025-12-08", "2026-01-08"].map(d), said = (room: number) => barLabels(days, room).map((l) => `${l.month}|${l.year ?? ""}`)
    expect([said(44), said(43.9), said(26), said(25.9)]).toEqual([["Nov ’25|", "Dec ’25|", "Jan ’26|"], ["Nov|’25", "Dec|", "Jan|’26"], ["Nov|’25", "Dec|", "Jan|’26"], ["N|’25", "D|", "J|’26"]])
  })
  it("each bill's use, fees and tax are all of it", () => {
    for (const { biller } of billersHere(demo())) for (const b of billHistory(biller).bills) {
      expect(Money.sum([b.use, b.fees, b.tax])).toBe(b.total)
      expect(linesOf(demo(), of(demo()), b.bill).length).toBe(b.bill.lines.length)
    }
  })
  it("the estimate is for the next payment without a bill, line by line", () => {
    const e = estimateOf(demo(), of(demo()), today)
    expect([e.day, e.total, Money.sum(e.lines.map((l) => l.amount)), e.lines[0]!.rate, e.lines[0]!.counts]).toEqual([d("2026-12-20"), $(296.79), $(296.79), "15.4¢/kWh", "Use"])
    expect(estimateOf(demo(), of(demo(), "Telus"), today).lines.find((l) => l.line.name === "Bundle discount")!.ends).toEqual({ says: "Ended Mar 31, 2026", isOver: true })
  })
})

describe("the breakdown", () => {
  it("is set up as one line of what it usually comes to, for a scheduled expense without one", () => {
    const h = demo(), item = withoutBreakdown(h)[0]!, { h: after, says } = does(h, setUpBreakdown(h, item, today, fresh))
    expect([says, withoutBreakdown(after).some((i) => i.id === item.id), of(after, item.name).biller.template.lines.map((l) => [l.name, l.basis])]).toEqual([`Set up a breakdown for ${item.name}.`, false, [[item.name, "fixed"]]])
    expect(whyNot(setUpBreakdown(after, item, today, fresh))).toBe("It has a breakdown already.")
  })
  it("a spending estimate with bills is one no more", () => {
    const h = demo(), guess = withoutBreakdown(h).find((i) => i.isEstimate)!, after = does(h, setUpBreakdown(h, guess, today, fresh)).h
    expect(after.scheduling.items.find((i) => i.id === guess.id)).toMatchObject({ isEstimate: false, amountVaries: true })
  })
  it("UB-08: a price that's typed stays, until the bills are followed again", () => {
    const h = demo(), typed = does(h, editLine(h, of(h), lineOf(h, "Electricity energy"), { perUnit: 16.2 })).h
    expect(of(typed).biller.template.followsBills).toBe(false)
    const billed = does(typed, saveBill(typed, of(typed), billToFill(typed, of(typed), today, fresh), today, fresh)).h
    expect(lineOf(billed, "Electricity energy").perUnit).toBe(16.2)
    const back = does(typed, followBills(typed, of(typed), true)).h
    expect(of(back).biller.template).toEqual(of(h).biller.template)
  })
  it("a month's use that's typed stays too, and is never below zero", () => {
    const h = demo(), power = of(h).biller.template.meters[0]!, after = does(h, setUse(h, of(h), power, 12, -4)).h
    expect([of(after).biller.template.meters[0]!.usage[11], of(after).biller.template.followsBills]).toEqual([0, false])
    expect(estimateOf(after, of(after), today).total).toBeLessThan(estimateOf(h, of(h), today).total)
  })
  it("what a line is called or counts as leaves its prices to the bills", () => {
    const h = demo(), line = lineOf(h, "GST"), after = does(h, editLine(h, of(h), line, { name: " Tax " })).h
    expect([lineOf(after, "Tax").rate, of(after).biller.template.followsBills]).toEqual([line.rate, true])
    expect(whyNot(editLine(h, of(h), line, { name: " " }))).toBe("Give it a name.")
    expect(whyNot(editLine(h, of(h), line, { rate: -0.05 }))).toBe("A price can't be less than zero.")
    expect(whyNot(editLine(h, of(h), line, { categoryID: id() as never }))).toBe("That category isn't there any more.")
  })
  it("a line that ends is left off what's paid after it", () => {
    const h = demo(), line = lineOf(h, "Administration fee"), after = does(h, editLine(h, of(h), line, { ends: d("2026-12-19") })).h
    expect(estimateOf(after, of(after), today).lines.find((l) => l.line.id === line.id)).toMatchObject({ amount: 0, ends: { isOver: true } })
    const again = does(after, editLine(after, of(after), lineOf(after, "Administration fee"), { ends: undefined })).h
    expect(lineOf(again, "Administration fee")).toEqual(line)
  })
  it("lines and meters come and go, but not a meter that a line charges by", () => {
    const h = demo(), added = does(h, addLine(h, of(h), fresh).dealt).h, meter = addMeter(added, of(added), fresh), metered = does(added, meter.dealt).h, its = of(metered).biller.template.meters.find((m) => m.id === meter.id)!
    const named = does(metered, editMeter(metered, of(metered), its, { name: "Water", unit: "m³" })).h
    expect(of(named).biller.template.meters.at(-1)).toMatchObject({ name: "Water", unit: "m³" })
    const gone = does(named, removeMeter(named, of(named), its)).h
    expect(does(gone, removeLine(gone, of(gone), lineOf(gone, "New charge"))).h).toEqual(h)
    expect(whyNot(removeMeter(h, of(h), of(h).biller.template.meters[0]!))).toBe("Electricity energy is worked out from it. Change that line first.")
  })
  it("removed, its bills are kept", () => {
    const h = demo(), { h: after, says } = does(h, removeBreakdown(h, of(h)))
    expect([says, billersHere(after).length, after.billing.find((b) => b.item === of(h).item.id)!.received!.length]).toEqual(["Removed the breakdown for Enmax; its bills are kept.", 2, 23])
  })
  it("removed and set up again, it's as it was, with what the bills since say", () => {
    const h = demo(), { item } = of(h), off = does(h, removeBreakdown(h, of(h))).h, { h: back, says } = does(off, setUpBreakdown(off, off.scheduling.items.find((i) => i.id === item.id)!, today, fresh))
    expect(says).toBe("Brought back the breakdown for Enmax, as it was before you removed it.")
    expect([back.billing, amounts(back), figures(back)]).toEqual([h.billing, amounts(h), figures(h)])
  })
  it("the last line only goes with the whole breakdown", () => {
    const h = demo(), only = of(h).biller.template.lines[0]!, one = of(h).biller.template.lines.slice(1).reduce((so, l) => does(so, removeLine(so, of(so), l)).h, h)
    expect(whyNot(removeLine(one, of(one), only))).toBe("It's the only line. Use “Remove breakdown” to take the whole breakdown away.")
  })
  it("a price or a use past any bill is refused", () => {
    const h = demo(), power = of(h).biller.template.meters[0]!, tooMuch = "That makes a bill more than Financy can keep. Check the figure."
    expect([editLine(h, of(h), lineOf(h, "Electricity energy"), { perUnit: 100_000_000_000_000 }), setUse(h, of(h), power, 1, 1e300)].map(whyNot)).toEqual([tooMuch, "That's past 1,000,000,000. Check it."])
  })
  it("what stands for the mortgage's payment can't have one", () => {
    const h = demo(), like = withoutBreakdown(h)[0]!, standsIn = { ...like, id: h.mortgage!.paymentRuleID, name: "Mortgage" }
    expect(withoutBreakdown({ ...h, scheduling: { items: [...h.scheduling.items, standsIn] } }).map((i) => i.id)).toEqual(withoutBreakdown(h).map((i) => i.id))
  })
  it("a tax is no more than all of it", () => {
    const h = demo(), tax = of(h).biller.template.lines.find((l) => l.basis === "tax")!
    expect(whyNot(editLine(h, of(h), tax, { rate: 1.01 }))).toBe("A tax is 100% at most.")
  })
})

describe("a bill", () => {
  const scaled = (bill: Bill, by: number): Bill => ({ ...bill, lines: bill.lines.map((l) => ({ ...l, amount: Money.rounded(l.amount * by) })) })
  it("UB-05, UB-06: is what its payment comes to, and the ones after follow from it", () => {
    const h = demo(), next = scaled(billToFill(h, of(h), today, fresh), 2), { h: after, says } = does(h, saveBill(h, of(h), next, today, fresh)), total = Money.sum(next.lines.map((l) => l.amount))
    expect(says).toBe(`Added the Dec 9, 2026 bill: ${Money.formatMoney(total)}.`)
    expect(amounts(after)[0]).toBe(total)
    expect(amounts(after)[1]).toBeGreaterThan(amounts(h)[1]!)
    expect(figures(after)[1]).toBe(`Next, from the bill ${Money.formatMoney(total)}, Due Dec 20, 2026`)
    const { h: gone, says: deleted } = does(after, deleteBill(after, of(after), next))
    expect([deleted, amounts(gone)]).toEqual(["Deleted the Dec 9, 2026 bill.", amounts(h)])
  })
  it("UB-03: saved as it was, nothing of it changes, its file with it", () => {
    const h = demo(), bill = { ...of(h).biller.received!.at(-1)!, document: "Bills/enmax.pdf" }, kept = does(h, saveBill(h, of(h), bill, today, fresh)).h
    const again = does(kept, saveBill(kept, of(kept), of(kept).biller.received!.at(-1)!, today, fresh))
    expect([again.says.startsWith("Changed the Nov 8, 2026 bill."), again.h.billing]).toEqual([true, kept.billing])
    expect(whyNot(saveBill(h, of(h), { ...bill, from: d("2026-11-05"), to: d("2026-11-04") }, today, fresh))).toBe("Its period ends before it starts.")
  })
  it("UB-07: splits a payment that came before it, which then waits for nothing", () => {
    const h = demo(), { item } = of(h), filled = billToFill(h, of(h), today, fresh), bill = { ...filled, date: d("2026-12-05"), lines: filled.lines.map((l) => ({ ...l, categoryID: item.category! })) }, total = Money.sum(bill.lines.map((l) => l.amount))
    if (item.flow.kind !== "expense") throw new Error("Enmax is paid from an account.")
    const row = id() as RowId, settles = { item: item.id, nominal: d("2026-12-20") }
    const paid = Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "recordEntry", adjustments: [id() as EntryId], entry: {
      kind: "recorded", id: id() as EntryId, day: d("2026-12-08"), payee: "ENMAX", memo: "", isMove: false, postings: [
        { to: "account", account: item.flow.account, amount: Money.negate(total), row, bank: { fingerprint: id() }, settles, needsReview: true }, { to: "unfiled", amount: total }]
    } } }))
    expect(reviewList(paid).shown.some((r) => r.row === row)).toBe(true)
    const { h: after, says } = does(paid, saveBill(paid, of(paid), bill, today, fresh))
    expect(says).toContain("Also split the Dec 8, 2026 payment from Everyday Chequing into the bill's 9 lines.")
    expect(register(after.ledger).find((r) => r.row === row)!.parts.length).toBe(9)
    expect(reviewList(after).shown.some((r) => r.row === row)).toBe(false)
  })
  it("one a day, with a line at least, and nothing below zero read", () => {
    const h = demo(), bill = billToFill(h, of(h), today, fresh), last = of(h).biller.received!.at(-1)!, why = (some: Partial<Bill>) => whyNot(saveBill(h, of(h), { ...bill, ...some }, today, fresh))
    expect([why({ date: last.date }), why({ lines: [] }), why({ readings: [{ meterID: bill.readings[0]!.meterID, amount: -1 }] }), why({ date: d("2027-01-10") }), why({ date: d("2027-01-09") })]).toEqual([
      "There's a bill from Nov 8, 2026 already. Change that one instead.", "A bill has at least one line.", "Use can't be less than zero.", "That's more than a month from now. Check the date on the bill.", undefined
    ])
  })
  it("starts as what the payment it's for is likely to be", () => {
    const h = demo(), early = d("2026-12-19"), late = d("2026-12-21"), { rises: _, ...item } = of(h).item, of_: BillerHere = { ...of(h), item }, total = (day: typeof early) => Money.sum(billToFill(h, of_, day, fresh).lines.map((l) => l.amount))
    const likely = (on: string) => Money.sum(estimate(of_.biller.template, d(on)).map((l) => l.amount))
    expect([total(early), total(late)]).toEqual([likely("2026-12-20"), likely("2027-01-20")])
    expect(likely("2026-12-20")).not.toBe(likely("2027-01-20"))
  })
  it("for a year, it doesn't guess the days it covers, and saved as it is the next one stays the same", () => {
    const h = demo(), item = { ...withoutBreakdown(h)[0]!, schedule: { ...withoutBreakdown(h)[0]!.schedule, start: d("2020-06-01"), recurrence: { kind: "yearly", month: 6, on: { kind: "day", day: 1 } } } } as const, with_: Household = { ...h, scheduling: { items: h.scheduling.items.map((i) => (i.id === item.id ? item : i)) } }
    const set = does(with_, setUpBreakdown(with_, item, today, fresh)).h, here = of(set, item.name), bill = billToFill(set, here, today, fresh)
    expect([bill.from, bill.to]).toEqual([undefined, undefined])
    const after = does(set, saveBill(set, here, bill, today, fresh)).h
    expect(of(after, item.name).biller.template.lines.map((l) => l.fixed)).toEqual(here.biller.template.lines.map((l) => l.fixed))
  })
  it("a number that isn't one isn't kept", () => {
    const h = demo(), bill = billToFill(h, of(h), today, fresh)
    expect(whyNot(saveBill(h, of(h), { ...bill, readings: [{ meterID: bill.readings[0]!.meterID, amount: Infinity }] }, today, fresh))).toBe("Type a number for what was used.")
    expect(whyNot(saveBill(h, of(h), { ...bill, readings: [{ meterID: bill.readings[0]!.meterID, amount: 1e308 }] }, today, fresh))).toBe("Something used is past 1,000,000,000. Check it.")
    expect(readNumber("9".repeat(400))).toBeUndefined()
  })
  it("in a later year, costs what the forecast has with prices grown", () => {
    const h = demo(), { item } = of(h), rising: Household = { ...h, scheduling: { items: h.scheduling.items.map((i) => (i.id === item.id ? { ...i, rises: { from: d("2025-01-01"), rate: 0.1 } } : i)) } }
    const later = d("2027-12-09"), here = of(rising), coming = scheduledDetails(rising, here.item, later).dates[0]!, filled = Money.sum(billToFill(rising, here, later, fresh).lines.map((l) => l.amount))
    expect([estimateOf(rising, here, later).total, filled]).toEqual([coming.amount, coming.amount])
    expect(filled).toBeGreaterThan(Money.sum(estimate(here.biller.template, coming.nominal).map((l) => l.amount)))
  })
  it("typed in by hand, it leaves the days its payments are on alone", async () => {
    await fc.assert(fc.property(fc.integer({ min: -30, max: 30 }), (away) => {
      const h = demo(), bill = { ...billToFill(h, of(h), today, fresh), date: (today + away) as typeof today }
      expect(does(h, saveBill(h, of(h), bill, today, fresh)).h.scheduling.items.map((i) => i.schedule)).toEqual(h.scheduling.items.map((i) => i.schedule))
    }), { numRuns: 15 })
  })
})
