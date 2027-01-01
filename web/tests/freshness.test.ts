import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { type AccountFreshness, freshness, lateBehind, mayBeOff, oldestBehind, quietReason, setDownloadPage } from "../src/application/freshness.ts"
import { importFiles } from "../src/application/import-file.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { downloadPage, freshnessOf, type ImportRecord, readDownloadPage } from "../src/contexts/importing/index.ts"
import { type Account, balanceOn, type Entry, findAccount } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type Day, Days, type Moment } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, days, ledger, monthly, on, row, settling, transfer } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* How far each account's statements go, as the Mac app's own checks have it. Every name and amount is made up. */

const today = d("2026-12-07")
let made = 0
const id = () => `EEEEEEEE-0000-4000-9000-${String(++made).padStart(12, "0")}`
const fresh = () => ({ now: 900_000_000 as Moment, id })
/** A moment is noon of its day here, wherever this runs. */
const noon = (day: Day) => day as unknown as Moment
const dayOf = (at: Moment) => at as unknown as Day

const imported = (a: Account, day: string, dollars = -10): Entry => row(a, dollars, day, undefined, undefined, { bank: { fingerprint: "made-up" } })
const home = (accounts: ReadonlyArray<Account>, entries: ReadonlyArray<Entry>, items: ReadonlyArray<ScheduledItem> = [], more: Partial<Household> = {}): Household => {
  const { budgetAccount: _, ...preferences } = demo().preferences
  return {
    ...demo(), ledger: { ...ledger(accounts, entries), categories: demo().ledger.categories }, scheduling: { items }, payroll: {}, budget: { plans: [] }, billing: [], purchases: {}, preferences,
    importing: { links: [], payeeRules: [], history: [] }, investments: { links: [] } as unknown as Household["investments"], ...more
  }
}
const record = (day: string, names: ReadonlyArray<string>, more: Partial<ImportRecord> = {}): ImportRecord =>
  ({ id: id() as never, date: noon(d(day)), fileName: "made-up.csv", accountNames: names, added: 1, duplicates: 0, matched: 0, needsReview: 0, ...more })
const withImports = (h: Household, ...history: ReadonlyArray<ImportRecord>): Household => ({ ...h, importing: { ...h.importing, history } })
const all = (h: Household, day = today) => freshness(h, day, dayOf)
const of = (h: Household, a: Account, day = today): AccountFreshness => all(h, day).find((f) => f.account === a.id)!

const chequing = account("Chequing", 2500, "2026-12-04"), visa = account("Visa", -400, "2026-10-28", { kind: "creditCard", paidFrom: chequing.id, cardHabit: { kind: "statementInFull", statementDay: 20, dueDay: 12 } as never })
const store = account("Store card", -90, "2026-10-20", { kind: "creditCard" }), savings = account("Savings", 5000, "2026-09-01", { kind: "savings" })
const synced = account("Synced savings", 1200, "2026-09-01", { kind: "savings" }), tfsa = account("TFSA", 9000, "2026-12-07", { kind: "investment" }), mortgage = account("Mortgage", -300000, "2026-12-01", { kind: "mortgage" })
const household = home([chequing, visa, store, savings, synced, tfsa, mortgage], [
  imported(chequing, "2026-11-20"), imported(chequing, "2026-11-28"), imported(visa, "2026-10-01"), imported(visa, "2026-10-28"), imported(store, "2026-10-28"), imported(synced, "2026-08-30"),
  // Typed in by hand, so it isn't a statement's.
  row(savings, -5, "2026-12-06")
], [], { investments: { links: [{ account: synced.id, wealthsimple: "made-up" }] } as unknown as Household["investments"] })

