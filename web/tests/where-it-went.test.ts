import { describe, expect, it } from "vitest"
import { budgetFor } from "../src/application/budget/budget.ts"
import {
  accountsIn, amountWords, changeWords, columnWords, countWords, entriesOf, introWords, nameSoFar, outByPayee, periodName, periodOf, totalsOf, trendOf, trendWords, whereItWent
} from "../src/application/where-it-went.ts"
import { changeFrom, comparedWith, daysFrom, isWithin, lengthOf, monthWith, type Period, periodMoved, type PeriodRow, yearToDate, yearWith } from "../src/contexts/budgeting/index.ts"
import type { Household } from "../src/contexts/household/index.ts"
import type { Entry, RecordedEntry } from "../src/contexts/ledger/index.ts"
import { type Day, Days, type LineId, Money } from "../src/shared-kernel/index.ts"
import { $, account, d, monthly, transfer } from "./support/build.ts"
import { homeWith, inside, paid, top } from "./support/budget.ts"
import { demo } from "./support/fixtures.ts"

/* A made-up household: pay, a card, a split receipt, a refund, and something nobody filed. */

const today = d("2026-12-15"), december = monthWith(today), november = periodMoved(december, -1)
const chequing = account("Chequing", 2000, "2026-12-15"), visa = account("Visa", -300, "2026-12-15", { kind: "creditCard" }), savings = account("Savings", 900, "2026-12-15", { kind: "savings" })
const food = top("Food"), groceries = inside(food, "Groceries"), out = inside(food, "Eating out"), home = top("Home"), pay = top("Pay", { isIncome: true })
const fromBank = (e: Entry, words: string): Entry => e.kind !== "recorded" ? e : {
  ...e, payee: words, postings: e.postings.map((p) => (p.to === "account" ? { ...p, bank: { fingerprint: `made up ${e.id}`, description: words } } : p))
} as RecordedEntry
const bigBox = (() => {
  const e = paid(visa, -90, "2026-12-06", undefined, undefined, "Big Box") as RecordedEntry, line = (name: string) => ({ id: `line ${name}` as LineId, name })
  return {
    ...e, postings: [...e.postings.filter((p) => p.to === "account"), { to: "category" as const, category: groceries.id, amount: $(50), line: line("Rice") }, { to: "category" as const, category: home.id, amount: $(40), line: line("Lamp") }]
  }
})()
const cardPayment = (() => {
  const e = paid(chequing, -300, "2026-12-07", undefined, undefined, "Card payment") as RecordedEntry, arrived = paid(visa, 300, "2026-12-07") as RecordedEntry
  return { ...e, isMove: true, postings: [...e.postings, ...arrived.postings].filter((p) => p.to === "account") }
})()
const entries: ReadonlyArray<Entry> = [
  paid(chequing, 3000, "2026-12-01", pay, undefined, "Pay"), paid(chequing, 50, "2026-12-02", undefined, undefined, "Somebody"), paid(visa, -120, "2026-12-03", groceries, undefined, "Corner Grocer"),
  paid(visa, 10, "2026-12-04", groceries, undefined, "Corner Grocer"), paid(visa, -45, "2026-12-05", out, undefined, "Noodle Bar"), paid(visa, -15, "2026-12-05", food, undefined, "Snack Stand"), bigBox, cardPayment,
  paid(chequing, -7, "2026-12-08", undefined, undefined, "Kiosk"), paid(visa, -20, "2026-12-09", home, undefined, "Shoe Shop"), paid(visa, 20, "2026-12-10", home, undefined, "Shoe Shop"),
  paid(visa, -150, "2026-11-10", groceries, undefined, "Corner Grocer"), paid(visa, -45, "2026-11-11", out, undefined, "Noodle Bar"), paid(chequing, 2900, "2026-11-01", pay, undefined, "Pay")
]
const make = (more: ReadonlyArray<Entry> = [], items: Parameters<typeof homeWith>[0]["items"] = []): Household =>
  homeWith({ accounts: [chequing, visa, savings], categories: [food, groceries, out, home, pay], entries: [...entries, ...more], items })
const h = make(), told = (rows: ReadonlyArray<PeriodRow>) => rows.map((r) => [r.name, r.amount / 100]), sum = (rows: ReadonlyArray<PeriodRow>, of: "amount" | "before" = "amount") => Money.sum(rows.map((r) => r[of] ?? Money.zero))

