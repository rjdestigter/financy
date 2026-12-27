import { mkdir, mkdtemp, readdir, readFile, stat, symlink, truncate, writeFile } from "node:fs/promises"
import { homedir, tmpdir } from "node:os"
import { join } from "node:path"
import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { callTool } from "../src/application/assistant/calling.ts"
import { attachDocument, removeBreakdown } from "../src/application/bills/changing.ts"
import { billersHere } from "../src/application/bills/history.ts"
import { keptAs } from "../src/application/documents.ts"
import { outlook } from "../src/application/household-forecast.ts"
import { itemOf } from "../src/application/scheduled.ts"
import type { ToolName } from "../src/contexts/assistance/index.ts"
import { paymentDays } from "../src/contexts/billing/index.ts"
import { change, type Household, schedulingFacts } from "../src/contexts/household/index.ts"
import { unsound } from "../src/contexts/ledger/index.ts"
import { documentsFolder } from "../src/infrastructure/documents-folder.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { Days, type Moment, type PartId } from "../src/shared-kernel/index.ts"
import { allowing, call, shown } from "./support/assistant.ts"
import { d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* Bills an assistant read, and billers set up from one, as the Mac app's own checks have them. Everything is made up. */

const does = (h: Household, tool: ToolName, sent: object, today = "2026-08-01") => {
  const done = call(h, tool, sent, today)
  expect(done.ok, done.text).toBe(true)
  expect(unsound(done.h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(done.h))).household).toEqual(done.h)
  return done
}
const refused = (h: Household, tool: ToolName, sent: object, today = "2026-08-01"): string => {
  const { ok, text } = call(h, tool, sent, today)
  expect(ok, text).toBe(false)
  expect(text).toMatch(/Nothing was (added|changed)\.$/)
  return text
}
const of = (h: Household, name: string) => {
  const item = h.scheduling.items.find((i) => i.name === name)!, biller = h.billing.find((b) => b.item === item.id)!, due = paymentDays(biller.received ?? [], item.schedule, schedulingFacts(h).calendar)
  return { item, biller, lines: biller.template!.lines, bills: biller.received ?? [], due: (biller.received ?? []).map((b) => Days.toIso(due.get(b.id)!)) }
}

const names = ["Liability", "Accident benefits", "Collision", "Endorsement"]
const termBill = (date: string, from: string, to: string, amounts: ReadonlyArray<number>) =>
  ({ date, from, to, total: amounts.reduce((sum, a) => sum + a, 0), lines: amounts.map((amount, i) => ({ name: names[i], amount })) })
const insurer = (more: object = { frequency: "yearly", paymentDate: "2026-09-15" }) => ({
  name: "Prairie Shield Auto", account: "Everyday Chequing", category: "Irregular › Insurance", matchText: ["prairie shield"], lines: names.map((name) => ({ name, charged: "fixed" })),
  firstBill: termBill("2026-07-20", "2026-09-15", "2027-09-15", [390, 146, 84, 16]), ...more
})
const renewal = (...bill: Parameters<typeof termBill>) => ({ biller: "Prairie Shield Auto", ...termBill(...bill) })

const water = (more: object = {}) => ({
  name: "Bow River Water", account: "Everyday Chequing", category: "Utilities", paymentDay: 20, lines: [{ name: "Service", charged: "fixed" }],
  firstBill: { date: "2026-07-02", from: "2026-06-01", to: "2026-06-30", lines: [{ name: "Service", amount: 40 }], total: 40 }, ...more
})
const phone = {
  name: "Northline", account: "Everyday Chequing", category: "Utilities", paymentDay: 20, meters: [{ name: "Data", unit: "GB" }],
  lines: [{ name: "Internet 500", charged: "fixed" }, { name: "Promo credit", charged: "fixed", ends: "2027-06-30" }, { name: "Overage", charged: "usage", meter: "Data" }, { name: "GST", charged: "tax" }],
  firstBill: {
    date: "2026-11-05", from: "2026-11-05", to: "2026-12-04", readings: [{ meter: "Data", amount: 100 }], total: 84,
    lines: [{ name: "Internet 500", amount: 95 }, { name: "Promo credit", amount: -20 }, { name: "Overage", amount: 5 }, { name: "GST", amount: 4 }]
  }
}

