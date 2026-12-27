import { Option, Result } from "effect"
import { describe, expect, it } from "vitest"
import { markAsDone, recordWhatsDue } from "../src/application/dealing.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { importFiles } from "../src/application/import-file.ts"
import { riseWords, scheduledDetails, scheduledList } from "../src/application/scheduled.ts"
import { changeTransaction, openTransaction } from "../src/application/transactions.ts"
import { type Biller, type BillTemplate, type BillTemplateLine, taxRate } from "../src/contexts/billing/index.ts"
import { change, type Household, type HouseholdCommand } from "../src/contexts/household/index.ts"
import { balanceOn, register, type TypedIn, unsound } from "../src/contexts/ledger/index.ts"
import type { Recurrence, ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type CategoryId, Days, type EntryId, type Moment, Money, type PartId, type ScheduledItemId } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, ledger, monthly } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* Utility bills: what one says, which payment it's for, and what the next ones are likely to be. Worked out by hand, and the same as the Mac app's own checks. */

let made = 0
const id = () => `ABCDEFAB-0000-4000-9000-${String(++made).padStart(12, "0")}`
const fresh = () => ({ now: 900_000_000 as Moment, id })
const iso = Days.toIso
const category = (name: string): CategoryId => demo().ledger.categories.find((c) => c.name === name)!.id
const utilities = category("Utilities")

type Line = Partial<BillTemplateLine> & Pick<BillTemplateLine, "basis" | "name">
const line = (more: Line): BillTemplateLine => ({ id: id() as PartId, perUnit: 0, perDay: 0, fixed: Money.zero, rate: 0, isUsage: false, ...more })
const template = (lines: ReadonlyArray<BillTemplateLine>, more: Partial<BillTemplate> = {}): BillTemplate => ({ meters: [], lines, days: 30, followsBills: true, ...more })
const meter = { id: id() as PartId, name: "Electricity", unit: "kWh", usage: Array<number>(12).fill(0) }, meterID = meter.id

/** Chequing with $5,000.00, and one utility paid from it. */
const home = (item: ScheduledItem, t: BillTemplate | undefined, chequing = item.flow.kind === "expense" ? item.flow.account : undefined): Household => {
  const { mortgage: _, retirement: __, ...h } = demo(), a = { ...account("Chq", 5000, "2026-07-01"), id: chequing! }
  const biller: Biller = { item: item.id, ...(t ? { template: t } : {}) }
  return {
    ...h, ledger: { ...ledger([a]), categories: h.ledger.categories }, scheduling: { items: [item] }, payroll: {}, budget: { plans: [] }, billing: [biller], purchases: {},
    importing: { links: [{ account: a.id, importKey: "CHQ-1" }], payeeRules: [], history: [] }
  }
}
const chq = account("Chq", 5000, "2026-07-01")
const brightPower = (more: Partial<ScheduledItem> = {}) => home(bill("Bright Power", 100, monthly(25), chq, { category: utilities, matchText: ["bright power"], ...more }), template([
  line({ name: "Energy", basis: "usage", meterID, isUsage: true }), line({ name: "Admin", basis: "daily", meterID }),
  line({ name: "Delivery", basis: "fixed", meterID }), line({ name: "GST", basis: "tax", rate: 0.05 })
], { meters: [meter] }))

type FileLine = readonly [name: string, amount: number, more?: object]
const file = (biller: string, date: string, lines: ReadonlyArray<FileLine>, more: object = {}): string => JSON.stringify({
  format: "finances-bill", version: 1, biller, date, lines: lines.map(([name, amount, more]) => ({ name, amount, ...more })),
  total: Math.round(lines.reduce((sum, l) => sum + l[1], 0) * 100) / 100, ...more
})
const november = (more: object = { readings: [{ amount: 640 }] }) =>
  file("Bright Power", "2026-11-05", [["Energy", 64, { quantity: 640 }], ["Admin", 9], ["Delivery", 20], ["GST", 4.65]], { from: "2026-10-06", to: "2026-11-04", ...more })
const december = (extra: ReadonlyArray<FileLine> = []) =>
  file("Bright Power", "2026-12-05", [["Energy", 88, { quantity: 800 }], ["Admin", 9.3], ["Delivery", 23.5], ...extra, ["GST", 6.04]], { from: "2026-11-05", to: "2026-12-04", readings: [{ amount: 800 }] })

const then = (h: Household, command: HouseholdCommand): Household => {
  const after = Result.getOrThrow(change(h, command))
  expect(unsound(after.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(after))).household).toEqual(after)
  return after
}
const bringIn = (h: Household, text: string, on = "2026-12-12", name = "bill.json") => {
  const { command, isRefused, says } = importFiles(h, [{ name, text }], d(on), fresh())
  return { h: then(h, command), says, isRefused }
}
const filed = (h: Household, ...texts: ReadonlyArray<string>): Household => texts.reduce((so, text) => {
  const { h, isRefused, says } = bringIn(so, text)
  expect([isRefused, says]).toEqual([false, says])
  return h
}, h)
const whyNot = (h: Household, text: string): string => bringIn(h, text, "2026-12-12", "x").says.replace(/^x: /, "")
const billerOf = (h: Household) => h.billing[0]!, lineOf = (h: Household, name: string) => billerOf(h).template!.lines.find((l) => l.name === name)!
const usage = (h: Household) => billerOf(h).template!.meters[0]!.usage

/** What's expected of the first item, by day: "2026-12-25 126.84 Bill of …". */
const expected = (h: Household, today: string, through: string) =>
  householdForecast(h, d(today), { through: d(through) }).items.filter((i) => i.source.kind === "scheduled").map((i) => `${iso(i.day)} ${-i.amount / 100} ${i.detail}`)