describe("how far statements go", () => {
  it("IM-110: lists each account that gets statements, the oldest first, and says which are late", () => {
    expect(all(household).map((f) => f.name)).toEqual(["Synced savings", "Visa", "Store card", "Chequing", "Savings"])
    expect(of(household, chequing)).toMatchObject({ through: d("2026-12-04"), cycle: 31, isLate: false, says: "through Dec 4", explains: "Statements through Dec 4" })
    expect(of(household, visa)).toMatchObject({ through: d("2026-10-28"), cycle: 31, isLate: true, isQuiet: false, explains: "Statements through Oct 28, out of date" })
    expect(of(household, store).isLate).toBe(true)
    expect(of(household, savings)).toMatchObject({ kind: "none", through: undefined, isLate: false, says: "no statements yet" })
    expect(of(household, synced)).toMatchObject({ kind: "synced", isLate: false, says: "updated Sep 1", explains: "Updated Sep 1" })
    expect(of(household, chequing, d("2027-01-03")).says).toBe("through Dec 4, 2026")
    expect([d("2026-12-05"), d("2026-12-06")].map((day) => of(household, visa, day).isLate)).toEqual([false, true])
  })

  it("UA-32: the headline names the late cards an account pays, and no others", () => {
    const late = lateBehind(household, chequing.id, all(household))
    expect(late.map((f) => f.name)).toEqual(["Visa"])
    expect(mayBeOff(late, today)).toBe("This may be off: Visa only has statements up to Oct 28.")
    expect(mayBeOff([...late, of(household, store)], today)).toBe("This may be off: Visa and Store card are missing recent statements.")
    expect(mayBeOff([], today)).toBeUndefined()
    expect(lateBehind(household, savings.id, all(household))).toEqual([])
    const { cardHabit: _, ...noHabit } = visa, without = { ...household, ledger: { ...household.ledger, accounts: household.ledger.accounts.map((a) => (a.id === visa.id ? noHabit : a)) } }
    expect(lateBehind(without, chequing.id, all(without))).toEqual([])
  })

  it("says how far what the headline rests on goes, by files and not by a balance that was typed in", () => {
    const behind = (h: Household) => oldestBehind(h, chequing.id, all(h), today)
    expect(behind(household)).toEqual({ says: "through Oct 28", name: "Visa" })
    const alone = { ...household, ledger: { ...household.ledger, accounts: household.ledger.accounts.filter((a) => a.id !== visa.id) } }
    expect(behind(alone)).toEqual({ says: "through Nov 28", name: undefined })
    // A card without any isn't passed over.
    const none = { ...household, ledger: { ...household.ledger, entries: household.ledger.entries.filter((e) => e.kind !== "recorded" || !e.postings.some((p) => p.to === "account" && p.account === visa.id)) } }
    expect(behind(none)).toEqual({ says: "through Nov 28", name: "Chequing" })
  })

  it("goes by how often an account's files usually come", () => {
    const from = (start: string, n: number, every: number) => Array.from({ length: n }, (_, i) => record(Days.toIso(Days.addDays(d(start), i * every)), ["Chequing"]))
    const cycle = (...history: ReadonlyArray<ImportRecord>) => of(withImports(household, ...history), chequing).cycle
    const weekly = withImports(household, ...from("2026-11-06", 4, 7))
    expect([d("2026-12-14"), d("2026-12-15")].map((day) => of(weekly, chequing, day).isLate)).toEqual([false, true])
    expect(cycle(...from("2026-11-06", 3, 7), record("2026-12-01", ["Chequing"], { problem: "Not a statement" }), record("2026-12-02", ["Visa"]))).toBe(31)
    expect(cycle(...from("2026-11-01", 5, 1))).toBe(7)
    expect(cycle(...from("2026-01-01", 4, 90))).toBe(35)
    expect(cycle(...["2026-09-01", "2026-09-08", "2026-09-15", "2026-10-16", "2026-11-16"].map((day) => record(day, ["Chequing"])))).toBe(19)
    // Two files on one day are one time.
    expect(cycle(...from("2026-11-06", 3, 7), ...from("2026-11-06", 3, 7))).toBe(31)
  })

  it("IM-111: a renamed account keeps its cycle, and a new one with its old name doesn't take it", () => {
    const history = [0, 7, 14, 21].map((n) => record(Days.toIso(Days.addDays(d("2026-11-06"), n)), ["Chequing"], { accountIDs: [chequing.id] })), other = account("Chequing", 0, "2026-12-01")
    const h = home([{ ...chequing, name: "Joint chequing" }, other], [imported(chequing, "2026-11-28")], [], { importing: { links: [], payeeRules: [], history } })
    expect(of(h, chequing).cycle).toBe(7)
    expect(of(h, other).cycle).toBe(31)
  })

  it("goes by its rows alone while an account waits for its first balance", () => {
    const loan = account("Loan", 0, "2026-12-07", { kind: "loan", waitingForBalance: true })
    expect(of(home([loan], [imported(loan, "2026-10-01")]), loan)).toMatchObject({ kind: "statements", through: d("2026-10-01"), isLate: true })
  })

  it("goes by the balance when a statement brought no rows, but not by one that was typed in", () => {
    const h = home([savings], []), brought = withImports(h, record("2026-09-01", ["Savings"], { added: 0 }))
    expect(of(h, savings)).toMatchObject({ kind: "none", says: "no statements yet" })
    expect(of(brought, savings)).toMatchObject({ kind: "statements", through: d("2026-09-01"), isLate: true })
    expect(of(withImports(h, record("2026-09-01", ["Savings"], { problem: "Not a statement" })), savings).kind).toBe("none")
  })

  it("never goes past today, and is late only past its cycle and leeway, on any day of a year", () => {
    for (let k = 0; k <= 365; k += 7) {
      const day = Days.addDays(today, k)
      for (const f of freshness(demo(), day, () => day)) {
        if (f.through === undefined) expect(f.isLate).toBe(false)
        else {
          expect(f.through).toBeLessThanOrEqual(day)
          expect(f.isLate || f.isQuiet).toBe(f.kind === "statements" && day - f.through > f.cycle + Math.max(3, Math.trunc(f.cycle / 4)))
        }
      }
    }
    expect(freshnessOf({ isSynced: false, newest: today, balanceDay: Days.addDays(today, 9), importedOn: [], isUnused: false }, today).through).toBe(today)
  })
})