describe("where it went", () => {
  const w = whereItWent(h, december, november)
  it("BU-86: by category, opened into its parts, with what isn't filed last", () => {
    expect([w.cameIn, w.wentOut]).toEqual([{ now: $(3050), before: $(2900) }, { now: $(267), before: $(195) }])
    expect(told(w.out)).toEqual([["Food", 220], ["Home", 40], ["Not filed yet", 7]])
    expect(told(w.out[0]!.inside)).toEqual([["Groceries", 160], ["Eating out", 45], ["Food, general", 15]])
    expect(told(w.in)).toEqual([["Pay", 3000], ["Not filed yet", 50]])
    expect(w.out[0]!.before).toBe($(195))
  })
  it("BU-88: a purchase and its refund still show, at nothing", () => {
    const lamps = top("Lamps"), x = { ...h, ledger: { ...h.ledger, categories: [...h.ledger.categories, lamps], entries: [...h.ledger.entries, paid(visa, -20, "2026-12-09", lamps), paid(visa, 20, "2026-12-10", lamps)] } }
    expect(told(whereItWent(x, december, undefined).out)).toContainEqual(["Lamps", 0])
  })
  it("one whose parent is gone shows at the top", () => {
    const x = { ...h, ledger: { ...h.ledger, categories: h.ledger.categories.filter((c) => c.id !== food.id) } }
    expect(told(whereItWent(x, december, undefined).out)).toEqual([["Groceries", 160], ["Eating out", 45], ["Home", 40], ["Not filed yet", 22]])
  })
  it("BU-91, UA-82: paying a card isn't spending, and the accounts add up to the whole", () => {
    expect(accountsIn(h, [december], h.ledger.accounts).map((a) => a.name)).toEqual(["Chequing", "Visa"])
    const [bank, card] = [chequing, visa].map((a) => whereItWent(h, december, november, a.id))
    expect([bank!.wentOut.now, card!.wentOut.now, bank!.cameIn.now, card!.cameIn.now]).toEqual([$(7), $(260), $(3050), 0])
  })
  it("a row's list has each line, and counts a payment once", () => {
    const box = outByPayee(h, w).find((r) => r.name === "Big Box")!, list = entriesOf(h, box, "out", december)
    expect([box.amount, list.map((e) => e.line).toSorted(), countWords(list, december)]).toEqual([$(90), ["Lamp", "Rice"], "1 transaction in December 2026"])
    const loose = whereItWent(h, december, undefined).in.find((r) => r.of.kind === "notFiled")!
    expect([entriesOf(h, loose, "in", december).map((e) => e.payee), entriesOf(h, loose, "out", december).map((e) => e.payee)]).toEqual([["Somebody"], ["Kiosk"]])
  })
  it("a scheduled move to savings isn't spending, whatever it's filed under", () => {
    const saving = transfer("To savings", 100, monthly(6), chequing, savings), x = make([paid(chequing, -100, "2026-12-06", home, { item: saving.id, nominal: d("2026-12-06") }, "To savings")], [saving])
    expect(whereItWent(x, december, undefined).wentOut.now).toBe($(267))
  })
})

describe("what a category that's gone was used for", () => {
  it("isn't filed, by category as by payee", () => {
    const x: Household = { ...h, ledger: { ...h.ledger, categories: h.ledger.categories.filter((c) => c.id !== food.id) } }, w = whereItWent(x, december, undefined)
    expect([w.wentOut.now, sum(outByPayee(x, w))]).toEqual([$(267), $(267)])
    const loose = w.out.find((r) => r.of.kind === "notFiled")!
    expect([loose.amount, entriesOf(x, loose, "out", december).map((e) => e.payee)]).toEqual([$(22), ["Kiosk", "Snack Stand"]])
  })
})