describe("reading a bill", () => {
  const bad = (more: object) => whyNot(brightPower(), november(more))
  it("says why one can't be", () => {
    expect(bad({ version: 2 })).toBe("It's bill format version 2; this app reads version 1.")
    expect(bad({ version: "1" })).toBe("It couldn't be read: “version” has the wrong kind of value.")
    expect(bad({ biller: " " })).toBe("It has no biller.")
    expect(bad({ lines: [], total: 0 })).toBe("It has no lines.")
    expect(bad({ total: 97.6 })).toBe("Its lines add up to $97.65, not the total of $97.60.")
    expect(bad({ from: "2026-11-05" })).toBe("Its period ends before it starts.")
    expect(bad({ to: "2026-11-31" })).toBe("It couldn't be read: 2026-11-31 isn't a day.")
    expect(bad({ total: undefined })).toBe("It couldn't be read: “total” is missing.")
    expect(bad({ total: 2e12 })).toBe("It couldn't be read: an amount is past $1,000,000,000.")
    expect(bad({ biller: "Sunny Gas" })).toBe("No scheduled item is called “Sunny Gas”. Items with a bill template: Bright Power.")
    expect(bad({ readings: [{ meter: "Gas", amount: 3 }] })).toBe("Bright Power has no meter called “Gas” (it has Electricity).")
    expect(whyNot(home(bill("Bright Power", 100, monthly(25), chq), undefined), november())).toBe("Bright Power has no bill template yet; set one up on the Bills screen first.")
  })
  it("refuses use that no home has, on a meter or on a line", () => {
    const past = "It couldn't be read: something used is past 1,000,000,000."
    expect(bad({ readings: [{ amount: 1e308 }] })).toBe(past)
    expect(whyNot(brightPower(), file("Bright Power", "2026-11-05", [["Energy", 64, { quantity: 1e308 }]]))).toBe(past)
    expect(bad({ readings: [{ amount: 1_000_000 }] })).toContain("dated")
  })
  it("refuses one that puts the estimates after it past any bill", () => {
    const h = filed(brightPower(), november({ readings: [{ amount: 1e9 }] }))
    expect(whyNot(h, file("Bright Power", "2026-12-05", [["Energy", 1e8, { quantity: 1 }]], { readings: [{ amount: 1 }] })))
      .toBe("The bills after it can't be estimated from this one. Check how much it says was used.")
  })
  it("doesn't take one out when that puts the estimates past any bill", () => {
    const dear = file("Bright Power", "2026-09-05", [["Energy", 1e8, { quantity: 1 }]], { readings: [{ amount: 1 }] })
    const muchUsed = file("Bright Power", "2026-11-05", [["Admin", 9]], { readings: [{ amount: 1e9 }] })
    const h = filed(brightPower(), dear, november({ date: "2026-10-05", from: "2026-09-03", to: "2026-10-02" }), muchUsed)
    const { item, received } = billerOf(h)
    const without = (n: number) => change(h, { domain: "billing", command: { kind: "removeBill", item, bill: received![n]!.id } })
    expect(Result.getFailure(without(1)).pipe(Option.map((e) => e.message)))
      .toEqual(Option.some("Without that bill, the ones to come can't be estimated. Check how much the others say was used."))
    expect(Result.isSuccess(without(0))).toBe(true)
  })
  it("names a meter that two could be, a unit that isn't the meter's, and two billers called the same", () => {
    const second = { ...meter, id: id() as PartId, name: "Night" }, base = brightPower(), [item] = base.scheduling.items, [biller] = base.billing
    const two: Household = { ...base, billing: [{ ...biller!, template: { ...biller!.template!, meters: [meter, second] } }] }
    expect(whyNot(two, november({ readings: [{ meter: "kWh", amount: 640 }] }))).toBe("Bright Power has more than one meter that “kWh” could be (Electricity, Night). Say which by its name.")
    expect(filed(two, november({ readings: [{ meter: "Night", amount: 640 }] })).billing[0]!.received![0]!.readings[0]).toEqual({ meterID: second.id, amount: 640 })
    expect(bad({ readings: [{ amount: 0.64, unit: "MWh" }] })).toBe("Bright Power's Electricity is in kWh, and the bill's reading is in MWh. Give it in kWh.")
    expect(filed(base, november({ readings: [{ amount: 640, unit: "KWH" }] })).billing[0]!.received).toHaveLength(1)
    const other = { ...item!, id: id() as ScheduledItemId }, twin = (withBills: boolean): Household =>
      ({ ...base, scheduling: { items: [other, item!] }, billing: [...withBills ? [{ ...biller!, item: other.id }] : [], biller!] })
    expect(whyNot(twin(true), november())).toBe("More than one scheduled item with a bill template is called “Bright Power”. Give them different names first.")
    expect(filed(twin(false), november()).billing.map((b) => [b.item, b.received?.length])).toEqual([[item!.id, 1]])
  })
  it("ties each line to the template's, by the name it gives or its own", () => {
    const { h, says } = bringIn(brightPower(), file("bright power", "2026-11-05", [
      ["Energy charge", 64, { line: "Electricity › Energy", quantity: 640 }], ["Administration fee", 9, { line: "Admin" }], ["DELIVERY", 20], ["GST", 4.65]
    ], { readings: [{ amount: 640 }], source: "Bright Power PDF" }))
    expect(says).toBe("bill.json: Bright Power bill of $97.65 dated Nov 5, 2026.")
    const [b] = billerOf(h).received!, { template } = billerOf(h)
    expect(b!.lines.map((l) => [l.name, l.amount, l.quantity, l.unit])).toEqual([["Energy", 6400, 640, "kWh"], ["Admin", 900, undefined, undefined], ["Delivery", 2000, undefined, undefined], ["GST", 465, undefined, undefined]])
    expect(b!.lines.map((l) => l.billLineID)).toEqual(template!.lines.map((l) => l.id))
    expect([b!.readings, b!.note]).toEqual([[{ meterID, amount: 640 }], "From Bright Power PDF"])
  })
  it("is of the only biller whose name has the bill's in it", () => {
    expect(filed(brightPower(), november({ biller: "Bright Power Inc.", readings: [{ amount: 640 }] })).billing[0]!.received).toHaveLength(1)
  })
  it("one with the same day on it takes its earlier copy's place, and keeps what that alone said", () => {
    const h = filed(brightPower(), november({ readings: [{ amount: 640 }], note: "Checked" }))
    const { h: after, says } = bringIn(h, november({ readings: [{ amount: 650 }] }))
    expect(says).toBe("bill.json: Bright Power bill of $97.65 dated Nov 5, 2026, replacing the copy with that date.")
    expect(billerOf(after).received!.map((b) => [b.id === billerOf(h).received![0]!.id, b.readings[0]!.amount, b.note])).toEqual([[true, 650, "Checked"]])
  })
})