describe("a card that's hardly used", () => {
  const cheq = account("Chequing", 2500, "2026-12-04"), card = (dollars = 0, more: Partial<Account> = {}) => account("Store Mastercard", dollars, "2026-10-08", { kind: "creditCard", paidFrom: cheq.id, cardHabit: { kind: "payAsYouGo", lagDays: 3 } as never, ...more })
  const quiet = card(), rows = (a: Account) => [imported(cheq, "2026-12-01"), imported(a, "2026-10-08", -25)]
  const having = (items: ReadonlyArray<ScheduledItem>, entries: ReadonlyArray<Entry> = []) => home([cheq, quiet], [...rows(quiet), ...entries], items)
  const isOut = (h: Household, day = "2026-12-07") => { const f = of(h, quiet, d(day)); return f.isLate ? "late" : f.isQuiet ? "quiet" : "neither" }

  it("IM-112, UA-33, UB-43: at $0 with nothing scheduled it isn't late, and a cent owing or in credit is", () => {
    expect(isOut(having([]))).toBe("quiet")
    expect(of(having([]), quiet).explains).toBe(`Statements through Oct 8. ${quietReason}`)
    expect(lateBehind(having([]), cheq.id, all(having([])))).toEqual([])
    for (const dollars of [-0.01, -42, 15]) {
      const owing = card(dollars), h = home([cheq, owing], rows(owing))
      expect(of(h, owing), String(dollars)).toMatchObject({ isLate: true, isQuiet: false })
      expect(lateBehind(h, cheq.id, all(h)).map((f) => f.account)).toEqual([owing.id])
    }
    // One typed in since counts.
    expect(isOut(having([], [row(quiet, -30, "2026-12-02")]))).toBe("late")
    expect([isOut(having([]), "2026-11-15"), isOut(having([]), "2026-11-16")]).toEqual(["neither", "quiet"])
  })

  it("is late while a payment on or onto it is still to come", () => {
    const from = { start: d("2026-11-15") }, on15 = monthly(15, from)
    const late: ReadonlyArray<ScheduledItem> = [
      bill("Streaming", 16.99, on15, quiet), transfer("Top-up", 16.99, on15, cheq, quiet), bill("Gym", 16.99, monthly(15, { start: d("2027-01-05") }), quiet),
      transfer("Whole", 16.99, on15, cheq, quiet, { wholeBalance: true } as never), transfer("As needed", 16.99, on15, cheq, quiet, { asNeeded: true } as never),
      // Its last, on a Sunday, goes out today.
      bill("Moved on", 16.99, monthly(6, { shift: "after", start: d("2026-11-06"), end: { kind: "on", day: d("2026-12-06") } as never }), quiet),
      bill("Far off", 16.99, on("2028-01-15"), quiet), bill("Set days", 16.99, days("2026-10-02", "2028-01-15"), quiet),
      bill("Next one skipped", 16.99, { ...on15, recurrence: { kind: "yearly", month: 6, on: { kind: "day", day: 15 } } } as never, quiet, { skipped: [d("2027-06-15")] }), bill("Every other year", 16.99, { ...on15, recurrence: { kind: "everyMonths", months: 24, anchor: d("2026-11-15") } } as never, quiet)
    ]
    for (const item of late) expect(isOut(having([item])), item.name).toBe("late")
    const none: ReadonlyArray<ScheduledItem> = [
      bill("Ended", 16.99, monthly(15, { ...from, end: { kind: "on", day: d("2026-11-30") } as never }), quiet), bill("Paused", 16.99, on15, quiet, { isActive: false }), bill("Once", 16.99, on("2026-10-02"), quiet),
      bill("Skipped", 16.99, on("2026-12-15"), quiet, { skipped: [d("2026-12-15")] })
    ]
    for (const item of none) expect(isOut(having([item])), item.name).toBe("quiet")
  })

  it("follows a moved payment, and lets a recorded one go", () => {
    const moved = bill("Streaming", 16.99, monthly(15, { start: d("2026-11-15"), end: { kind: "on", day: d("2026-12-20") } as never }), quiet, { moved: [{ from: d("2026-12-15"), to: d("2026-12-22") }] } as never)
    expect(["2026-12-21", "2026-12-28", "2026-12-29"].map((day) => isOut(having([moved]), day))).toEqual(["late", "late", "quiet"])
    const topUp = transfer("Top-up", 16.99, on("2026-12-03"), cheq, quiet)
    expect(isOut(having([topUp]))).toBe("late")
    expect(isOut(having([topUp], [row(cheq, -16.99, "2026-12-03", settling(topUp, "2026-12-03"))]))).toBe("quiet")
  })

  it("is late when day-to-day spending goes on it, or its balance isn't known; and only a card can be quiet", () => {
    const h = having([])
    expect(isOut({ ...h, preferences: { ...h.preferences, budgetAccount: quiet.id } })).toBe("late")
    const waiting = { ...quiet, waitingForBalance: true as const }
    expect(isOut(home([cheq, waiting], rows(waiting)))).toBe("late")
    const old = account("Old chequing", 0, "2026-10-08")
    expect(of(home([old], [imported(old, "2026-10-08")]), old)).toMatchObject({ isLate: true, isQuiet: false })
  })
})

