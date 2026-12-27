import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { groupsToday } from "../src/application/account-view.ts"
import { outlook } from "../src/application/household-forecast.ts"
import { importFile } from "../src/application/import-file.ts"
import { callTool } from "../src/application/assistant/calling.ts"
import { inputSchema } from "../src/application/assistant/arguments.ts"
import { tools } from "../src/application/assistant/tools/index.ts"
import type { ToolName } from "../src/contexts/assistance/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { categoryPath, register, type RegisterRow, tell, unsound } from "../src/contexts/ledger/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import type { Moment, RowId } from "../src/shared-kernel/index.ts"
import { allowing, call } from "./support/assistant.ts"
import { d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* What an assistant changes is what the person would have on screen, and its answers tell nothing it wasn't sent. */

const today = d("2026-12-07")
/** Made once: every check starts from the same household. */
const start = allowing(demo(), { changing: true }), seeing = allowing(start, { reading: true })
const does = (h: Household, tool: ToolName, sent: unknown) => {
  const done = call(h, tool, sent)
  expect(done.ok, done.text).toBe(true)
  expect(unsound(done.h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(done.h))).household).toEqual(done.h)
  return done
}
const whyNot = (h: Household, tool: ToolName, sent: unknown): string => {
  const { ok, text } = call(h, tool, sent)
  expect(ok, text).toBe(false)
  return text
}
const row = (h: Household, payee: string, day?: string): RegisterRow => register(h.ledger).findLast((r) => r.payee === payee && (day === undefined || r.day === d(day)))!
const byId = (h: Household, id: string | undefined): RegisterRow | undefined => register(h.ledger).find((r) => r.row === id)
const idIn = (text: string): string | undefined => /id is (?:now |still )?([0-9A-Fa-f-]{36})/.exec(text)?.[1]
const path = (h: Household, r: RegisterRow | undefined) => r?.category && categoryPath(h.ledger.categories)(r.category)
const expected = (h: Household, name: string) => outlook(h, today).items.filter((i) => i.name === name)
const shows = (h: Household, name: string) => groupsToday(h, today).flatMap((g) => g.accounts).find((a) => a.account.name === name)!.balance