describe("what was used, when no reading says", () => {
  it("IM-87: is on the line that charges by it", () => {
    const h = filed(brightPower(), november({}))
    expect([billerOf(h).received![0]!.readings, lineOf(h, "Energy").perUnit, usage(h)]).toEqual([[{ meterID, amount: 640 }], 10, Array(12).fill(640)])
    expect(expected(h, "2026-11-09", "2027-01-31")).toEqual(["2026-11-25 97.65 Bill of Nov 5, 2026", "2026-12-25 97.65 Estimate · 640 kWh", "2027-01-25 97.65 Estimate · 640 kWh"])
  })
  it("IM-88: is tiers added up, when what charges on all of it agrees", () => {
    const used = (...quantities: ReadonlyArray<number>) => {
      const names = ["Energy tier 1", "Energy tier 2", "Delivery"]
      const h = home(bill("Sunny Power", 100, monthly(25), chq), template(names.map((name) => line({ name, basis: "usage", meterID, isUsage: name !== "Delivery" })), { meters: [meter] }))
      return billerOf(filed(h, file("Sunny Power", "2026-11-05", quantities.map((quantity, i) => [names[i]!, 10, { quantity }])))).received![0]!.readings.map((r) => r.amount)
    }
    expect([used(500, 140, 640), used(500, 140), used(500, 140, 600)]).toEqual([[640], [640], []])
  })
  it("can be none", () => {
    const h = filed(brightPower(), november({}), file("Bright Power", "2026-12-05", [["Energy", 0, { quantity: 0 }], ["Admin", 9.3], ["Delivery", 23.5], ["GST", 1.64]]))
    expect([billerOf(h).received![1]!.readings[0]!.amount, usage(h)[11]]).toEqual([0, 0])
  })
})

describe("the prices worked out from the bills", () => {
  it("takes the latest price, an average of what stays the same, and use between the months that are known", () => {
    const h = filed(brightPower(), november(), december())
    expect(billerOf(h).template!.lines.map((l) => [l.perUnit, l.perDay, l.fixed, l.rate])).toEqual([[11, 0, 0, 0], [0, 31, 0, 0], [0, 0, 2175, 0], [0, 0, 0, 0.05]])
    expect([usage(h)[10], usage(h)[11], usage(h)[0], usage(h)[9]]).toEqual([640, 800, 785.45, 654.55])
    // 785.45 × 11¢ is $86.40, with $9.30, $21.75, and $5.87 for 5% of it before it was rounded.
    expect(expected(h, "2026-12-07", "2027-01-31")).toEqual(["2026-12-25 126.84 Bill of Dec 5, 2026", "2027-01-25 123.32 Estimate · 785.5 kWh"])
  })
  it("a line the template hasn't got stays on its bill, and out of what's estimated", () => {
    const { h, says } = bringIn(filed(brightPower(), november()), december([["Late payment charge", 2.5]]))
    expect(says).toBe("bill.json: Bright Power bill of $129.34 dated Dec 5, 2026. Not on the template: Late payment charge.")
    expect(lineOf(h, "GST").rate).toBe(0.05)
    expect(expected(h, "2026-12-07", "2027-01-31").map((x) => x.slice(0, 17))).toEqual(["2026-12-25 129.34", "2027-01-25 123.32"])
  })
  it("fits a daily and a used part to the bills, and falls back on the days", () => {
    const h = home(bill("Water", 50, monthly(20), chq), template([line({ name: "Distribution", basis: "dailyAndUsage", meterID })], { meters: [meter] }))
    const bills = ([["2026-08", 30, 100], ["2026-09", 31, 180], ["2026-10", 29, 60]] as const).map(([month, days, used]) => {
      const to = d(`${month}-28`)
      return file("Water", `${month}-29`, [["Distribution", (days * 40 + used * 5) / 100]], { from: iso(Days.addDays(to, 1 - days)), to: iso(to), readings: [{ amount: used }] })
    })
    const fitted = lineOf(filed(h, ...bills), "Distribution"), two = lineOf(filed(h, ...bills.slice(0, 2)), "Distribution")
    expect([fitted.perDay, fitted.perUnit]).toEqual([40, 5])
    expect([two.perDay, two.perUnit]).toEqual([Math.round((31 * 40 + 900) / 31 * 1e4) / 1e4, 0])
  })
  it("leaves a template that doesn't follow its bills alone", () => {
    const h = brightPower(), still = { ...h, billing: h.billing.map((b) => ({ ...b, template: { ...b.template!, followsBills: false } })) }
    expect(billerOf(filed(still, november())).template).toEqual(billerOf(still).template)
  })
  it("IM-91: a tax keeps the rate nearer what it was, the lines' own on a tie", () => {
    expect([taxRate(0.09, 0.05, 0.13), taxRate(0, 0.075, 0.05), taxRate(0, 0.05, undefined), taxRate(0.05, undefined, undefined)]).toEqual([0.05, 0.05, 0.05, undefined])
  })
})

/** Power, paid on the 15th, whose first bill was $100.00 and 5% GST. */
const power = (more: Partial<ScheduledItem> = { category: utilities }, lines: Partial<BillTemplateLine> = {}) => filed(
  home(bill("Power", 105, monthly(15), chq, { matchText: ["power co"], ...more }), template([line({ name: "Energy", basis: "fixed", ...lines }), line({ name: "GST", basis: "tax", rate: 0.05, ...lines })])),
  file("Power", "2026-10-20", [["Energy", 100], ["GST", 5]]))
const powerBill = (energy: number, gst: number, extra: ReadonlyArray<FileLine> = []) => file("Power", "2026-11-20", [["Energy", energy], ...extra, ["GST", gst]])
const statement = (...rows: ReadonlyArray<readonly [day: string, dollars: number]>) =>
  `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n${rows.map(([day, n]) => `"CHQ-1",${day.slice(5, 7)}/${day.slice(8)}/${day.slice(0, 4)},"POWER CO PAYMENT",,${n},,`).join("\n")}\n`