describe("a statement that brings only a later balance", () => {
  const card = account("Made-up Visa", -25, "2026-10-08", { kind: "creditCard" }), base = home([card], [], [], { importing: { links: [{ account: card.id, importKey: "4510" }], payeeRules: [], history: [] } })
  const ofx = (rows: string, amount: string, asOf: string) => `<?xml version="1.0" encoding="UTF-8"?>
<?OFX OFXHEADER="200" VERSION="211" SECURITY="NONE" OLDFILEUID="NONE" NEWFILEUID="NONE"?>
<OFX><CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS><CURDEF>CAD</CURDEF><CCACCTFROM><ACCTID>4500000000004510</ACCTID></CCACCTFROM>
<BANKTRANLIST><DTSTART>20261001</DTSTART><DTEND>20261206</DTEND>${rows}</BANKTRANLIST>
<LEDGERBAL><BALAMT>${amount}</BALAMT><DTASOF>${asOf}</DTASOF></LEDGERBAL></CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>`
  const kiosk = "<STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20261008</DTPOSTED><TRNAMT>-25.00</TRNAMT><FITID>QS-1</FITID><NAME>MADE-UP KIOSK</NAME></STMTTRN>"
  const bring = (h: Household, text: string, day: string) => Result.getOrThrow(change(h, importFiles(h, [{ name: "made-up.ofx", text }], d(day), fresh()).command))

  it("IM-113, UB-70: moves how far it goes, with or without rows it already has; the same file again doesn't", () => {
    const first = bring(base, ofx(kiosk, "-25.00", "20261008"), "2026-10-08")
    expect(of(first, card)).toMatchObject({ through: d("2026-10-08"), isLate: true })
    const again = bring(first, ofx(kiosk, "-25.00", "20261008"), "2026-12-07")
    expect(of(again, card)).toMatchObject({ through: d("2026-10-08"), isLate: true })
    expect(again.importing.history[0]!.accountIDs ?? []).toEqual([])
    for (const [text, owing] of [[ofx(kiosk, "-25.00", "20261206"), -25], [ofx("", "0.00", "20261206"), 0]] as const) {
      const later = bring(first, text, "2026-12-07")
      expect(of(later, card)).toMatchObject({ through: d("2026-12-06"), isLate: false, isQuiet: false })
      expect(later.importing.history[0]).toMatchObject({ added: 0, accountIDs: [card.id] })
      expect(balanceOn(later.ledger, card.id, today)).toBe($(owing))
    }
  })
})