describe("on the sample household", () => {
  const sample = demo(), now = d("2026-12-07"), cash = sample.ledger.accounts
  const checked: ReadonlyArray<Period> = [monthWith(d("2026-10-01")), monthWith(now), yearWith(now), periodOf("last30", { back: 0, from: now, to: now }, now)]
  it("UA-81: categories, payees, accounts and every list come to the same", () => {
    for (const p of checked) {
      const w = whereItWent(sample, p, periodMoved(p, -1)), payees = outByPayee(sample, w)
      expect([sum(w.out), sum(payees), sum(payees, "before")]).toEqual([w.wentOut.now, w.wentOut.now, w.wentOut.before])
      expect(Money.sum(cash.map((a) => whereItWent(sample, p, undefined, a.id).wentOut.now))).toBe(w.wentOut.now)
      const every = (rows: ReadonlyArray<PeriodRow>): ReadonlyArray<PeriodRow> => rows.flatMap((r) => [r, ...every(r.inside)])
      for (const r of [...every(w.out), ...payees]) expect(Money.sum(entriesOf(sample, r, "out", p).map((e) => e.amount)) + r.amount).toBe(0)
      for (const r of every(w.in)) expect(Money.sum(entriesOf(sample, r, "in", p).map((e) => e.amount))).toBe(r.amount)
    }
  })
  it("BU-87, UA-85: a month here, on the Budget and in a category's chart is one figure", () => {
    const month = monthWith(d("2026-10-01")), b = budgetFor(sample, now)(month.first), year = yearWith(now)
    for (const r of whereItWent(sample, month, undefined).out) {
      if (r.of.kind !== "category") continue
      const covers = r.of.covers
      expect([r.name, Money.sum(b.nodes.filter((n) => covers.has(n.category.id)).map((n) => n.spent))]).toEqual([r.name, r.amount])
      const { months } = trendOf(sample, r, year, now)!
      expect(months.map((m) => Days.toIso(m.month).slice(0, 7))).toEqual(Array.from({ length: 12 }, (_, i) => `2026-${String(i + 1).padStart(2, "0")}`))
      expect(months.find((m) => m.month === month.first)?.spent).toBe(r.amount)
    }
  })
})

describe("by payee", () => {
  const rows = (more: ReadonlyArray<Entry>, rules: Household["importing"]["payeeRules"] = []) => {
    const x = make(more)
    return told(outByPayee({ ...x, importing: { ...x.importing, payeeRules: rules } }, { period: december, against: undefined, account: undefined }))
  }
  it("BU-90, UA-83: a shop the bank spells two ways is one row", () => {
    const costco = { id: "rule" as never, contains: ["costco"], isTransfer: false, renameTo: "Costco" }
    const found = rows([
      fromBank(paid(visa, -12.99, "2026-12-08", home), "STREAMBOX*K7Q2WZ4R1"), fromBank(paid(visa, -12.99, "2026-12-09", home), "STREAMBOX*Z9P1XC3V8"),
      fromBank(paid(visa, -80, "2026-12-10", groceries), "COSTCO WHOLESALE W123"), fromBank(paid(visa, -60, "2026-12-11", groceries), "COSTCO GAS W456"),
      { ...fromBank(paid(visa, -20, "2026-12-12", groceries), "COSTCO WHOLESALE W789") as RecordedEntry, payee: "Costco" }
    ], [costco])
    expect(found.filter(([name]) => /costco|streambox/i.test(name as string))).toEqual([["Costco", 160], ["Streambox", 25.98]])
  })
  it("a name is never lost to cleaning", () => {
    const older = (payee: string, memo: string, dollars: number): Entry => {
      const e = paid(visa, dollars, "2026-12-15", home) as RecordedEntry
      return { ...e, payee, postings: e.postings.map((p) => (p.to === "account" ? { ...p, bank: { fingerprint: `older ${payee}` } } : p)), memo } as RecordedEntry
    }
    const found = new Map(rows([
      older("Studio 123", "STUDIO 123 YOGA", -30), older("Studio 456", "STUDIO 456 PILATES", -40), older("STREAMBOX*Q1W2E3R4", "Monthly plan", -12.99), fromBank(paid(visa, -55, "2026-12-16", home), "1800FLOWERS"),
      paid(visa, -7, "2026-12-17", home, undefined, "Shop|Cafe"), paid(visa, -3, "2026-12-17", home, undefined, " ")
    ]) as unknown as ReadonlyArray<[string, number]>)
    expect(["Studio 123", "Studio 456", "STREAMBOX", "1800FLOWERS", "Shop|Cafe", "No payee"].map((n) => found.get(n))).toEqual([30, 40, 12.99, 55, 7, 3])
  })
  it("refunds come off who gave them, and one from the other period has its row", () => {
    expect(rows([])).toEqual([["Corner Grocer", 110], ["Big Box", 90], ["Noodle Bar", 45], ["Snack Stand", 15], ["Kiosk", 7], ["Shoe Shop", 0]])
    expect(outByPayee(h, { period: december, against: monthWith(d("2026-11-01")), account: undefined }).find((r) => r.name === "Noodle Bar")).toMatchObject({ amount: $(45), before: $(45) })
  })
})