const paidRow = (h: Household, i = 0) => register(h.ledger)[i]!
const about = (h: Household, i = 0) => {
  const { amount, category, parts, posting: { needsReview, settles } } = paidRow(h, i)
  return { amount: amount / 100, for: settles?.nominal && iso(settles.nominal), isFiled: category === utilities, waits: needsReview === true, lines: parts.filter((p) => p.line).map((p) => [p.line!.name, p.amount / 100]) }
}

describe("a one-off fee", () => {
  it("IM-90: leaves the tax's rate, and later estimates, as they were", () => {
    const { h, says } = bringIn(power(), powerBill(100, 7.5, [["Reconnection fee", 50]]))
    expect(says).toContain("Not on the template: Reconnection fee.")
    expect(lineOf(h, "GST").rate).toBe(0.05)
    expect(expected(h, "2026-12-05", "2027-02-28")).toEqual(["2026-12-15 157.5 Bill of Nov 20, 2026", "2027-01-15 105 Estimate", "2027-02-15 105 Estimate"])
  })
})

describe("the payment a bill is for", () => {
  it("is the first due on or after the day on it, the last day of a short month too", () => {
    const h = home(bill("Water", 40, monthly(31), chq), template([line({ name: "Service", basis: "fixed" })]))
    const paidOn = (date: string) => expected(filed(h, file("Water", date, [["Service", 42]])), "2026-10-31", "2026-12-31").filter((x) => x.includes("Bill of")).map((x) => x.slice(0, 10))
    expect([paidOn("2026-11-30"), paidOn("2026-12-01"), paidOn("2026-11-02")]).toEqual([["2026-11-30"], ["2026-12-31"], ["2026-11-30"]])
  })
  it("is the later one's when two fall on it, and both count for the month's use", () => {
    const h = filed(brightPower(), november(), file("Bright Power", "2026-11-20", [["Energy", 80, { quantity: 800 }]]))
    expect(expected(h, "2026-11-21", "2026-11-30")).toEqual(["2026-11-25 80 Bill of Nov 20, 2026"])
    expect(usage(h)[10]).toBe(720)
  })
  it("a bill that came never grows with prices, and an estimate does", () => {
    const h = power({ rises: { rate: 0.1, from: d("2026-01-01") } })
    expect(expected(h, "2026-11-01", "2027-01-31")).toEqual(["2026-11-15 105 Bill of Oct 20, 2026", "2026-12-15 105 Estimate", "2027-01-15 115.5 Estimate"])
    // A price from a bill rises from that bill's year: what it went up by before is in it already.
    const later = power({ rises: { rate: 0.1, from: d("2024-01-01") } })
    expect(expected(later, "2026-11-01", "2027-01-31")).toEqual(["2026-11-15 105 Bill of Oct 20, 2026", "2026-12-15 105 Estimate", "2027-01-15 115.5 Estimate"])
    // One with only a fee of its own says nothing of the prices.
    const fee = filed(h, file("Power", "2027-01-02", [["Reconnection fee", 50]]))
    expect(expected(fee, "2027-02-01", "2027-02-28")).toEqual(["2027-02-15 115.5 Estimate"])
    expect(riseWords(later, later.scheduling.items[0]!, d("2026-12-01"))).toMatch(/^Up each January 1 in the forecast: \$272 in 2036, /)
  })
})