describe("the page a bank's statements are on", () => {
  const link = (text: string) => { const r = readDownloadPage(text); return Result.isSuccess(r) ? r.success : r.failure }

  it("takes an https address, and a site alone as one", () => {
    expect(link("https://example.com/statements")).toBe("https://example.com/statements")
    expect(link("  example.com/statements ")).toBe("https://example.com/statements")
    expect(link("bank.example.com:8443/download?a=b#c")).toBe("https://bank.example.com:8443/download?a=b#c")
    expect(link("HTTPS://bank.example.com/x")).toBe("https://bank.example.com/x")
    expect(["https://www.Example.com/cards", "https://bank.example.com:8443/x"].map((u) => downloadPage(u)?.site)).toEqual(["example.com", "bank.example.com"])
  })

  it("IM-114, UB-44: refuses any other, and offers none that's kept but wouldn't be now", () => {
    for (const text of ["http://example.com/statements", "ftp://example.com", "file:///Users/made-up/statement.csv", "javascript:alert(1)", "localhost:8000"]) expect(link(text), text).toBe("The link must start with https://.")
    for (const text of ["https://made-up:secret@example.com/statements", "https://example.com@evil.example/statements", "me@example.com"]) expect(link(text), text).toBe("Leave your sign-in details out of the link.")
    for (const text of ["https://", "https:example.com", "", "   ", "example .com", "https://example.com/\u202Egpj", "https://example.com\\evil.example", "https:///example.com"]) expect(link(text), text).toBe("That isn't a web address.")
    expect(downloadPage("http://example.com/statements")).toBeUndefined()
  })

  it("is kept with the account in the file, changed, and taken off again", () => {
    const dealt = (h: Household, typed: string) => Result.getOrThrow(setDownloadPage(h, visa.id, typed)), base = { ...household, importing: { ...household.importing, links: [{ account: visa.id, importKey: "4510" }] } }
    const kept = Result.getOrThrow(change(base, dealt(base, "example.com/cards")!.command))
    expect(kept.importing.links).toEqual([{ account: visa.id, importKey: "4510", downloadPage: "https://example.com/cards" }])
    expect(of(kept, visa).page).toEqual({ url: "https://example.com/cards", site: "example.com" })
    const onDemo = demo(), a = onDemo.ledger.accounts[0]!, written = Result.getOrThrow(change(onDemo, Result.getOrThrow(setDownloadPage(onDemo, a.id, "example.com"))!.command))
    expect(Result.getOrThrow(read(writeHousehold(written))).household).toEqual(written)
    expect(findAccount(written.ledger, a.id)).toEqual(a)
    expect(dealt(kept, " https://example.com/cards ")).toBeUndefined()
    expect(Result.getOrThrow(change(kept, dealt(kept, "")!.command)).importing.links).toEqual(base.importing.links)
    expect(dealt(base, "")).toBeUndefined()
    expect(Result.isFailure(setDownloadPage(base, visa.id, "http://example.com"))).toBe(true)
  })
})