describe("periods", () => {
  const iso = (p: Period | undefined) => p && [Days.toIso(p.first), Days.toIso(p.last)]
  it("BU-89: the days before are as many", () => {
    expect(iso(comparedWith(daysFrom(d("2026-03-15"), d("2026-03-01")), "before"))).toEqual(["2026-02-14", "2026-02-28"])
  })
  it("UA-84: the year to date, and the same dates last year", () => {
    const p = yearToDate(today)
    expect([iso(p), iso(comparedWith(p, "yearBefore")), lengthOf(comparedWith(p, "before")!)]).toEqual([["2026-01-01", "2026-12-15"], ["2025-01-01", "2025-12-15"], lengthOf(p)])
    expect(iso(comparedWith(daysFrom(d("2028-02-29"), d("2028-03-01")), "yearBefore"))).toEqual(["2027-02-28", "2027-03-01"])
    expect([comparedWith(yearWith(today), "yearBefore"), iso(comparedWith(december, "yearBefore")), iso(comparedWith(yearWith(today), "before"))]).toEqual([undefined, ["2025-12-01", "2025-12-31"], ["2025-01-01", "2025-12-31"]])
  })
  it("has a name for each", () => {
    expect([december, yearWith(today), daysFrom(today, today), daysFrom(d("2026-11-25"), d("2026-12-05")), daysFrom(d("2025-12-20"), d("2026-01-05"))].map(periodName)).toEqual(
      ["December 2026", "2026", "Dec 15, 2026", "Nov 25 – Dec 5, 2026", "Dec 20, 2025 – Jan 5, 2026"])
    expect([nameSoFar(december, today), columnWords(november, today), columnWords(daysFrom(d("2025-12-20"), d("2026-01-05")), today)]).toEqual(["December 2026 so far", ["Nov 2026"], ["Dec 20 – Jan 5", "2025–2026"]])
  })
})

describe("words", () => {
  it("say what changed and never judge it", () => {
    const says = (a: number, b: number, side: "in" | "out" = "out") => changeWords(changeFrom($(a), $(b)), side)
    expect([says(40, 0), says(40, 0, "in"), says(40, 40.99), says(80, 40), says(40, 80), says(0, 0), amountWords($(-12), "out")]).toEqual(
      ["none before", "new", "about the same", "$40 more", "$40 less", "about the same", "$12 back"])
  })
  it("for the totals, and the account they're of", () => {
    const w = whereItWent(h, december, november, chequing.id)
    expect(introWords(w, "Chequing", today)).toBe("What came into and went out of Chequing in December 2026 so far, by category, from what's recorded. Set against November 2026.")
    expect(totalsOf(w)).toEqual([
      { label: "Came in", value: "$3,050", note: "$2,900 in November" }, { label: "Went out", value: "$7", note: "$0 in November" }, { label: "Left over", value: "$3,043", note: "$2,900 left over in November" }
    ])
  })
  it("an account's chart starts with its own first full month", () => {
    const x = make([paid(chequing, -5, "2026-02-01", home, undefined, "Shop")]), row = whereItWent(x, december, undefined, visa.id).out.find((r) => r.name === "Food")!
    expect([trendOf(x, row, december, today, visa.id)!.months.length, trendOf(x, row, december, today)!.months.length]).toEqual([2, 11])
  })
  it("BU-92: a month that isn't over is left out of the average, and one with nothing has its place", () => {
    const month = (iso: string, dollars: number) => paid(visa, -dollars, iso, home, undefined, "Shop"), x = make([month("2026-09-01", 30), month("2025-11-05", 9), month("2025-12-05", 60), month("2026-12-11", 500)])
    const row = whereItWent(x, december, undefined).out.find((r) => r.name === "Home")!, trend = trendOf(x, row, december, today)!, of = (day: Day) => trend.months.find((m) => m.month === day)
    expect([trend.months.length, of(d("2026-03-01"))?.spent, of(d("2026-12-01"))?.isGoingOn, trend.average]).toEqual([12, 0, true, Math.trunc(3000 / 11)])
    expect(trendWords(trend)).toBe("About $3 a month on average, over the last 11 full months. December 2025: $60. December isn't over yet, so it's left out of the average.")
    expect(trend.months.every((m) => !isWithin(december, m.month) || m.isGoingOn)).toBe(true)
  })
})