describe("a payment that's here already when its bill comes", () => {
  it("IM-95: one too far from the estimate is matched, and split", () => {
    const h = bringIn(power(), statement(["2026-12-11", 157.5])).h
    expect(about(h)).toMatchObject({ for: undefined, waits: true })
    const { h: after, says } = bringIn(h, powerBill(150, 7.5))
    expect(says).toBe("bill.json: Power bill of $157.50 dated Nov 20, 2026. Also matched the Dec 11, 2026 payment from Chq to this bill and split it into the bill's 2 lines.")
    expect(about(after)).toEqual({ amount: -157.5, for: "2026-12-15", isFiled: true, waits: false, lines: [["Energy", -150], ["GST", -7.5]] })
    expect(expected(after, "2026-12-12", "2026-12-31")).toEqual([])
    expect(balanceOn(after.ledger, paidRow(after).account, d("2026-12-12"))).toBe(balanceOn(h.ledger, paidRow(h).account, d("2026-12-12")))
  })
  it("one that's only near the bill's amount is matched and left whole", () => {
    const { h, says } = bringIn(bringIn(power(), statement(["2026-12-11", 160])).h, powerBill(150, 7.5))
    expect(says).toContain("Also matched the Dec 11, 2026 payment from Chq to this bill. It was $160.00, not the bill's $157.50, so it's left as it is.")
    expect(about(h)).toEqual({ amount: -160, for: "2026-12-15", isFiled: true, waits: false, lines: [] })
  })
  it("IM-97: lines that each have a category are enough to file it", () => {
    const h = bringIn(power({}, { categoryID: utilities }), statement(["2026-12-11", 157.5])).h
    expect(about(h).waits).toBe(true)
    const after = bringIn(h, powerBill(150, 7.5)).h
    expect([about(after).waits, paidRow(after).parts.map((p) => p.category)]).toEqual([false, [utilities, utilities]])
  })
  it("one matched already takes the lines when it's the same amount, once", () => {
    const h = bringIn(power(), statement(["2026-12-11", 110.25])).h
    expect(about(h)).toMatchObject({ for: "2026-12-15", lines: [] })
    const { h: after, says } = bringIn(h, powerBill(105, 5.25))
    expect(says).toContain("Also split the Dec 11, 2026 payment from Chq into the bill's 2 lines.")
    expect(about(after).lines).toEqual([["Energy", -105], ["GST", -5.25]])
    expect(bringIn(after, powerBill(105, 5.25)).says).toBe("bill.json: Power bill of $110.25 dated Nov 20, 2026, replacing the copy with that date.")
    expect(bringIn(h, powerBill(100, 5)).says).toContain("The Dec 11, 2026 payment from Chq was $110.25, not the bill's $105.00, so it's left as it is.")
  })
  it("one the app recorded from the estimate is corrected, and the balance with it", () => {
    const h = power({ category: utilities, recordsItselfFrom: d("2026-12-01") }), on = d("2026-12-15"), itself = recordWhatsDue(h, on, fresh())!
    const recorded = then(h, itself.command)
    expect(about(recorded)).toEqual({ amount: -105, for: "2026-12-15", isFiled: true, waits: false, lines: [["Energy", -100], ["GST", -5]] })
    const { h: after, says } = bringIn(recorded, powerBill(140, 7), "2026-12-16")
    expect(says).toContain("Also corrected the Dec 15, 2026 payment from Chq, which was recorded from the estimate: $105.00 → $147.00, split into the bill's lines.")
    expect(about(after)).toMatchObject({ amount: -147, lines: [["Energy", -140], ["GST", -7]] })
    expect(balanceOn(after.ledger, paidRow(after).account, on)).toBe($(4853))
  })
  it("one the app recorded is someone's own once they typed what it came to, or did it over", () => {
    const h = power({ category: utilities, recordsItselfFrom: d("2026-12-01") }), on = d("2026-12-15"), recorded = then(h, recordWhatsDue(h, on, fresh())!.command)
    const retyped = (more: Partial<TypedIn>) => {
      const told = openTransaction(recorded, paidRow(recorded).row)!
      return then(recorded, Result.getOrThrow(changeTransaction(recorded, told, { ...told.typed, ...more }, on, fresh())).command)
    }
    expect(about(bringIn(retyped({ amount: $(120), lines: [] }), powerBill(140, 7), "2026-12-16").h).amount).toBe(-120)
    expect(about(bringIn(retyped({ memo: "Paid online" }), powerBill(140, 7), "2026-12-16").h).amount).toBe(-147)
  })
  it("one a person marked as paid keeps the amount it was", () => {
    const h = power(), item = householdForecast(h, d("2026-12-15")).items.find((i) => i.source.kind === "scheduled")!
    const paid = then(h, Result.getOrThrow(markAsDone(h, item, d("2026-12-15"), fresh())).command)
    expect(about(paid).lines).toEqual([["Energy", -100], ["GST", -5]])
    const { h: after, says } = bringIn(paid, powerBill(140, 7), "2026-12-16")
    expect([about(after).amount, says.includes("so it's left as it is")]).toEqual([-105, true])
  })
  it("IM-96: one near the day it was moved to is matched, the nearest first, and not one that far from its own", () => {
    const base = power(), move = (h: Household) => then(h, { domain: "scheduling", command: { kind: "movePayment", item: h.scheduling.items[0]!.id, nominal: d("2026-12-15"), to: d("2027-01-10"), today: d("2026-12-07") } })
    const matched = (h: Household, ...rows: ReadonlyArray<readonly [string, number]>) => {
      const after = bringIn(bringIn(h, statement(...rows), "2027-01-10").h, powerBill(150, 7.5), "2027-01-10").h
      return register(after.ledger).filter((r) => r.posting.settles?.nominal === d("2026-12-15")).map((r) => iso(r.day))
    }
    expect(matched(move(base), ["2027-01-08", 157.5])).toEqual(["2027-01-08"])
    expect(matched(base, ["2027-01-08", 157.5])).toEqual([])
    expect(matched(move(base), ["2026-12-11", 157.5], ["2027-01-09", 157.5])).toEqual(["2027-01-09"])
  })
})

describe("what someone said of a payment", () => {
  const itself = () => {
    const h = power({ category: utilities, recordsItselfFrom: d("2026-12-01") }), on = d("2026-12-15")
    return { h: then(h, recordWhatsDue(h, on, fresh())!.command), on }
  }
  it("stays when its bill comes with the same total, or comes again", () => {
    const h = filed(bringIn(power(), statement(["2026-12-11", 110.25])).h, powerBill(105, 5.25)), told = openTransaction(h, paidRow(h).row)!
    const own = told.typed.lines!.map((l, i) => ({ ...l, line: { ...l.line, name: ["Heating", "Tax"][i]! } }))
    const edited = then(h, Result.getOrThrow(changeTransaction(h, told, { ...told.typed, lines: own }, d("2026-12-12"), fresh())).command)
    const { h: after, says } = bringIn(edited, powerBill(104, 6.25))
    expect(says).toContain("What you wrote for the Dec 11, 2026 payment from Chq is left as it is.")
    expect(about(after).lines).toEqual([["Heating", -105], ["Tax", -5.25]])
  })
  it("stays whole when the bank has it too, once its lines were taken off", () => {
    const h = filed(power(), powerBill(100, 5)), [item] = householdForecast(h, d("2026-12-12"), { through: d("2026-12-31") }).items.filter((i) => i.source.kind === "scheduled")
    const paid = then(h, Result.getOrThrow(markAsDone(h, item!, d("2026-12-15"), fresh())).command), told = openTransaction(paid, paidRow(paid).row)!
    expect(about(paid).lines).toHaveLength(2)
    const whole = then(paid, Result.getOrThrow(changeTransaction(paid, told, { ...told.typed, lines: [] }, d("2026-12-15"), fresh())).command)
    const { h: after } = bringIn(whole, statement(["2026-12-16", 105]), "2026-12-17")
    expect(register(after.ledger)).toHaveLength(1)
    expect(about(after)).toEqual({ amount: -105, for: "2026-12-15", isFiled: true, waits: false, lines: [] })
  })
  it("doesn't matter to one from an estimate that credits left nothing to pay of", () => {
    const { h, on } = itself(), { h: after, says } = bringIn(h, powerBill(100, 5, [["Rebate", -105]]), "2026-12-16")
    expect(says).toContain("$105.00 → $0.00")
    expect(about(after)).toMatchObject({ amount: 0, for: "2026-12-15" })
    expect(balanceOn(after.ledger, paidRow(after).account, on)).toBe($(5000))
    // One that gives money back is no payment of it.
    expect(about(bringIn(h, powerBill(100, 5, [["Rebate", -205]]), "2026-12-16").h).amount).toBe(-105)
  })
  it("a rule filed is looked at once the bill says what it was", () => {
    const h = bringIn(power(), statement(["2026-12-11", 157.5])).h
    const byRule: Household = { ...h, ledger: { ...h.ledger, entries: h.ledger.entries.map((e) => "postings" in e ? { ...e, postings: e.postings.map((p) => {
      if (p.to !== "account" || !p.needsReview) return p
      const { needsReview: _, ...rest } = p
      return { ...rest, awaitingReview: true }
    }) } : e) } }
    expect(paidRow(byRule).posting.awaitingReview).toBe(true)
    expect(paidRow(bringIn(byRule, powerBill(150, 7.5)).h).posting.awaitingReview).toBeUndefined()
  })
})