describe("setting up a biller", () => {
  it("works out how each line is charged from the first bill, and files that too", () => {
    const { h, text, did } = does(demo(), "set_up_biller", phone, "2026-12-05"), { biller: { template }, bills, item, lines } = of(h, "Northline")
    expect(item).toMatchObject({ matchText: ["northline"], amount: { kind: "fixed", amount: 8400 }, isEstimate: false, schedule: { recurrence: { kind: "monthly", on: { kind: "day", day: 20 } } } })
    expect(bills).toHaveLength(1)
    expect(lines.map((l) => [l.fixed, l.perUnit, l.rate, l.isUsage])).toEqual([[9500, 0, 0, false], [-2000, 0, 0, false], [0, 5, 0, true], [0, 0, 0.05, false]])
    expect(lines[1]!.ends).toBe(d("2027-06-30"))
    expect(template!.meters[0]!.usage).toEqual(Array(12).fill(100))
    expect(text).toBe([
      "Set up Northline, paid from Everyday Chequing on the 20th, with 4 lines, and filed the Nov 5, 2026 bill ($84.00).",
      "Rates from that bill: Internet 500 $95.00; Promo credit −$20.00; Overage 5¢/GB; GST 5%.",
      "Use is the same every month until more bills arrive; each new bill refines the seasons and rates.",
      "Estimate for the next bill: $84.00."
    ].join("\n"))
    expect(did).toBe("set up Northline and filed its Nov 5, 2026 bill.")
    // The next one: more used, and the estimate follows.
    const next = does(h, "add_bill", {
      biller: "northline", date: "2026-12-05", from: "2026-12-05", to: "2027-01-04", readings: [{ amount: 160 }], total: 87.15,
      lines: [{ name: "Internet 500", amount: 95 }, { name: "Promo credit", amount: -20 }, { name: "Overage", amount: 8 }, { name: "GST", amount: 4.15 }]
    }, "2026-12-05")
    expect(of(next.h, "Northline").bills).toHaveLength(2)
    expect(next.text).toContain("Filed the Northline bill dated Dec 5, 2026: $87.15.")
    expect(next.text).toContain("(was $84.00)")
    expect(next.did).toBe("filed the Northline bill dated Dec 5, 2026 ($87.15).")
    expect(refused(h, "set_up_biller", phone, "2026-12-05")).toBe("Northline is already set up with a bill template; use add_bill for its bills. Nothing was changed.")
  })

  it("adds the template to an item set up by hand, which keeps its account, days and category", () => {
    const h = demo(), was = h.scheduling.items.find((i) => i.name === "Netflix")!
    const { h: after, text } = does(h, "set_up_biller", { name: "netflix", lines: [{ name: "Plan", charged: "fixed" }], firstBill: { date: "2026-11-20", lines: [{ name: "Plan", amount: 23 }], total: 23 } }, "2026-12-05")
    expect(of(after, "Netflix")).toMatchObject({ item: was, bills: [{}] })
    expect(text).toContain("Added a bill template to your existing scheduled item Netflix (its account, dates and category are unchanged): paid from ")
    // One that had a template before keeps its old bills' lines, so it isn't given another.
    const gone = Result.getOrThrow(change(after, Result.getOrThrow(removeBreakdown(after, billersHere(after).find((b) => b.item.id === was.id)!)).command))
    expect(refused(gone, "set_up_biller", { name: "Netflix", lines: [{ name: "Plan", charged: "fixed" }], firstBill: { date: "2026-11-20", lines: [{ name: "Plan", amount: 23 }], total: 23 } })).toContain("The user can bring it back on the Bills screen")
  })

  it("a yearly one is due when its term starts, at what the term costs", () => {
    const { h, text } = does(demo(), "set_up_biller", insurer()), { due, item, lines } = of(h, "Prairie Shield Auto")
    expect(item.schedule).toMatchObject({ recurrence: { kind: "yearly", month: 9, on: { kind: "day", day: 15 } }, start: d("2026-09-15") })
    expect(due).toEqual(["2026-09-15"])
    expect(lines.map((l) => l.fixed)).toEqual([39_000, 14_600, 8_400, 1_600])
    expect(text).toContain("paid from Everyday Chequing yearly (this bill is due Sep 15, 2026; the next Sep 15, 2027), with 4 lines")
    expect(text).toContain("Estimate for the next bill: $636.00.")
    const listed = shown(h, "get_finance_context", {}, "2026-08-01").billers as ReadonlyArray<{ readonly name: string }>
    expect(listed.find((b) => b.name === "Prairie Shield Auto")).toMatchObject({ frequency: "yearly", nextDue: "2026-09-15" })
    // The whole of it on the 15th of September each year, and nothing in the other months. The balances here are from December 2026, which covers the first.
    const ahead = outlook(h, d("2026-08-01")).items.filter((i) => itemOf(h, i) === item.id).slice(0, 3)
    expect(ahead.map((i) => [Days.toIso(i.day), i.amount])).toEqual(["2027-09-15", "2028-09-15", "2029-09-15"].map((on) => [on, -63_600]))
    expect(shown(allowing(h, { reading: true }), "get_budget", { month: "2026-08" }, "2026-08-01").termBills).toContainEqual(expect.objectContaining({ name: "Prairie Shield Auto", due: "2026-09-15", amount: 636, monthsInTerm: 12, monthlySetAside: 53, frequency: "yearly" }))
  })

  it.each([
    [{ frequency: "yearly", paymentDay: 15 }, "A yearly bill takes paymentDate (yyyy-mm-dd, the first payment), not paymentDay. Nothing was changed."],
    [{ frequency: "yearly" }, "A yearly bill needs paymentDate"],
    [{ frequency: "yearly", paymentDate: "2099-01-01" }, "`paymentDate` is more than 50 years from today"],
    [{ frequency: "yearly", paymentDate: "100000000-01-01" }, "`paymentDate` should be a date"],
    [{ frequency: "quarterly", paymentDate: "2026-09-31" }, "`paymentDate` should be a date like 2026-12-15."],
    [{ frequency: "monthly", paymentDay: 15, paymentDate: "2026-09-15" }, "paymentDate is for a quarterly, semiannual or yearly bill"],
    [{ frequency: "weekly", paymentDay: 15 }, "`frequency` should be monthly, quarterly, semiannual or yearly"],
    [{}, "paymentDay should be a day of the month (1–31) or \"last\". Nothing was changed."],
    [{ paymentDay: 32 }, "paymentDay should be a day of the month (1–31) or \"last\". Nothing was changed."]
  ])("says when it can't be paid like that: %j", (more, says) => {
    expect(refused(demo(), "set_up_biller", insurer(more))).toContain(says)
  })

  it.each<[object, string]>([
    [{ account: "Nope" }, "No account is called “Nope”"], [{ category: "Food › Nope" }, "“Food › Nope” isn't a category the app has"], [{ category: "Salary" }, "is an income category"],
    [{ name: "Canada Child Benefit" }, "Canada Child Benefit is a scheduled income, not a bill. Nothing was changed."], [{ meters: [{ name: "Water" }] }, "Each meter needs a name and a unit."],
    [{ firstBill: undefined }, "It needs firstBill."], [{ name: " " }, "It needs a name."], [{ lines: [] }, "It needs at least one line."],
    [{ lines: [{ name: "Water", charged: "usage" }, { name: "Sewer", charged: "fixed", meter: "Sewer" }] }, "“Water” is charged by use, so it needs a meter. “Sewer” names a meter that isn't in meters."],
    [{ lines: [{ name: "Service", charged: "fixed" }, { name: "service", charged: "fixed" }] }, "Two lines have the same name; give each its own."],
    [{ lines: [{ name: "Service", charged: "fixed", ends: "2026-04-31" }] }, "`lines[0].ends` should be a date like 2026-12-15."],
    [{ firstBill: { date: "2026-02-29", lines: [{ name: "Service", amount: 40 }], total: 40 } }, "`firstBill.date` should be a date like 2026-12-15."],
    [{ firstBill: { date: "2026-07-02", lines: [{ name: "Service", amount: 40 }], total: 41 } }, "Its lines add up to $40.00, not the total of $41.00."]
  ])("refuses %j", (more, says) => {
    expect(refused(demo(), "set_up_biller", water(more))).toContain(says)
  })

  it("a monthly one is paid on its day, whatever its bill covers", () => {
    const { h } = does(demo(), "set_up_biller", water()), after = does(h, "add_bill", { biller: "Bow River Water", date: "2026-08-02", from: "2026-07-01", to: "2026-07-31", lines: [{ name: "Service", amount: 44 }], total: 44 }, "2026-08-03").h
    expect(of(h, "Bow River Water").due).toEqual(["2026-07-20"])
    expect(of(after, "Bow River Water")).toMatchObject({ due: ["2026-07-20", "2026-08-20"], item: { schedule: { recurrence: { kind: "monthly", on: { kind: "day", day: 20 } } } }, lines: [{ fixed: 4200 }] })
  })
})