describe("mark_paid", () => {
  it("records what was expected, as Mark as paid does", () => {
    const { did, h, text } = does(start, "mark_paid", { name: "telus" }), next = expected(start, "Telus")[0]!
    expect(text).toBe("Marked Telus as paid: from Rewards Visa. It was expected Dec 8, 2026. It now counts in the balance and is off the forecast.")
    expect(did).toMatch(/^marked Telus as paid.*\.$/)
    expect(expected(h, "Telus")[0]!.nominal).toBeGreaterThan(next.nominal)
    expect(shows(h, "Rewards Visa")).toBe(shows(start, "Rewards Visa") + next.amount)
    expect(does(seeing, "mark_paid", { name: "telus" }).text).toContain("−$243.50 from Rewards Visa.")
  })
  it("takes another amount and day, and tells what was expected only with reading on", () => {
    const sent = { name: "Telus", amount: 250.1, date: "2026-12-05" }, blind = does(start, "mark_paid", sent)
    expect(row(blind.h, "Telus")).toMatchObject({ amount: -25010, day: d("2026-12-05") })
    expect(blind.text).toContain("−$250.10 from Rewards Visa, dated Dec 5, 2026.")
    expect(blind.text).not.toContain("243.50")
    expect(does(seeing, "mark_paid", sent).text).toContain("The expected amount was $243.50.")
  })
  it("picks an occurrence by its id or its day", () => {
    const [, later] = expected(start, "Bow Valley Health")
    for (const which of [{ id: later!.id }, { name: "bow valley", due: "2026-12-24" }]) {
      expect(does(seeing, "mark_paid", which).text).toMatch(/^Marked Bow Valley Health as received: \+\$1,182\.35 into Everyday Chequing\. It was expected Dec 24, 2026\./)
    }
  })
  it("asks which of two items with one name, unless only one is expected that day", () => {
    const { items } = start.scheduling, telus = items.find((i) => i.name === "Telus")!, netflix = items.find((i) => i.name === "Netflix")!
    const h = { ...start, scheduling: { ...start.scheduling, items: items.map((i) => (i === netflix ? { ...i, name: telus.name } : i)) } }
    for (const tool of ["mark_paid", "skip_occurrence"] as const) expect(whyNot(h, tool, { name: "Telus" })).toMatch(/^More than one item is called “Telus”\. Say which occurrence with its `id`/)
    expect(does(h, "skip_occurrence", { name: "Telus", due: "2026-12-11" }).text).toContain("Dec 11, 2026")
    expect(does(h, "mark_paid", { id: expected(h, "Telus")[0]!.id }).ok).toBe(true)
    // Every extra payment on the mortgage is called the same.
    const { mortgage } = start, [extra] = mortgage!.extras.filter((x) => x.enabled), twice = { ...start, mortgage: { ...mortgage!, extras: [...mortgage!.extras, { ...extra!, id: "extra-2" as NonNullable<typeof extra>["id"] }] } }
    expect(whyNot(twice, "mark_paid", { name: "Extra mortgage payment" })).toMatch(/^More than one item is called “Extra mortgage payment”\./)
  })
  it("never passes on an account number typed into an item's name, and knows the item without it", () => {
    const { items } = start.scheduling, h = { ...start, scheduling: { ...start.scheduling, items: items.map((i) => (i.name === "Enmax" ? { ...i, name: "Enmax 4021-7788 90" } : i)) } }, name = "Enmax …"
    const told = [
      whyNot(h, "mark_paid", { name: "Enmax", due: "2060-01-26" }), whyNot(h, "edit_scheduled_item", { name, amount: 5 }), does(h, "mark_paid", { name }).text, does(h, "edit_scheduled_item", { name, active: false }).text
    ]
    for (const text of told) expect(text).toContain("Enmax …")
    expect(told.join(" ")).not.toMatch(/4021|7788/)
    const inQuotes = { ...h, scheduling: { ...h.scheduling, items: h.scheduling.items.map((i) => ({ ...i, name: i.name.replace("Enmax", "Enmax \"home\"") })) } }, { text } = call(allowing(inQuotes, { reading: true }), "get_calendar", { from: "2026-12-07", through: "2027-02-20" })
    expect(text).toContain("Enmax \\\"home\\\" …")
    expect(text).not.toContain("7788")
  })
  it("says why it can't", () => {
    expect(whyNot(start, "mark_paid", {})).toBe("It needs an `id` from get_calendar, or the item's `name`. Nothing was changed.")
    expect(whyNot(start, "mark_paid", { name: "Bell" })).toBe("Nothing expected is called “Bell”. Use the name as it is in the app's Scheduled list. Nothing was changed.")
    expect(whyNot(start, "mark_paid", { name: "payment" })).toMatch(/^More than one item matches: .*Rewards Visa payment.*\. Use the full name\./)
    expect(whyNot(start, "mark_paid", { name: "Telus", due: "2060-01-26" })).toMatch(/^Telus isn't expected on Jan 26, 2060\. Next: Dec 8, 2026; /)
    expect(whyNot(start, "mark_paid", { name: "Telus", date: "2026-12-08" })).toBe("`date` is after today. Something that hasn't happened yet can't be marked. Nothing was changed.")
    expect(whyNot(start, "mark_paid", { name: "Telus", amount: 0 })).toBe("`amount` should be dollars, more than zero. Nothing was changed.")
    expect(whyNot(start, "mark_paid", { id: row(start, "Netflix").row })).toBe("That id is a transaction that's already recorded, not something expected. Nothing was changed.")
    const { items } = outlook(start, today), of = (kind: string) => items.find((i) => i.source.kind === kind)!.id
    expect(whyNot(start, "mark_paid", { id: of("growth") })).toMatch(/ is interest or growth: it arrives with the statement and can't be marked\. Nothing was changed\.$/)
    expect(whyNot(start, "mark_paid", { id: of("budget") })).toContain("is worked out by the app, so it can't be marked.")
    expect(whyNot(start, "mark_paid", { id: of("alongside") })).toBe("Payroll RRSP contribution comes with the pay (Prairie Ridge Engineering): mark or skip the pay itself. Nothing was changed.")
  })
})

describe("skip_occurrence", () => {
  it("takes one off the forecast and puts it back", () => {
    const [first, second] = expected(start, "Netflix"), skipped = does(start, "skip_occurrence", { name: "Netflix" })
    expect(skipped.text).toMatch(/^Skipped Netflix on Dec 11, 2026 \(from Rewards Visa\)\. It's off the forecast; the rest of its schedule is unchanged\./)
    expect(expected(skipped.h, "Netflix")[0]!.id).toBe(second!.id)
    expect(whyNot(skipped.h, "mark_paid", { id: first!.id })).toContain("That occurrence is skipped. Put it back first (skip_occurrence with restore).")
    const back = does(skipped.h, "skip_occurrence", { id: first!.id, restore: true })
    expect(back.text).toMatch(/^Put back Netflix on Dec 11, 2026 .*It's on the forecast again\.$/)
    expect(expected(back.h, "Netflix")[0]!.id).toBe(first!.id)
    expect(whyNot(start, "skip_occurrence", { name: "Netflix", restore: true })).toContain("Nothing skipped is called “Netflix”.")
  })
  it("leaves cards and the mortgage alone", () => {
    expect(whyNot(start, "skip_occurrence", { name: "Rewards Visa payment" })).toMatch(
      /^Only scheduled items can be skipped\. The Rewards Visa payment .*is worked out by the app from what's on the card\. The user can move it to another day in Cash flow, with “Move this one…” on it\. Nothing was changed\.$/)
    expect(whyNot(start, "skip_occurrence", { name: "Extra mortgage payment" })).toContain("Only scheduled items can be skipped. Extra mortgage payment is worked out by the app")
  })
  it("doesn't skip what's overdue", () => {
    const late = call(start, "skip_occurrence", { name: "Telus" }, "2026-12-12")
    expect(late.text).toBe("Telus was due Dec 8, 2026 and is overdue, so it can't be skipped here. If it was paid, mark it as paid; otherwise the user can change it in the app. Nothing was changed.")
    expect(call(start, "mark_paid", { name: "Telus" }, "2026-12-12").text).toContain("It was expected Dec 8, 2026 and was overdue.")
  })
})

describe("set_balance", () => {
  it("says what's there now, and what's owed on a debt", () => {
    const { h, text } = does(start, "set_balance", { account: "tfsa", balance: 50000 })
    expect(text).toBe("TFSA now shows $50,000.00, as of today (Dec 7, 2026). It's linked to Wealthsimple, so the next sync will replace this.")
    expect(shows(h, "TFSA")).toBe(5_000_000)
    expect(call(h, "set_balance", { account: "tfsa", balance: 50000 }).text).toBe("TFSA already shows $50,000.00. Nothing changed.")
    const debt = does(seeing, "set_balance", { account: "Car loan", balance: 9000 })
    expect(debt.text).toMatch(/^Car loan now shows \$9,000\.00 owed, as of today \(Dec 7, 2026\)\. It showed \$[\d,.]+ owed\.$/)
    expect(shows(debt.h, "Car loan")).toBe(-900_000)
  })
  it("takes zero for an account that nobody gave a balance yet", () => {
    const { ledger } = start, h = { ...start, ledger: { ...ledger, accounts: ledger.accounts.map((a) => (a.name === "TFSA" ? { ...a, known: { amount: 0 as typeof a.known.amount, day: a.known.day } } : a)) } }
    const gave = does(h, "set_balance", { account: "TFSA", balance: shows(h, "TFSA") / 100 }).h
    expect(gave.ledger.accounts.find((a) => a.name === "TFSA")!.known.setAt).toBeDefined()
    expect(call(gave, "set_balance", { account: "TFSA", balance: shows(gave, "TFSA") / 100 }).text).toContain("Nothing changed.")
  })
  it("knows a balance for today when it's said again, though it's the same", () => {
    const old = start.ledger.accounts.find((a) => a.name === "High-Interest Savings")!, { h, ok, text } = call(start, "set_balance", { account: old.name, balance: shows(start, old.name) / 100 }, "2026-12-08")
    expect([ok, old.known.day]).toEqual([true, d("2026-12-07")])
    expect(text).toMatch(/^High-Interest Savings still shows .*, as of today \(Dec 8, 2026\)\.$/)
    expect(h.ledger.accounts.find((a) => a.id === old.id)!.known).toMatchObject({ amount: shows(start, old.name), day: d("2026-12-08") })
  })
  it("needs both, and an account it knows", () => {
    expect(whyNot(start, "set_balance", { account: "TFSA" })).toBe("It needs the `balance`, in dollars. Nothing was changed.")
    expect(whyNot(start, "set_balance", { account: "RRSP2", balance: 1 })).toContain("No account is called “RRSP2”.")
    expect(whyNot(start, "set_balance", { account: "Mortgage", balance: -1 })).toBe("A mortgage's `balance` is what's still owed, so it can't be below zero. Nothing was changed.")
    expect(shows(does(start, "set_balance", { account: "Mortgage", balance: 0 }).h, "Mortgage")).toBeCloseTo(0)
  })
})

let made = 0
const bring = (h: Household, ...rows: ReadonlyArray<readonly [day: string, words: string, dollars: number]>): Household => {
  const text = `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n${
    rows.map(([day, words, n]) => `"${key(h)}",${day.slice(5, 7)}/${day.slice(8)}/${day.slice(0, 4)},"${words}",,${n < 0 ? -n : ""},${n > 0 ? n : ""},`).join("\n")}\n`
  const fresh = { now: 900_000_000 as Moment, id: () => `ABCDEFAB-0000-4000-A000-${String(++made).padStart(12, "0")}` }
  return Result.getOrThrow(change(h, Result.getOrThrow(importFile(h, { name: "download.csv", text }, today, fresh)).command))
}
const chequing = start.ledger.accounts.find((a) => a.name === "Everyday Chequing")!.id
const key = (h: Household): string => h.importing.links.find((l) => l.account === chequing)?.importKey ?? "chequing-1"
const linked = (h: Household): Household => h.importing.links.some((l) => l.account === chequing && l.importKey !== undefined) ? h
  : { ...h, importing: { ...h.importing, links: [...h.importing.links.filter((l) => l.account !== chequing), { account: chequing, importKey: "chequing-1" }] } }
const waiting = bring(linked(start), ["2026-12-05", "KIOSK 12 CENTRE ST", -4], ["2026-12-04", "KIOSK 12 CENTRE ST", -5], ["2026-12-03", "NORTHSIDE MARKET", -31], ["2026-12-02", "NORTHSIDE MARKET", -12])

describe("categorize_transaction", () => {
  it("files one, makes its rule, and files the others like it", () => {
    const first = row(waiting, "KIOSK 12 CENTRE ST", "2026-12-05"), sent = { id: first.row, category: "Food › Coffee" }, { did, h, text } = does(waiting, "categorize_transaction", sent)
    expect(text).toBe("Filed the transaction under Food › Coffee. It had no category. It also added a rule, last in the list: this payee's transactions are filed there from now on. It filed 1 more waiting for a category.")
    expect(did).toBe("filed KIOSK 12 CENTRE ST (Dec 5, 2026) under Coffee, and made a rule to file it there from now on.")
    expect(path(h, row(h, "KIOSK 12 CENTRE ST", "2026-12-04"))).toBe("Food › Coffee")
    expect(h.importing.payeeRules).toHaveLength(waiting.importing.payeeRules.length + 1)
    const plain = call(waiting, "categorize_transaction", sent, undefined, false)
    expect(plain.text).toContain("Only this transaction changed.")
    expect(plain.h.importing.payeeRules).toEqual(waiting.importing.payeeRules)
  })
  it("finds one by what it says, and never guesses", () => {
    const sent = { payee: "market", date: "2026-12-03", category: "groceries" }
    expect(path(waiting, row(does(waiting, "categorize_transaction", sent).h, "NORTHSIDE MARKET", "2026-12-03"))).toBe("Food › Groceries")
    expect(whyNot(waiting, "categorize_transaction", { ...sent, payee: "Indigo" })).toBe("No transaction on Dec 3, 2026 matches “Indigo”. It may not be imported yet. Nothing was changed.")
    expect(whyNot(waiting, "categorize_transaction", { payee: "", category: "groceries" })).toContain("It needs an `id` from get_calendar, or the transaction's `payee` and `date`.")
    const twice = bring(waiting, ["2026-12-05", "KIOSK 9", -7])
    expect(whyNot(twice, "categorize_transaction", { payee: "kiosk", date: "2026-12-05", category: "Coffee" })).toBe("2 transactions on Dec 5, 2026 match. Give the `amount` too. Nothing was changed.")
    expect(does(twice, "categorize_transaction", { payee: "kiosk", date: "2026-12-05", amount: 7, category: "Coffee" }).ok).toBe(true)
  })
  it("tells what it is only with reading on, as a bank's words can have a figure in them", () => {
    const paid = bring(waiting, ["2026-12-05", "KIOSK $1,234.56", -7]), files = (h: Household) => does(h, "categorize_transaction", { id: row(paid, "KIOSK $1,234.56").row, amount: 1, category: "Coffee" }).text
    expect(files(paid)).toMatch(/^Filed the transaction under Food › Coffee\. [^$]*$/)
    expect(files(allowing(paid, { reading: true }))).toContain("Filed KIOSK $1,234.56 on Dec 5, 2026 (−$7.00 from Everyday Chequing) under Food › Coffee.")
  })
  it("leaves lines, moves and what's right already alone", () => {
    const as = (payee: string, category = "Coffee") => ({ id: row(start, payee).row, category })
    expect(whyNot(start, "categorize_transaction", as("Sobeys"))).toMatch(/is split into lines, each with its own category/)
    expect(whyNot(start, "categorize_transaction", as("Mastercard payment"))).toContain("is a move between the user's own accounts, which isn't filed under a category.")
    expect(call(start, "categorize_transaction", as("Phil & Sebastian")).text).toMatch(/ is already under Food › Coffee\. Nothing changed\.$/)
    expect(whyNot(start, "categorize_transaction", as("Indigo", "Snacks"))).toContain("`category` “Snacks” isn't a category the app has.")
  })
  it("takes the look at what a rule filed", () => {
    const ruled = bring(linked(start), ["2026-12-05", "TIM HORTONS 55", -4]), one = row(ruled, "TIM HORTONS 55")
    expect(one.posting.awaitingReview).toBe(true)
    const { h, text } = does(ruled, "categorize_transaction", { id: one.row, category: path(ruled, one) })
    expect(text).toContain("as a payee rule filed it. It's off the list to review.")
    expect(byId(h, one.row)!.posting.awaitingReview).toBeUndefined()
  })
})

describe("add_payee_rule", () => {
  it("goes first, and files what waits", () => {
    const { did, h, text } = does(waiting, "add_payee_rule", { contains: ["Northside"], category: "Groceries" })
    expect(text).toBe("Added a rule: descriptions with “northside” are filed under Food › Groceries. It goes ahead of the other rules, and imports to come follow it. It filed 2 transactions that were waiting for a category.")
    expect(did).toBe("added a rule filing “northside” under Groceries (2 filed).")
    expect(h.importing.payeeRules[0]).toMatchObject({ contains: ["northside"], isTransfer: false })
    expect(whyNot(h, "add_payee_rule", { contains: "NORTHSIDE", category: "Coffee" })).toBe("A rule for “northside” is already there: what it fits is filed under Food › Groceries. Nothing was changed.")
    expect(does(h, "add_payee_rule", { contains: ["northside"], transfer: true, account: "Rewards Visa" }).text).toContain("“northside” on Rewards Visa are taken as moves between the user's own accounts.")
  })
  it("needs words, and one place", () => {
    expect(whyNot(start, "add_payee_rule", { contains: ["ab"], category: "Coffee" })).toContain("`contains` needs text of at least 3 letters each")
    expect(whyNot(start, "add_payee_rule", { contains: ["kiosk"] })).toContain("It needs a `category`, or `transfer` true")
    expect(whyNot(start, "add_payee_rule", { contains: ["kiosk"], category: "Coffee", transfer: true })).toContain("Give `category` or `transfer`, not both.")
  })
})

describe("manage_category", () => {
  const names = (h: Household) => h.ledger.categories.map((c) => categoryPath(h.ledger.categories)(c.id))
  it("AO-27: renames and moves, and what's filed stays", () => {
    const renamed = does(start, "manage_category", { action: "rename", category: "Food › Coffee", name: "Cafés" })
    expect(renamed.text).toBe("Renamed Food › Coffee to Food › Cafés. What's filed under it stays with it.")
    expect(path(renamed.h, row(renamed.h, "Phil & Sebastian"))).toBe("Food › Cafés")
    const moved = does(renamed.h, "manage_category", { action: "move", category: "Cafés", under: "Subscriptions" })
    expect(moved.did).toBe("moved Food › Cafés to Subscriptions › Cafés.")
    expect(path(moved.h, row(moved.h, "Phil & Sebastian"))).toBe("Subscriptions › Cafés")
    expect(moved.h.budget).toEqual(start.budget)
    const top = does(moved.h, "manage_category", { action: "move", category: "Cafés", under: "" })
    expect(names(top.h)).toContain("Cafés")
    expect(top.h.ledger.categories.find((c) => c.name === "Cafés")).toMatchObject({ kind: "top", isIncome: false })
    const deep = does(does(top.h, "manage_category", { action: "add", category: "Espresso", under: "Cafés" }).h, "manage_category", { action: "move", category: "Cafés", under: "Food" })
    expect(deep.text).toBe("Moved Cafés to Food › Cafés, with the 1 category inside it. What's filed under it stays with it.")
    expect(names(deep.h)).toContain("Food › Cafés › Espresso")
    expect(whyNot(deep.h, "manage_category", { action: "move", category: "Food", under: "Food › Cafés" })).toBe("Food can't go inside itself. Nothing was changed.")
    expect(whyNot(deep.h, "manage_category", { action: "move", category: "Food", under: "Home" })).toBe("That would make more than 3 levels, like Utilities › Electricity › Usage. Nothing was changed.")
  })
  it("adds one", () => {
    const { h, text } = does(start, "manage_category", { action: "add", category: "Pets", under: "Home" })
    expect(text).toBe("Added the category Home › Pets under Home. It has no plan yet; the Budget sets one.")
    expect(whyNot(h, "manage_category", { action: "add", category: "pets", under: "Home" })).toBe("Home already has Pets. Nothing was changed.")
    expect(whyNot(h, "manage_category", { action: "add", category: "Home › Garden" })).toContain("has › in it.")
  })
  it("AO-27: leaves merging and taking away to the person", () => {
    expect(whyNot(start, "manage_category", { action: "merge", category: "Coffee" })).toBe("Merging stays in Settings › Categories. Nothing was changed.")
    for (const action of ["archive", "delete", "remove"]) expect(whyNot(start, "manage_category", { action, category: "Coffee" })).toBe("Archiving and deleting stay in Settings › Categories. Nothing was changed.")
    expect(whyNot(start, "manage_category", { action: "rename", category: "Coffee", name: "Coffee" })).toContain("Food › Coffee is already called that.")
    expect(whyNot(start, "manage_category", { action: "rename", category: "Coffee", name: "Groceries" })).toContain("Food already has Groceries.")
    expect(whyNot(start, "manage_category", { action: "move", category: "Coffee", under: "Food" })).toContain("Food › Coffee is already under Food.")
  })
})

describe("record_transaction", () => {
  const plumber = { amount: 180, account: "Everyday Chequing", payee: "Plumber", category: "Coffee" }
  it("records what was paid", () => {
    const { did, h, text } = does(start, "record_transaction", { ...plumber, date: "2026-12-06" }), id = idIn(text)
    expect(text).toBe(`Recorded “Plumber”: −$180.00 from Everyday Chequing, dated Dec 6, 2026, under Food › Coffee. Its id is ${id}.`)
    expect(byId(h, id)).toMatchObject({ payee: "Plumber", amount: -18000, day: d("2026-12-06") })
    expect(did).toBe("recorded Plumber (−$180.00 from Everyday Chequing).")
  })
  it("doesn't record the same twice, unless it's told to", () => {
    const { h } = does(start, "record_transaction", plumber), again = whyNot(h, "record_transaction", { ...plumber, payee: "Other" })
    expect(again).toBe("$180.00 is already recorded on Everyday Chequing on Dec 7, 2026. If this is another one, send it again with again: true. Nothing was changed.")
    expect(whyNot(allowing(h, { reading: true }), "record_transaction", plumber)).toMatch(/ \(“Plumber”, id [\w-]{36}\)\. If/)
    expect(h.ledger.entries.length).toBe(start.ledger.entries.length + 1)
  })
  it("stands for what was scheduled", () => {
    const { h, text } = does(start, "record_transaction", { amount: 243.5, account: "Rewards Visa", payee: "Telus" })
    expect(text).toContain("It was matched to Telus, expected Dec 8, 2026, which is now off the forecast.")
    expect(expected(h, "Telus")[0]!.nominal).toBeGreaterThan(expected(start, "Telus")[0]!.nominal)
  })
  it("splits, and moves between accounts", () => {
    const split = does(start, "record_transaction", { ...plumber, lines: [{ name: "Beans", amount: 100, category: "Groceries" }, { name: "Milk", amount: 20 }] })
    expect(split.text).toContain("It's split into 2 lines.")
    expect(byId(split.h, idIn(split.text))!.parts.map((p) => p.amount)).toEqual([-10000, -2000, -6000])
    const moved = does(start, "record_transaction", { kind: "transfer", amount: 75, account: "Everyday Chequing", toAccount: "High-Interest" })
    expect(moved.text).toContain("−$75.00 from Everyday Chequing to High-Interest Savings")
  })
  it("says why it can't", () => {
    const no = (more: object) => whyNot(start, "record_transaction", { ...plumber, ...more })
    expect(no({ amount: -5 })).toBe("`amount` should be dollars, more than zero. Nothing was changed.")
    expect(no({ date: "2026-12-08" })).toBe("`date` is after today. Something that hasn't happened yet belongs in Scheduled (add_scheduled_item). Nothing was changed.")
    expect(no({ account: "Mortgage" })).toBe("Mortgage is the mortgage: its payments are recorded with mark_paid on the mortgage payment. Nothing was changed.")
    expect(no({ kind: "transfer" })).toContain("A transfer needs `toAccount`, where the money went.")
    expect(no({ kind: "transfer", toAccount: "TFSA" })).toContain("A transfer between the user's own accounts isn't filed under a category or split into lines.")
    expect(no({ toAccount: "TFSA" })).toContain("`toAccount` is for a transfer; give kind: transfer.")
    expect(no({ lines: [{ name: "All", amount: 181 }] })).toContain("The lines add up to $181.00, more than the $180.00 amount.")
    expect(no({ note: "recorded AUTOMATICALLY" })).toContain("is kept for what the app records by itself. Use other words, or leave it out.")
  })
})

describe("edit_transaction", () => {
  const typed = does(start, "record_transaction", { amount: 24, account: "Everyday Chequing", payee: "Books", category: "Coffee" }), id = idIn(typed.text)!
  it("puts right what was typed in", () => {
    const { did, h, text } = does(typed.h, "edit_transaction", { id, newAmount: 42, newDate: "2026-12-05", newPayee: "Book fair", note: "cash" })
    expect(text).toBe(`Changed the transaction: amount $42.00, date Dec 5, 2026, description “Book fair”, note “cash”. Its id is still ${id}.`)
    expect(did).toBe("edited Book fair (Dec 5, 2026): amount $42.00, date Dec 5, 2026, description “Book fair”, note “cash”.")
    expect(byId(h, id)).toMatchObject({ amount: -4200, payee: "Book fair", memo: "cash", day: d("2026-12-05") })
    expect(path(h, byId(h, id))).toBe("Food › Coffee")
    expect(does(h, "edit_transaction", { id, note: "" }).text).toContain("note cleared")
    expect(call(h, "edit_transaction", { id, newAmount: 42 }).text).toBe("The transaction already is as asked. Nothing changed.")
  })
  it("gives the new id when it's in another account", () => {
    const { h, text } = does(typed.h, "edit_transaction", { id, newAccount: "Rewards Visa" })
    expect(idIn(text)).not.toBe(id)
    expect(text).toContain("It was recorded again with the change; its id is now")
    expect(byId(h, idIn(text))).toMatchObject({ amount: -2400, payee: "Books" })
    expect(byId(h, id)).toBeUndefined()
  })
  it("makes it a move, and not one", () => {
    const moved = does(typed.h, "edit_transaction", { id, transfer: true, toAccount: "TFSA" })
    expect(moved.text).toContain("a transfer to TFSA.")
    expect(moved.text).not.toContain("Both sides")
    expect(byId(moved.h, idIn(moved.text))!.isMove).toBe(true)
    const back = does(moved.h, "edit_transaction", { id: idIn(moved.text), transfer: false })
    expect(byId(back.h, idIn(back.text))).toMatchObject({ isMove: false, amount: -2400 })
    expect(whyNot(typed.h, "edit_transaction", { id, transfer: true })).toContain("A typed-in transfer needs `toAccount`, where the money went.")
    expect(whyNot(typed.h, "edit_transaction", { id, transfer: true, toAccount: "Everyday Chequing" })).toContain("`toAccount` is the account the money left.")
    expect(whyNot(typed.h, "edit_transaction", { id, toAccount: "TFSA" })).toContain("are for a transfer; give transfer: true.")
    const came = does(start, "record_transaction", { kind: "income", amount: 60, account: "Everyday Chequing" }), from = { id: idIn(came.text), transfer: true }
    expect(whyNot(came.h, "edit_transaction", from)).toContain("is money that came in: give `fromAccount`, where it came from.")
    expect(register(does(came.h, "edit_transaction", { ...from, fromAccount: "High-Interest" }).h.ledger).filter((r) => Math.abs(r.amount) === 6000 && r.day === today).map((r) => r.amount).toSorted()).toEqual([-6000, 6000])
  })
  it("a transfer picked by the side it came in on is changed on that side", () => {
    const moved = does(start, "record_transaction", { kind: "transfer", amount: 77.77, account: "Everyday Chequing", toAccount: "High-Interest Savings" })
    const sides = (h: Household) => register(h.ledger).filter((r) => Math.abs(r.amount) === 7777).map((r) => [h.ledger.accounts.find((a) => a.id === r.account)!.name, r.amount]).toSorted()
    const came = register(moved.h.ledger).find((r) => r.amount === 7777)!.row
    const elsewhere = does(moved.h, "edit_transaction", { id: came, newAccount: "TFSA" })
    expect(elsewhere.text).toContain("account TFSA")
    expect(sides(elsewhere.h)).toEqual([["Everyday Chequing", -7777], ["TFSA", 7777]])
    const income = does(moved.h, "edit_transaction", { id: came, transfer: false })
    expect(sides(income.h)).toEqual([["High-Interest Savings", 7777]])
    expect(income.text).toContain("Its other side was taken out with it, as it isn't a transfer any more.")
    expect(sides(does(moved.h, "edit_transaction", { id: idIn(moved.text), transfer: false }).h)).toEqual([["Everyday Chequing", -7777]])
  })
  it("says so when the balance has it already", () => {
    const old = does(start, "record_transaction", { amount: 12, account: "Everyday Chequing", date: "2026-10-05", payee: "Books" })
    expect(old.text).toMatch(/It's from before Everyday Chequing's balance was last given \(as of .+\), so that balance has it already and stays the same\./)
    expect(does(start, "record_transaction", { amount: 12, account: "Everyday Chequing", payee: "Books" }).text).not.toContain("has it already")
  })
  it("lines that left a part over can still be changed", () => {
    const made = does(start, "record_transaction", { amount: 50, account: "Everyday Chequing", payee: "Shop", lines: [{ name: "Lamp", amount: 20 }] }), id = idIn(made.text)
    expect(does(made.h, "update_transaction", { id, editLines: [{ line: 1, amount: 25 }] }).text).toContain("lines changed")
    expect(whyNot(made.h, "update_transaction", { id, editLines: [{ line: 1, amount: 55 }] })).toContain("don't add up")
  })
  it("keeps what the bank said", () => {
    const bank = row(start, "Indigo"), of = { id: bank.row }
    expect(whyNot(start, "edit_transaction", { ...of, newAmount: 5 })).toBe("The transaction came from a statement, so its amount, date and account stay as the bank reported them. Nothing was changed.")
    const named = does(start, "edit_transaction", { ...of, newPayee: "Bookshop" })
    expect(byId(named.h, bank.row)).toMatchObject({ payee: "Bookshop", category: bank.category })
    const moved = does(start, "edit_transaction", { ...of, transfer: true })
    expect(moved.text).toContain("a transfer between the user's own accounts. Its id is still")
    expect(byId(moved.h, bank.row)).toMatchObject({ isMove: true, amount: bank.amount })
    const back = does(moved.h, "edit_transaction", { ...of, transfer: false })
    expect(byId(back.h, bank.row)).toMatchObject({ isMove: false, category: undefined, posting: { needsReview: true } })
    expect(whyNot(start, "edit_transaction", { id: row(start, "Sobeys").row, transfer: true })).toContain("is split into lines, each with its own category, so it can't be a transfer.")
  })
  it("tells how much was kept back only with reading on", () => {
    const moved = does(start, "record_transaction", { kind: "transfer", amount: 80, account: "High-Interest", toAccount: "Everyday Chequing" }), { ledger } = moved.h
    const left = byId(moved.h, idIn(moved.text))!, was = ledger.entries.find((e) => e.id === left.entry)!
    if (was.kind !== "recorded") throw new Error("It's one that was recorded.")
    // A quarter of it never arrived.
    const kept = left.amount / -4 as typeof left.amount, postings = was.postings.map((p) => (p.to === "account" && p.amount > 0 ? { ...p, amount: p.amount - kept as typeof p.amount } : p))
    const h = { ...moved.h, ledger: { ...ledger, entries: ledger.entries.map((e) => (e === was ? { ...was, postings: [...postings, { to: "category" as const, category: ledger.categories.find((c) => c.role === "incomeTax")!.id, amount: kept }] } : e)) } }
    const sent = { id: left.row, newAmount: 15 }
    expect(whyNot(h, "edit_transaction", sent)).toBe("Part of it was kept back, such as tax, and `newAmount` isn't more than that part. The user can see it in the app. Nothing was changed.")
    expect(whyNot(allowing(h, { reading: true }), "edit_transaction", sent)).toMatch(/^\$20\.00 of it was kept back/)
  })
  it("sends what it doesn't change elsewhere, without listing that", () => {
    expect(whyNot(typed.h, "edit_transaction", { id, category: "Groceries" })).toBe("A transaction's category is changed with categorize_transaction; its lines in the app. Nothing was changed.")
    expect(Object.keys(inputSchema(tools.edit_transaction!.takes)["properties"] as object)).not.toContain("category")
  })
})

describe("update_transaction", () => {
  const shop = row(start, "Safeway"), told = () => tell(start.ledger, shop.row)!.typed.lines!
  it("changes lines by their number", () => {
    const { h, text } = does(seeing, "update_transaction", { id: shop.row, editLines: [{ line: 2, name: "Oat milk", quantity: 2, unit: "l", category: "Coffee" }] })
    expect(text).toMatch(/lines: “Oat milk”: renamed “.*” to “Oat milk”, category changed, quantity .* to 2 l/)
    expect(tell(h.ledger, shop.row)!.typed.lines![1]).toMatchObject({ amount: told()[1]!.amount, line: { name: "Oat milk", quantity: 2, unit: "l" } })
    expect(does(start, "update_transaction", { id: shop.row, editLines: [{ line: 2, category: "Coffee" }] }).text).toContain(`Changed the transaction: lines changed (${told().length} now).`)
  })
  it("changes a unit on a line without a quantity", () => {
    const plain = does(seeing, "update_transaction", { id: shop.row, lines: [{ name: "Food", amount: -shop.amount / 100 }] }).h
    const { h, text } = does(plain, "update_transaction", { id: shop.row, editLines: [{ line: 1, unit: "kg" }] })
    expect(text).toContain("quantity none to kg")
    expect(tell(h.ledger, shop.row)!.typed.lines![0]!.line.unit).toBe("kg")
  })
  it("replaces them all, when they add up", () => {
    const total = -shop.amount / 100, two = [{ name: "Food", amount: total + 5 }, { name: "Coupon", amount: -5 }]
    const { h } = does(start, "update_transaction", { id: shop.row, lines: two })
    expect(tell(h.ledger, shop.row)!.typed.lines!.map((l) => [l.line.name, l.amount])).toEqual([["Food", -shop.amount + 500], ["Coupon", -500]])
    expect(whyNot(start, "update_transaction", { id: shop.row, lines: two.slice(1) })).toBe("The lines don't add up to the transaction's amount. They must match to the cent. Nothing was changed.")
    expect(whyNot(seeing, "update_transaction", { id: shop.row, lines: two.slice(1) })).toContain("The lines add up to −$5.00, not the transaction's $97.75.")
    expect(does(start, "update_transaction", { id: shop.row, lines: [] }).text).toContain("lines taken off")
    expect(whyNot(start, "update_transaction", { id: shop.row, editLines: [{ line: 99, name: "X" }] })).toBe("`editLines` names a line the transaction doesn't have. Nothing was changed.")
  })
  it("links lines to what they are", () => {
    const one = (more: object) => ({ id: shop.row, editLines: [{ line: 1, name: "SOMETHING ELSE", ...more }] })
    const linked = does(seeing, "update_transaction", one({ item: "Bananas" })), item = linked.h.purchases.catalogue!.find((i) => i.name === "Bananas")!.id
    expect(tell(linked.h.ledger, shop.row)!.typed.lines![0]!.line.item).toBe(item)
    expect(tell(does(linked.h, "update_transaction", { id: shop.row, editLines: [{ line: 1, item: "" }] }).h.ledger, shop.row)!.typed.lines![0]!.line.item).toBeUndefined()
    expect(whyNot(seeing, "update_transaction", { id: shop.row, editLines: [{ line: 1, name: "BANANAS", item: "" }] })).toContain("“BANANAS” is how the catalogue item “Bananas” is named or written")
    expect(whyNot(start, "update_transaction", { id: shop.row, editLines: [{ line: 1, name: "BANANAS", item: "" }] })).not.toContain("“Bananas”")
    expect(whyNot(start, "update_transaction", one({ item: "Moon rock" }))).toContain("No catalogue item is called or written “Moon rock”.")
  })
  it("moves only what was typed in", () => {
    expect(whyNot(start, "update_transaction", { id: shop.row, date: "2026-12-01" })).toContain("came from a statement, so its account and date stay as the bank reported them.")
    expect(whyNot(start, "update_transaction", { id: row(start, "Mastercard payment").row, category: "Coffee" })).toContain("is a move between the user's own accounts, so it isn't filed under a category.")
    const typed = does(start, "record_transaction", { amount: 24, account: "Everyday Chequing", payee: "Books" })
    const { h, text } = does(typed.h, "update_transaction", { id: idIn(typed.text), account: "Rewards Visa", date: "2026-12-04", category: "Coffee", lines: [{ name: "Atlas", amount: 24 }] })
    expect(text).toContain("category Food › Coffee, split into 1 line, account Rewards Visa, date Dec 4, 2026.")
    expect(byId(h, idIn(text))).toMatchObject({ payee: "Books", day: d("2026-12-04"), amount: -2400 })
  })
})

describe("delete_transaction", () => {
  const ask = (h: Household, id: string) => callTool("delete_transaction", { id }, { household: h, today, dayOf: () => today, assistant: "Claude", learnsRules: true, fresh: { now: 0 as Moment, id: () => "x" } })
  it("changes nothing, and has the person asked", () => {
    const { row: id } = row(start, "Indigo"), asked = ask(start, id)
    if (asked.kind !== "answered") throw new Error(asked.text)
    expect(asked.answer.change).toBeUndefined()
    expect(asked.answer.text).toMatch(/^Financy is asking the user, in its own window, whether to delete the transaction\. Nothing is deleted unless they choose Delete there/)
    expect(asked.answer.text).not.toContain("186.55")
    expect(asked.answer.deletes).toMatchObject({ words: "“Indigo” on Dec 6, 2026, −$186.55 from Rewards Visa" })
    expect(ask(start, "00000000-0000-4000-8000-000000000000" as RowId)).toMatchObject({ kind: "refused" })
  })
})