describe("a bill paid from an RRSP, which the bank keeps tax from", () => {
  const recorded = (category: CategoryId | undefined) => {
    const h = power({ ...(category === undefined ? {} : { category }), recordsItselfFrom: d("2026-12-01") })
    const rrsp: Household = { ...h, ledger: { ...h.ledger, accounts: h.ledger.accounts.map((a) => ({ ...a, kind: "investment", registration: "rrsp" })) } }
    return then(rrsp, recordWhatsDue(rrsp, d("2026-12-15"), fresh())!.command)
  }
  const partsOf = (h: Household) => paidRow(h).parts.map((p) => [p.line?.name, p.amount / 100, h.ledger.categories.find((c) => c.id === p.category)?.name])
  const both = [["as a category", utilities], ["without a category", undefined]] as const
  it.each(both)("keeps what left the fund when the bill is what was expected, or comes again, %s", (_, category) => {
    const h = recorded(category), before = partsOf(h)
    expect(paidRow(h).amount).toBe($(-116.67))
    expect(before.at(-1)).toEqual(["Tax withheld", -11.67, "Income tax"])
    const { h: after } = bringIn(h, powerBill(100, 5), "2026-12-16"), again = bringIn(after, powerBill(100, 5), "2026-12-16")
    expect(partsOf(after).map(([name, amount]) => [name, amount])).toEqual([["Energy", -100], ["GST", -5], ["Tax withheld", -11.67]])
    expect(partsOf(after).at(-1)).toEqual(before.at(-1))
    expect(again.says).toBe("bill.json: Power bill of $105.00 dated Nov 20, 2026, replacing the copy with that date.")
    expect([paidRow(again.h).amount, partsOf(again.h)]).toEqual([$(-116.67), partsOf(after)])
    expect(balanceOn(again.h.ledger, paidRow(again.h).account, d("2026-12-16"))).toBe($(4883.33))
  })
  it.each(both)("knows the tax in a file from before that was a line, %s", (_, category) => {
    const { h } = bringIn(recorded(category), powerBill(100, 5), "2026-12-16"), row = paidRow(h).row
    const older: Household = { ...h, ledger: { ...h.ledger, entries: h.ledger.entries.map((e) => (e.kind !== "recorded" || !e.postings.some((p) => p.to === "account" && p.row === row) ? e : {
      ...e, postings: e.postings.map((p) => {
        if (p.to !== "category" || p.line?.name !== "Tax withheld") return p
        const { line: _line, ...plain } = p
        return plain
      })
    })) } }
    expect(partsOf(older).at(-1)).toEqual([undefined, -11.67, "Income tax"])
    const { h: after } = bringIn(older, powerBill(90, 15), "2026-12-17"), under = category === undefined ? undefined : "Utilities"
    expect(partsOf(after)).toEqual([["Energy", -90, under], ["GST", -15, under], ["Tax withheld", -11.67, "Income tax"]])
  })
  it.each(both)("takes another bill's amount and the tax that goes with it, %s", (_, category) => {
    const { h: after, says } = bringIn(recorded(category), powerBill(171, 9), "2026-12-16")
    expect(says).toContain("$116.67 → $200.00 with the tax kept from it, split into the bill's lines.")
    const under = category === undefined ? undefined : "Utilities"
    expect(partsOf(after)).toEqual([["Energy", -171, under], ["GST", -9, under], ["Tax withheld", -20, "Income tax"]])
    expect(balanceOn(after.ledger, paidRow(after).account, d("2026-12-16"))).toBe($(4800))
  })
  it.each(both)("keeps its tax under income tax when someone changes the other lines, %s", (_, category) => {
    const h = bringIn(recorded(category), powerBill(100, 5), "2026-12-16").h, told = openTransaction(h, paidRow(h).row)!
    expect(told.typed.category).toBe(category)
    const lines = told.typed.lines!.map((l) => (l.line.name === "Energy" ? { ...l, line: { ...l.line, name: "Heating" } } : l))
    const edited = then(h, Result.getOrThrow(changeTransaction(h, told, { ...told.typed, lines }, d("2026-12-16"), fresh())).command), under = category === undefined ? undefined : "Utilities"
    expect(partsOf(edited)).toEqual([["Heating", -100, under], ["GST", -5, under], ["Tax withheld", -11.67, "Income tax"]])
    const { h: after, says } = bringIn(edited, powerBill(100, 5), "2026-12-17")
    expect(says).toContain("What you wrote for the Dec 15, 2026 payment from Chq is left as it is.")
    expect(partsOf(after)).toEqual(partsOf(edited))
  })
  it.each(both)("has nothing kept from it when credits left nothing to pay, and has again when a new copy charges after all, %s", (_, category) => {
    const { h: none } = bringIn(recorded(category), powerBill(100, 5, [["Rebate", -105]]), "2026-12-16")
    expect([paidRow(none).amount, partsOf(none).length]).toEqual([0, 3])
    const { h: after } = bringIn(none, powerBill(100, 5), "2026-12-16"), under = category === undefined ? undefined : "Utilities"
    expect(paidRow(after).amount).toBe($(-116.67))
    expect(partsOf(after)).toEqual([["Energy", -100, under], ["GST", -5, under], ["Tax withheld", -11.67, "Income tax"]])
  })
})