describe("adding a bill", () => {
  it("a renewal pays the next term, at the new term's price", () => {
    const { h } = does(demo(), "set_up_biller", insurer()), { h: renewed, text } = does(h, "add_bill", renewal("2027-07-20", "2027-09-15", "2028-09-15", [410, 154, 90, 18]), "2027-07-25")
    expect(of(renewed, "Prairie Shield Auto")).toMatchObject({ due: ["2026-09-15", "2027-09-15"], lines: [41_000, 15_400, 9_000, 1_800].map((fixed) => ({ fixed })) })
    expect(text).toContain("It pays for the term Sep 15, 2027 to Sep 15, 2028: this bill is due Sep 15, 2027; the next Sep 15, 2028.")
    expect(text).toContain("Estimate for the next bill: $672.00 (was $636.00).")
    expect(text).toContain("Rates refitted from this bill: Accident benefits: $146.00 → $154.00; Collision: ")
    // A term that starts on another day moves the payments there.
    const moved = does(renewed, "add_bill", renewal("2028-08-20", "2028-10-01", "2029-10-01", [410, 154, 90, 18]), "2028-08-25")
    expect(of(moved.h, "Prairie Shield Auto").due).toEqual(["2026-10-01", "2027-10-01", "2028-10-01"])
    expect(moved.text).toContain("this bill is due Oct 1, 2028; the next Oct 1, 2029.")
    // Half a term isn't the price of a whole one: $205.00 × 365 / 184.
    const half = does(renewed, "add_bill", renewal("2028-03-01", "2028-03-15", "2028-09-15", [205, 77, 45, 9]), "2028-03-02")
    expect(of(half.h, "Prairie Shield Auto").lines[0]!.fixed).toBe(40_666)
  })

  const telus = (more: object = {}) => ({
    biller: "Telus", date: "2026-11-26", total: 243.5, ...more,
    lines: [{ name: "Internet 1 Gbps", amount: 85 }, { name: "Mobile, 2 lines", amount: 115 }, { name: "Phone payment", amount: 33.5 }, { name: "GST", amount: 10 }]
  })

  it("only says what was paid when it may read", () => {
    const paid = does(allowing(demo(), { changing: true }), "mark_paid", { name: "Telus", due: "2026-12-08", amount: 200, date: "2026-12-08" }, "2026-12-10").h
    const off = does(paid, "add_bill", telus(), "2026-12-10"), on = does(allowing(paid, { reading: true }), "add_bill", telus(), "2026-12-10")
    expect(off.text).toContain("The Dec 8, 2026 payment from Rewards Visa was a different amount from the bill, so it's left as it is.")
    expect(off.text).not.toContain("$200.00")
    expect(off.did).toContain("$200.00")
    expect(on.text).toContain("$200.00")
  })

  it("finds a biller by the name it's told, without the account number the app has in it", () => {
    const base = demo(), h = { ...base, scheduling: { ...base.scheduling, items: base.scheduling.items.map((i) => (i.name === "Telus" ? { ...i, name: "Telus 4021-7788 90" } : i)) } }
    const { h: after, text } = does(h, "add_bill", { ...telus(), biller: "Telus …" }, "2026-12-07"), count = ({ billing }: { readonly billing: typeof h.billing }) => billing.flatMap((b) => b.received).length
    expect(count(after)).toBe(count(h) + 1)
    expect(text).not.toContain("7788")
  })
  it("adds the template to an item by the name it's told, and to none when two are told alike", () => {
    const base = demo(), called = (names: Readonly<Record<string, string>>) => ({ ...base, scheduling: { ...base.scheduling, items: base.scheduling.items.map((i) => ({ ...i, name: names[i.name] ?? i.name })) } })
    const sent = { name: "Netflix …", lines: [{ name: "Plan", charged: "fixed" }], firstBill: { date: "2026-11-20", lines: [{ name: "Plan", amount: 23 }], total: 23 } }
    const h = called({ Netflix: "Netflix 4021-7788 90" }), { h: after, text } = does(h, "set_up_biller", sent, "2026-12-05")
    expect(after.scheduling.items).toHaveLength(h.scheduling.items.length)
    expect(text).toContain("Added a bill template to your existing scheduled item Netflix … (")
    expect(refused(called({ Netflix: "Netflix 4021-7788 90", "Gym membership": "Netflix 5021-7788 91" }), "set_up_biller", sent, "2026-12-05")).toContain("2 scheduled items are called “Netflix …” here")
  })
  it("replaces the one with its date, and says which lines the template doesn't have", () => {
    const { h, text } = does(demo(), "add_bill", telus(), "2026-12-07"), sent = telus()
    expect(text).not.toContain("replacing")
    const again = does(h, "add_bill", { ...sent, total: 248.5, lines: [...sent.lines, { name: "Late fee", amount: 5 }], note: "Late" }, "2026-12-07")
    expect(again.text).toContain("Filed the Telus bill dated Nov 26, 2026: $248.50, replacing the copy with that date.")
    expect(again.text).toContain("Not on the template, so kept on this bill but left out of estimates: Late fee.")
    expect(of(again.h, "Telus").bills).toHaveLength(of(h, "Telus").bills.length)
    expect(of(again.h, "Telus").bills.at(-1)!.note).toBe("Late")
  })

  it.each<[object, string]>([
    [{ date: "2026-11-31" }, "`date` should be a date like 2026-12-15."], [{ from: "2026-10-32" }, "`from` should be a date like 2026-12-15."], [{ total: 1e17 }, "`total` should be in dollars"],
    [{ total: 240 }, "Its lines add up to $243.50, not the total of $240.00."], [{ biller: "Gas Co" }, "No scheduled item is called “Gas Co”. Items with a bill template: "], [{ biller: "Netflix" }, "Netflix has no bill template yet"],
    [{ readings: [{ amount: 5 }] }, "Telus has no meter called"]
  ])("refuses %j", (more, says) => {
    expect(refused(demo(), "add_bill", telus(more), "2026-12-07")).toContain(says)
  })

  it("takes a copy of the PDF along, under the name the app has for the biller", () => {
    const keeps = (tool: ToolName, sent: object) => {
      const called = callTool(tool, sent, { household: demo(), today: d("2026-12-07"), dayOf: () => d("2026-12-07"), assistant: "Claude", learnsRules: true, fresh: { now: 0 as Moment, id: () => crypto.randomUUID().toUpperCase() } })
      if (called.kind !== "answered") return called.text
      const { change: made, keeps, text } = called.answer
      expect(text).toContain("Kept a copy of the document with it.")
      return { keeps, h: Result.getOrThrow(change(demo(), made!.command)) }
    }
    const added = keeps("add_bill", telus({ biller: "telus", document: "~/Bills/November.PDF" }))
    expect(added).toMatchObject({ keeps: { from: "~/Bills/November.PDF", as: "telus/2026-11-26.pdf" } })
    expect(typeof added === "string" ? undefined : of(added.h, "Telus").bills.at(-1)!.document).toBe("telus/2026-11-26.pdf")
    const first = water().firstBill
    expect(keeps("set_up_biller", water({ firstBill: { ...first, document: "/tmp/water.jpeg" } }))).toMatchObject({ keeps: { as: "bow-river-water/2026-07-02.jpeg" } })
    expect(keeps("add_bill", telus({ document: "/tmp/bill.docx" }))).toBe("The bill's document should be a PDF or a picture, not .docx. Nothing was added.")
    // Filed again without one, it keeps the copy it had.
    const telusItem = demo().scheduling.items.find((i) => i.name === "Telus")!.id
    const h = Result.getOrThrow(change(demo(), Result.getOrThrow(attachDocument(demo(), telusItem, of(demo(), "Telus").bills.at(-1)!.id, "telus/x.pdf", "x.pdf")).command))
    expect(attachDocument(h, telusItem, "gone" as PartId, "telus/x.pdf", "x.pdf")).toMatchObject({ failure: { message: "That bill isn't there any more, so nothing was attached." } })
    expect(of(does(h, "add_bill", { ...telus(), date: "2026-10-27" }, "2026-12-07").h, "Telus").bills.at(-1)!.document).toBe("telus/x.pdf")
  })
})