describe("a payment that's here twice when its bill comes", () => {
  const twice = () => {
    const h = power({ category: utilities, recordsItselfFrom: d("2026-12-01") })
    const recorded = then(h, recordWhatsDue(h, d("2026-12-15"), fresh())!.command)
    return bringIn(recorded, statement(["2026-12-16", 157.5]), "2026-12-17").h
  }
  it("keeps the bank's, and the estimate it was recorded from goes", () => {
    const h = twice()
    expect(register(h.ledger)).toHaveLength(2)
    const { h: after, says } = bringIn(h, powerBill(150, 7.5), "2026-12-17")
    expect(says).toBe("bill.json: Power bill of $157.50 dated Nov 20, 2026. Also matched the Dec 16, 2026 payment from Chq to this bill and split it into the bill's 2 lines. It takes the place of the $105.00 recorded from the estimate.")
    expect(register(after.ledger)).toHaveLength(1)
    expect(about(after)).toEqual({ amount: -157.5, for: "2026-12-15", isFiled: true, waits: false, lines: [["Energy", -150], ["GST", -7.5]] })
    expect(balanceOn(after.ledger, paidRow(after).account, d("2026-12-17"))).toBe($(4842.5))
    expect(expected(after, "2026-12-17", "2026-12-31")).toEqual([])
    expect(recordWhatsDue(after, d("2026-12-17"), fresh())?.recorded).toBe(0)
  })
  it("keeps the bank's whole when it isn't what the bill charged, and the estimate still goes", () => {
    const h = power({ category: utilities, recordsItselfFrom: d("2026-12-01") }), recorded = then(h, recordWhatsDue(h, d("2026-12-15"), fresh())!.command)
    const { h: after, says } = bringIn(bringIn(recorded, statement(["2026-12-16", 160]), "2026-12-17").h, powerBill(150, 7.5), "2026-12-17")
    expect(says).toContain("Also matched the Dec 16, 2026 payment from Chq to this bill. It was $160.00, not the bill's $157.50, so it's left as it is. It takes the place of the $105.00 recorded from the estimate.")
    expect(register(after.ledger)).toHaveLength(1)
    expect(about(after)).toMatchObject({ amount: -160, for: "2026-12-15", lines: [] })
  })
  it("a bank's own is never taken away for another", () => {
    const h = twice(), [a, b] = register(h.ledger).toSorted((a, b) => a.day - b.day)
    const adjustments = [1, 2, 3].map(() => id() as EntryId)
    expect(Result.isFailure(change(h, { domain: "ledger", command: { kind: "billRow", row: a!.row, replaces: b!.row, adjustments } }))).toBe(true)
  })
  it("only what the app wrote down from the estimate is taken away, not what a person says was paid", () => {
    const h = power({ category: utilities, recordsItselfFrom: d("2026-12-01") }), recorded = then(h, recordWhatsDue(h, d("2026-12-15"), fresh())!.command)
    const both = bringIn(recorded, statement(["2026-12-16", 160]), "2026-12-17").h, rows = register(both.ledger)
    const bank = rows.find((r) => r.amount === $(-160))!, estimate = rows.find((r) => r !== bank)!
    const taking = (from: Household) => change(from, { domain: "ledger", command: { kind: "billRow", row: bank.row, replaces: estimate.row, adjustments: [1, 2, 3].map(() => id() as EntryId) } })
    expect(Result.isSuccess(taking(both))).toBe(true)
    const said = taking({ ...both, ledger: { ...both.ledger, entries: both.ledger.entries.map((e) => (e.kind !== "recorded" ? e : {
      ...e, postings: e.postings.map((p) => {
        if (p.to !== "account") return p
        const { isEstimated: _, ...rest } = p
        return rest
      })
    })) } })
    expect(Result.isFailure(said) && said.failure.message).toBe("That payment wasn't recorded from an estimate, so it stays.")
  })
})

describe("taking a bill off again", () => {
  it("works the template out from the others, and refuses one that isn't there", () => {
    const h = filed(brightPower(), november(), december()), [first, second] = billerOf(h).received!, item = billerOf(h).item
    const without = then(h, { domain: "billing", command: { kind: "removeBill", item, bill: second!.id } })
    expect([billerOf(without).received, lineOf(without, "Energy").perUnit]).toEqual([[first], 10])
    const again = change(without, { domain: "billing", command: { kind: "removeBill", item, bill: second!.id } })
    expect(Result.isFailure(again) && again.failure.message).toBe("That bill isn't there any more.")
  })
})

describe("a payment that comes after its bill", () => {
  it("takes the bill's lines to the cent, and stays whole otherwise", () => {
    const h = filed(power(), powerBill(150, 7.5))
    expect(about(bringIn(h, statement(["2026-12-11", 157.5])).h)).toEqual({ amount: -157.5, for: "2026-12-15", isFiled: true, waits: false, lines: [["Energy", -150], ["GST", -7.5]] })
    expect(about(bringIn(h, statement(["2026-12-11", 160])).h)).toMatchObject({ for: "2026-12-15", lines: [] })
  })
})

const lineNames = ["Liability", "Accident benefits", "Collision", "Endorsement"]
const yearly = (month: number, day: number): Recurrence => ({ kind: "yearly", month, on: { kind: "day", day } })
const insurer = (recurrence: Recurrence = yearly(9, 15), start = "2026-07-20", lines: Partial<BillTemplateLine> = {}) =>
  home(bill("Prairie Shield Auto", 636, { ...monthly(1), recurrence, start: d(start) }, chq, { category: utilities }), template(lineNames.map((name) => line({ name, basis: "fixed", ...(name === "Endorsement" ? lines : {}) }))))
const policy = (date: string, from: string, to: string, amounts: ReadonlyArray<number>) =>
  file("Prairie Shield Auto", date, amounts.map((amount, i) => [lineNames[i]!, amount]), { from, to })
const first = policy("2026-07-20", "2026-09-15", "2027-09-15", [390, 146, 84, 16]), renewal = policy("2027-07-20", "2027-09-15", "2028-09-15", [410, 154, 90, 18])
const at = (h: Household, on: string, ...texts: ReadonlyArray<string>) => texts.reduce((so, text) => bringIn(so, text, on).h, h)
const due = (h: Household, today: string, through: string) => expected(h, today, through).map((x) => x.replace(/ (Bill|Estimate).*/, ""))
const recurrenceOf = (h: Household) => h.scheduling.items[0]!.schedule.recurrence