describe("copies of bills", () => {
  const setUp = async () => {
    const dir = await mkdtemp(join(tmpdir(), "financy-documents-")), path = join(dir, "household", "Documents"), pdf = join(dir, "bill.pdf")
    await writeFile(pdf, "%PDF-1.7 made up")
    return { dir, path, pdf, documents: documentsFolder(path) }
  }
  const mode = async (path: string) => (await stat(path)).mode & 0o777

  it("are kept where only their owner can read them, and found again", async () => {
    const { documents, path, pdf } = await setUp()
    expect(await documents.keep(pdf, "power/2026-11-20.pdf")).toEqual({ as: "power/2026-11-20.pdf" })
    const at = join(path, "power/2026-11-20.pdf")
    expect(await documents.find("power/2026-11-20.pdf")).toBe(at)
    expect([await mode(at), await mode(join(path, "power")), await mode(path)]).toEqual([0o600, 0o700, 0o700])
    // Another never takes its place, since Undo goes back to the first. The same one again is kept once.
    await writeFile(pdf, "%PDF-1.7 corrected")
    for (let i = 0; i < 2; i++) expect(await documents.keep(pdf, "power/2026-11-20.pdf")).toEqual({ as: "power/2026-11-20-2.pdf" })
    expect(await documents.keep(at, "power/2026-11-20.pdf")).toEqual({ as: "power/2026-11-20.pdf" })
    expect(await Promise.all(["2026-11-20.pdf", "2026-11-20-2.pdf"].map((name) => readFile(join(path, "power", name), "utf8")))).toEqual(["%PDF-1.7 made up", "%PDF-1.7 corrected"])
    // Nor of one that's copied at the same moment.
    const others = await Promise.all([1, 2, 3].map(async (n) => {
      const other = join(path, "..", `other ${n}.pdf`)
      await writeFile(other, `%PDF-1.7 other ${n}`)
      return other
    }))
    expect(await Promise.all(others.map((o) => documents.keep(o, "gas/a.pdf")))).toEqual([{ as: "gas/a.pdf" }, { as: "gas/a-2.pdf" }, { as: "gas/a-3.pdf" }])
    expect((await readdir(join(path, "power"))).toSorted()).toEqual(["2026-11-20-2.pdf", "2026-11-20.pdf"])
  })

  it("are refused when they aren't a document", async () => {
    const { dir, documents, path } = await setUp(), made = async (name: string, text: string) => {
      await writeFile(join(dir, name), text)
      return join(dir, name)
    }
    expect(await documents.keep(await made("fake.pdf", "hello"), "power/a.pdf")).toEqual({ problem: "fake.pdf isn't a PDF." })
    expect(await documents.keep(await made("notes.txt", "hello"), "power/a.txt")).toEqual({ problem: "The bill's document should be a PDF or a picture, not .txt." })
    expect(await documents.keep(await made("none.png", ""), "power/a.png")).toEqual({ problem: "The document is empty or too big (over 50 MB)." })
    const big = await made("big.png", "x")
    await truncate(big, 50_000_000)
    expect(await documents.keep(big, "power/a.png")).toEqual({ problem: "The document is empty or too big (over 50 MB)." })
    expect(await documents.keep(join(dir, "gone.pdf"), "power/a.pdf")).toEqual({ problem: `There's no file at ${join(dir, "gone.pdf")}.` })
    expect(await documents.keep("~/financy-made-up-nowhere.pdf", "power/a.pdf")).toEqual({ problem: `There's no file at ${join(homedir(), "financy-made-up-nowhere.pdf")}.` })
    await mkdir(join(dir, "folder.pdf"))
    expect(await documents.keep(join(dir, "folder.pdf"), "power/a.pdf")).toMatchObject({ problem: expect.stringContaining("There's no file at") })
    expect(await documents.find("power/a.pdf")).toBeUndefined()
    await expect(stat(path)).rejects.toThrow()
  })

  it("never go anywhere else, nor are found there", async () => {
    const { dir, documents, pdf } = await setUp()
    for (const name of ["../../stolen.pdf", join(dir, "stolen.pdf"), "..", "", "power/../../x.pdf"]) expect(await documents.keep(pdf, name), name).toMatchObject({ problem: expect.stringContaining("should be a PDF or a picture") })
    expect(await documents.find("../../bill.pdf")).toBeUndefined()
    expect(await documents.find(pdf)).toBeUndefined()
  })

  it("never go through a link to somewhere else, nor are found there", async () => {
    const { dir, documents, path, pdf } = await setUp(), other = join(dir, "other")
    await mkdir(other, { mode: 0o755 })
    await mkdir(path, { recursive: true })
    await symlink(other, join(path, "power"))
    expect(await documents.keep(pdf, "power/a.pdf")).toEqual({ problem: "The folder for its copy, power, is a link to somewhere else." })
    expect([await readdir(other), await mode(other)]).toEqual([[], 0o755])
    await writeFile(join(other, "a.pdf"), "%PDF-1.7")
    expect(await documents.find("power/a.pdf")).toBeUndefined()
    // The whole folder can be one: the person keeps it elsewhere.
    await symlink(path, join(dir, "linked"))
    expect(await documentsFolder(join(dir, "linked")).keep(pdf, "gas/a.pdf")).toEqual({ as: "gas/a.pdf" })
  })

  it("go under the biller's name, made safe for a folder", () => {
    const at = (biller: string) => Result.getOrThrow(keptAs("/x/y.PDF", biller, d("2026-12-01"))).as
    expect([at("Bow River Water"), at("St. John's / Gas"), at("../.."), at("Énergie 3000")]).toEqual(["bow-river-water/2026-12-01.pdf", "st-john-s-gas/2026-12-01.pdf", "bills/2026-12-01.pdf", "énergie-3000/2026-12-01.pdf"])
  })
})