describe("a bill paid once for a term", () => {
  it("IM-92: is all due on its day", () => {
    const h = at(insurer(), "2026-07-25", first)
    expect(due(h, "2026-07-25", "2028-12-31")).toEqual(["2026-09-15 636", "2027-09-15 636", "2028-09-15 636"])
  })
  it("a renewal is a new price for all of it, on the day its term starts", () => {
    const h = at(at(insurer(), "2026-07-25", first), "2027-07-25", renewal)
    expect(billerOf(h).template!.lines.map((l) => l.fixed)).toEqual([41_000, 15_400, 9_000, 1_800])
    expect(recurrenceOf(h)).toEqual(yearly(9, 15))
    const { h: moved, says } = bringIn(h, policy("2028-08-20", "2028-10-01", "2029-10-01", [410, 154, 90, 18]), "2028-08-25")
    expect(recurrenceOf(moved)).toEqual(yearly(10, 1))
    expect(says).toBe("bill.json: Prairie Shield Auto bill of $672.00 dated Aug 20, 2028. It's due on Oct 1, 2028 now, when its term starts, and the ones after it keep to that.")
    expect(due(moved, "2028-08-25", "2029-12-31")).toEqual(["2028-10-01 672", "2029-10-01 672"])
  })
  it("one for part of a term is scaled up to a whole one", () => {
    const h = at(insurer(), "2028-03-02", first, renewal, policy("2028-03-01", "2028-03-15", "2028-09-15", [205, 77, 45, 9]))
    expect([lineOf(h, "Liability").fixed, recurrenceOf(h)]).toEqual([40_666, yearly(9, 15)])
  })
  it("IM-93: one misread as starting in the year 9998 moves nothing", () => {
    const h = at(insurer(), "2027-07-25", first, policy("2027-07-20", "9998-10-01", "9999-10-01", [410, 154, 90, 18]))
    expect([recurrenceOf(h), billerOf(h).received!.length]).toEqual([yearly(9, 15), 2])
  })
  it("a payment recorded for the old day stays that term's, also across the new year", () => {
    const paid = (h: Household, on: string) => {
      const item = householdForecast(h, d(on)).items.find((i) => i.source.kind === "scheduled")!
      return then(h, Result.getOrThrow(markAsDone(h, item, d(on), fresh())).command)
    }
    const h = at(paid(at(insurer(), "2026-07-25", first), "2026-09-15"), "2026-09-16", policy("2026-09-16", "2026-09-17", "2027-09-17", [390, 146, 84, 16]))
    expect([about(h).for, due(h, "2026-09-18", "2027-10-18")]).toEqual(["2026-09-17", ["2027-09-17 636"]])
    const winter = at(insurer(yearly(12, 31), "2026-11-20"), "2026-11-21", policy("2026-11-20", "2026-12-31", "2027-12-31", [390, 146, 84, 16]))
    const after = at(paid(winter, "2026-12-31"), "2027-01-01", policy("2027-01-01", "2027-01-05", "2028-01-05", [390, 146, 84, 16]))
    expect([about(after).for, due(after, "2027-01-02", "2028-02-02")]).toEqual(["2027-01-05", ["2028-01-05 636"]])
  })
  it("the terms before a quarterly renewal keep their payments, and none appears before the first", () => {
    const quarterly: Recurrence = { kind: "everyMonths", months: 3, anchor: d("2026-09-15") }, amounts = [97.5, 36.5, 21, 4]
    const start = () => at(insurer(quarterly, "2026-09-15"), "2026-09-02", policy("2026-09-01", "2026-09-15", "2026-12-15", amounts))
    const datesOf = (h: Household) => due(h, "2026-08-01", "2027-03-31").map((x) => x.slice(0, 10))
    expect(datesOf(at(start(), "2026-12-02", policy("2026-12-01", "2026-12-20", "2027-03-20", amounts)))).toEqual(["2026-09-20", "2026-12-20", "2027-03-20"])
    expect(datesOf(at(start(), "2026-11-26", policy("2026-11-25", "2026-12-10", "2027-03-10", amounts)))).toEqual(["2026-09-10", "2026-12-10", "2027-03-10"])
  })
  it("two moves don't reach back a term each time", () => {
    const quarterly: Recurrence = { kind: "everyMonths", months: 3, anchor: d("2026-09-15") }, amounts = [97.5, 36.5, 21, 4]
    const h = at(insurer(quarterly, "2026-09-15"), "2026-09-02", policy("2026-09-01", "2026-09-15", "2026-12-15", amounts))
    const four = { ...h, scheduling: { items: h.scheduling.items.map((i) => ({ ...i, schedule: { ...i.schedule, end: { kind: "after" as const, count: 4 } } })) } }
    const after = at(at(four, "2026-12-02", policy("2026-12-01", "2026-12-20", "2027-03-20", amounts)), "2027-03-02", policy("2027-03-01", "2027-03-25", "2027-06-25", amounts))
    expect(due(after, "2026-08-01", "2028-01-01").map((x) => x.slice(0, 10))).toEqual(["2026-09-25", "2026-12-25", "2027-03-25", "2027-06-25"])
  })
  it("a line that ends is left off payments after its last day", () => {
    const h = at(insurer(undefined, undefined, { ends: d("2027-08-31") }), "2026-07-25", first)
    expect(due(h, "2026-07-25", "2027-12-31")).toEqual(["2026-09-15 636", "2027-09-15 620"])
  })
})

describe("on Scheduled", () => {
  it("each date has what its bill or the estimate says, and a month counts the average", () => {
    const h = filed(power(), powerBill(150, 7.5)), [item] = h.scheduling.items
    // Energy averages $125.00 over the two bills.
    expect(scheduledDetails(h, item!, d("2026-12-07")).dates.slice(0, 3).map((x) => [iso(x.nominal), x.amount])).toEqual([["2026-12-15", 15_750], ["2027-01-15", 13_125], ["2027-02-15", 13_125]])
    expect(scheduledList(h, d("2026-12-07")).outEachMonth).toBe(13_125)
  })
  it("deleting it takes its bills along", () => {
    const h = power()
    expect(then(h, { domain: "scheduling", command: { kind: "removeItems", items: [h.scheduling.items[0]!.id] } }).billing).toEqual([])
  })
})
