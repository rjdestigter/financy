import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { withRows } from "../src/application/import-file.ts"
import type { ToolName } from "../src/contexts/assistance/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import type { FileRow } from "../src/contexts/importing/index.ts"
import { type Account, balanceOn, isImported, register, unsound } from "../src/contexts/ledger/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import type { Moment } from "../src/shared-kernel/index.ts"
import { allowing, call } from "./support/assistant.ts"
import { $, account, bill, d, monthly, row as entry } from "./support/build.ts"
import { homeWith } from "./support/budget.ts"

/* An account and a bank statement that an assistant read off a page: they need no switch, and nothing goes in twice whichever way it came. */

const today = "2026-12-07"
const does = (h: Household, tool: ToolName, sent: object) => {
  const done = call(h, tool, sent, today)
  expect(done.ok, done.text).toBe(true)
  expect(unsound(done.h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(done.h))).household).toEqual(done.h)
  return done
}
const refused = (h: Household, tool: ToolName, sent: object): string => {
  const { ok, text } = call(h, tool, sent, today)
  expect(ok, text).toBe(false)
  expect(text).toMatch(/Nothing was added\.$/)
  return text
}
const chequing = (more: Partial<Account> = {}) => account("Chequing", 1000, "2026-10-31", more)
/** Rent is due on the 5th. */
const home = (first = chequing(), ...more: ReadonlyArray<Account>): Household => homeWith({ accounts: [first, ...more], categories: [], items: [bill("Rent", 1500, monthly(5), first, { matchText: ["rent"] })] })
const keyed = (h: Household, a: Account, importKey: string): Household => ({ ...h, importing: { ...h.importing, links: [...h.importing.links, { account: a.id, importKey }] } })

const line = (date: string, description: string, amount: number) => ({ date, description, amount })
/** Made up: 1,200.00 going in and 1,681.38 out the other end, with two rows alike on one day. */
const november = {
  account: { name: "Chequing", kind: "chequing" }, from: "2026-11-01", to: "2026-11-30", openingBalance: 1200, closingBalance: 1681.38, source: "november.pdf",
  rows: [
    line("2026-11-03", "PAYROLL DEPOSIT HARBOUR DESIGN", 2100), line("2026-11-05", "RENT PAYMENT", -1500), line("2026-11-10", "GROCERY MART", -84.31), line("2026-11-10", "GROCERY MART", -84.31),
    line("2026-11-20", "E-TRANSFER RECEIVED", 50)
  ]
}
/** 500.00 owed going in, 450.50 coming out. */
const visa = {
  account: { name: "Visa ••1234", kind: "creditCard", lastDigits: "4520 1234 5678 1234" }, from: "2026-10-21", to: "2026-11-20", openingBalance: 500, closingBalance: 450.5,
  rows: [line("2026-10-19", "HARDWARE STORE", -120), line("2026-11-02", "PAYMENT - THANK YOU", 200), line("2026-11-12", "BOOKSHOP", -30.5)]
}
const adds = (h: Household, sent: object = november) => does(h, "add_statement", sent)
const rowsOf = (h: Household, i = 0) => register(h.ledger).filter((r) => r.account === h.ledger.accounts[i]!.id)
const balance = (h: Household, i = 0) => balanceOn(h.ledger, h.ledger.accounts[i]!.id, d(today))
const known = (h: Household, i = 0) => {
  const { known: { amount, day }, waitingForBalance = false } = h.ledger.accounts[i]!
  return { amount, day, waits: waitingForBalance }
}
let made = 0
/** What a bank's own file for the same account has. */
const dropped = (h: Household, accountText: string, rows: ReadonlyArray<Omit<FileRow, "accountText" | "index">>) => {
  const { command, record, unknown } = withRows(h, { format: "CSV", rows: rows.map((r, i) => ({ ...r, accountText, index: rows.length - i })) }, { name: "bank.csv" }, [], d(today), {
    now: 1e9 as Moment, id: () => `00000000-0000-4000-9100-${String(++made).padStart(12, "0")}`
  })
  return { h: Result.getOrThrow(change(h, command)), added: record.added, duplicates: record.duplicates, unknown: unknown.length }
}

describe("add_statement", () => {
  it("goes in whole when it adds up, filed and matched as a file is", () => {
    const h = home(), { did, h: after, text } = adds(h), mine = rowsOf(after)
    expect([mine.length, mine.every((r) => isImported(r.posting)), after.ledger.accounts.length]).toEqual([5, true, 1])
    expect(known(after)).toEqual({ amount: $(1681.38), day: d("2026-11-30"), waits: false })
    expect(mine.find((r) => r.payee === "RENT PAYMENT")?.posting.settles?.item).toBe(h.scheduling.items[0]!.id)
    expect(text).toBe([
      "Added the statement for Chequing, Nov 1, 2026 to Nov 30, 2026: 5 transactions added, 1 matched to scheduled items, 5 with no category yet. It added up to its closing balance.",
      "Chequing now shows the statement's closing balance, as of Nov 30, 2026.",
      "A download of the same days from the bank (CSV, OFX or QFX) won't add these again where its dates and amounts are the same."
    ].join("\n"))
    expect(did).toBe("added a statement for Chequing, Nov 1, 2026 to Nov 30, 2026: 5 transactions.")
    expect(after.importing.history[0]).toMatchObject({ fileName: "november.pdf, read by Claude", added: 5 })
  })
  it("says by how much it doesn't add up, and which way its signs go", () => {
    const h = home()
    expect(refused(h, "add_statement", { ...november, rows: november.rows.slice(0, 3) })).toBe(
      "It doesn't add up: the opening balance of $1,200.00 and its 3 transactions come to $1,715.69, not the closing balance of $1,681.38. That's $34.31 out. Look for a row that was missed, read twice or misread, and check the signs (money in is positive and money out negative). Nothing was added.")
    const flipped = refused(h, "add_statement", { ...visa, rows: visa.rows.map((r) => ({ ...r, amount: -r.amount })) })
    expect(flipped).toContain("come to $549.50 owed, not")
    expect(flipped).toContain("a purchase, fee or interest is negative")
  })
  it.each([
    [{ to: "2027-11-30" }, "hasn't come yet"], [{ rows: [] }, "It has no transactions. To set what Chequing holds, use set_balance."],
    [{ account: { name: "Chequing", kind: "mortgage" } }, "should be chequing, savings, creditCard or loan"], [{ account: { name: "Chequing", kind: "savings" } }, "Chequing is chequing in the app, not savings"],
    [{ rows: [line("2026-12-02", "LATE", 481.38)] }, "“LATE” is dated 2026-12-02, after the statement ends"], [{ rows: [line("2025-11-03", "WRONG YEAR", 481.38)] }, "Check the year"],
    [{ rows: [line("2026-11-03", "", 481.38)] }, "It needs `rows[0].description`"], [{ rows: [line("2026-11-03", "NIL", 0)] }, "“NIL” on 2026-11-03 needs an amount"], [{ closingBalance: null }, "opening and closing balance"],
    [{ from: "2026-12-01" }, "`from` (2026-12-01) is after `to` (2026-11-30)."], [{ account: { name: "Chequing" } }, "It needs `account.kind`"], [{ account: { name: " ", kind: "chequing" } }, "in `account.name`"],
    [{ rows: Array.from({ length: 3001 }, () => line("2026-11-03", "TEA", -1)) }, "That's 3001 transactions."]
  ])("refuses %j", (sent, why) => {
    expect(refused(home(), "add_statement", { ...november, ...sent })).toContain(why)
  })
  it("tells what's wrong with several rows at once, eight at most", () => {
    const text = refused(home(), "add_statement", { ...november, rows: Array.from({ length: 10 }, () => line("soon", "TEA", -1)) })
    expect(text.match(/should be a date/g)).toHaveLength(8)
  })
  it("makes an account that isn't there, keeping only the end of its number", () => {
    const { did, h, text } = adds(home(), visa), [, card] = h.ledger.accounts
    expect(card).toMatchObject({ name: "Visa ••1234", kind: "creditCard", includeInCash: false, known: { amount: $(-450.5), day: d("2026-11-20") } })
    expect([balance(h, 1), rowsOf(h, 1).length]).toEqual([$(-450.5), 3])
    expect(h.importing.links).toEqual([{ account: card!.id, importKey: "1234" }])
    expect(JSON.stringify([h.ledger.accounts, h.importing]).replace(/"[-0-9a-f]{36}/g, "")).not.toMatch(/4520|5678/)
    expect(text).toContain("Made the account Visa ••1234 (credit card) for it, at the statement's closing balance as of Nov 20, 2026. Later statements and downloads find it by its last four digits.")
    expect(did).toContain("3 transactions, and made the account.")
    // The bank's own file for that card has the same three in other words, and one more.
    const name = "Visa 4520********1234", first = dropped(h, name, [
      { day: d("2026-10-19"), description: "HARDWARE STORE #204 CALGARY", amount: $(-120) }, { day: d("2026-11-02"), description: "PAYMENT RECEIVED", amount: $(200) },
      { day: d("2026-11-12"), description: "BOOKSHOP ON 17TH", amount: $(-30.5) }, { day: d("2026-11-25"), description: "CAFE", amount: $(-6.5) }
    ])
    expect(first).toMatchObject({ added: 1, duplicates: 3, unknown: 0 })
    // Another for the same amount on a day the statement had one is a new one.
    expect(dropped(first.h, name, ["BOOKSHOP ON 17TH", "BOOKSHOP ONLINE"].map((description) => ({ day: d("2026-11-12"), description, amount: $(-30.5) })))).toMatchObject({ added: 1, duplicates: 1 })
  })
  it("adds nothing twice", () => {
    const { h } = adds(home()), again = adds(h)
    expect([again.h, again.did]).toEqual([h, undefined])
    expect(again.text).toBe("Nothing new on the statement for Chequing, Nov 1, 2026 to Nov 30, 2026: 0 transactions added, 5 already in the app. It added up to its closing balance.\nChequing already shows the statement's closing balance, as of Nov 30, 2026.")
    // One that goes on into December has three from before.
    const later = adds(h, { ...november, from: "2026-11-10", to: "2026-12-04", openingBalance: 1800, closingBalance: 1131.38, rows: [...november.rows.slice(2), line("2026-12-01", "INSURANCE", -450), line("2026-12-03", "CHEQUE 104", -100)] })
    expect(later.text).toContain("2 transactions added, 3 already in the app")
    expect([rowsOf(later.h).length, known(later.h)]).toEqual([7, { amount: $(1131.38), day: d("2026-12-04"), waits: false }])
  })
  it("leaves what a download has as it is", () => {
    const h = home(), downloaded = dropped(keyed(h, h.ledger.accounts[0]!, "4567"), "4567", [
      { day: d("2026-11-03"), description: "PAYROLL HARBOUR DESIGN INC", amount: $(2100) }, { day: d("2026-11-10"), description: "GROCERY MART 0042", amount: $(-84.31) }
    ]).h
    const { h: after, text } = adds(downloaded)
    expect(text).toContain("3 transactions added, 2 already in the app")
    expect(rowsOf(after).map((r) => r.payee).filter((p) => p.startsWith("GROCERY")).toSorted()).toEqual(["GROCERY MART", "GROCERY MART 0042"])
  })
  it("brings back one of two alike that was deleted, whichever it was", () => {
    const { h } = adds(home()), alike = rowsOf(h).filter((r) => r.amount === $(-84.31))
    for (const gone of alike) {
      const without = { ...h, ledger: { ...h.ledger, entries: h.ledger.entries.filter((e) => e.id !== gone.entry) } }, back = call(without, "add_statement", november, today)
      expect(back.text).toContain("1 transaction added, 4 already in the app")
      expect(new Set(rowsOf(back.h).map((r) => r.posting.bank?.fingerprint)).size).toBe(5)
      expect(call(back.h, "add_statement", november, today).did).toBeUndefined()
    }
  })
  it("finds the account by its name, else by the only one of its kind that ends in those digits", () => {
    const everyday = account("Everyday", 0, "2026-10-31"), h = keyed(home(chequing(), everyday), everyday, "cheq 4567"), sent = { ...november, account: { name: "Chequing account", kind: "chequing", lastDigits: "4567" } }
    const { h: after, text } = adds(h, sent)
    expect([after.ledger.accounts.length, rowsOf(after, 1).length]).toEqual([2, 5])
    expect(text).toContain("statement for Everyday")
    const joint = account("Joint ••4567", 0, "2026-10-31"), two = { ...h, ledger: homeWith({ accounts: [...h.ledger.accounts, joint], categories: [] }).ledger }
    expect(refused(two, "add_statement", sent)).toContain("More than one chequing account ends in 4567: Everyday, Joint ••4567.")
    const fund = adds(two, { ...november, account: { name: "Holiday fund", kind: "chequing" } })
    expect([fund.h.ledger.accounts.length, fund.h.importing.links.length]).toEqual([4, 1])
    expect(fund.text).toContain("If it's really one that was already there (Chequing, Everyday, Joint ••4567), the person can undo this")
  })
  it("goes by the end of a number, not its middle, and by the digits when a name's account has others", () => {
    const old = account("Old chequing", 0, "2026-10-31"), h = keyed(home(chequing(), old), old, "45671234")
    expect(adds(h, { ...november, account: { name: "Everyday ••4567", kind: "chequing", lastDigits: "4567" } }).h.ledger.accounts).toHaveLength(3)
    expect(refused(h, "add_statement", { ...november, account: { name: "Old chequing", kind: "chequing", lastDigits: "4567" } })).toContain("Old chequing's number ends in 1234 in the app, not 4567.")
    // A name that ends in other digits than the bank's file has is out of date.
    const stale = account("Visa ••4567", 0, "2026-10-01", { kind: "creditCard" }), sent = (lastDigits: string) => ({ ...visa, account: { name: "My card", kind: "creditCard", lastDigits } })
    const cards = keyed(home(chequing(), stale), stale, "4520********1234")
    expect([adds(cards, sent("4567")).h.ledger.accounts.length, adds(cards, sent("1234")).h.ledger.accounts.length]).toEqual([3, 2])
    const card = account("Card", 0, "2026-10-01", { kind: "creditCard" })
    expect(rowsOf(adds(keyed(home(chequing(), card), card, "4520********1234"), visa).h, 1)).toHaveLength(3)
  })
  it("asks which of two with one name", () => {
    const other = chequing(), h = keyed(home(chequing(), other), other, "cheq 8842"), named = (lastDigits: string) => ({ ...november, account: { name: "Chequing", kind: "chequing", lastDigits } })
    expect(refused(h, "add_statement", november)).toContain("2 accounts are called Chequing in the app. Say which with the last four digits of its number in `account.lastDigits`")
    expect(refused(h, "add_statement", named("9999"))).toContain("doesn't pick out one of them")
    const savings = account("Chequing", 0, "2026-10-31", { kind: "savings" }), mixed = keyed(home(chequing(), savings), home().ledger.accounts[0]!, "")
    const ending = { ...mixed, importing: { ...mixed.importing, links: [{ account: mixed.ledger.accounts[0]!.id, importKey: "cheq 1111" }] } }
    expect(refused(ending, "add_statement", named("9999"))).toContain("Chequing's number ends in 1111 in the app, not 9999.")
    expect(rowsOf(adds(ending, named("1111")).h)).toHaveLength(5)
    expect(rowsOf(adds(h, named("8842")).h, 1)).toHaveLength(5)
  })
  it("leaves a newer balance, but not an empty account's zero", () => {
    const { h, text } = adds(home(account("Chequing", 900, "2026-12-05")))
    expect([known(h).amount, balance(h), rowsOf(h).length]).toEqual([$(900), $(900), 5])
    expect(text).toContain("Chequing's balance was left as it is: the app has a newer one, as of Dec 5, 2026.")
    const first = adds(home(account("Chequing", 0, today))).h
    expect([known(first), balance(first)]).toEqual([{ amount: $(1681.38), day: d("2026-11-30"), waits: false }, $(1681.38)])
    const older = adds(first, { ...november, from: "2026-10-01", to: "2026-10-31", openingBalance: 1250, closingBalance: 1200, rows: [line("2026-10-09", "PHARMACY", -50)] }).h
    expect([known(older).amount, balance(older), rowsOf(older).length]).toEqual([$(1681.38), $(1681.38), 6])
  })
  it("counts what was typed in as in its balance when it's on the statement, and on top when it isn't", () => {
    const a = account("Chequing", 900, "2026-11-30", { known: { amount: $(900), day: d("2026-11-30"), setAt: 1000 as Moment } }), typed = { recordedAt: 2000 as Moment }
    const known = homeWith({ accounts: [a], categories: [] }), since = [entry(a, -100, "2026-11-29", undefined, undefined, typed), entry(a, -20, "2026-11-28", undefined, undefined, typed)]
    const h = { ...known, ledger: { ...known.ledger, entries: [...known.ledger.entries, ...since] } }
    expect(balance(h)).toBe($(780))
    const sent = { ...november, openingBalance: 1000, closingBalance: 900, rows: [line("2026-11-29", "CORNER STORE", -100)] }, { h: after } = adds(h, sent)
    expect([rowsOf(after).filter((r) => !isImported(r.posting)).length, balance(after)]).toEqual([1, $(880)])
    expect(adds(after, sent).did).toBeUndefined()
  })
  it("counts what's on an older statement as in the newer balance too", () => {
    const a = account("Chequing", 900, "2026-12-05", { known: { amount: $(900), day: d("2026-12-05"), setAt: 1000 as Moment } }), base = homeWith({ accounts: [a], categories: [] })
    const h = { ...base, ledger: { ...base.ledger, entries: [...base.ledger.entries, entry(a, -100, "2026-11-30", undefined, undefined, { recordedAt: 2000 as Moment })] } }
    const { h: after } = adds(h, { ...november, openingBalance: 1000, closingBalance: 900, rows: [line("2026-11-30", "CORNER STORE", -100)] })
    expect([balance(h), balance(after), rowsOf(after).length]).toEqual([$(800), $(900), 1])
  })
  it("takes the newer balance of a bank's file for days that were read before", () => {
    const { h } = adds(home()), file = dropped(keyed(h, h.ledger.accounts[0]!, "4567"), "4567", november.rows.map((r, i) => ({
      day: d(r.date), description: `${r.description} 0042`, amount: $(r.amount), ...(i === 4 ? { balance: $(1681.38), balanceDay: d("2026-12-03") } : {})
    })))
    expect([file.added, file.duplicates, known(file.h).day]).toEqual([0, 5, d("2026-12-03")])
  })
})

describe("add_account", () => {
  const opens = (h: Household, sent: object) => does(h, "add_account", sent), card = { name: "Visa ••4321", kind: "creditCard", lastDigits: "4321" }
  const cardStatement = { ...visa, account: { name: "Rewards Visa", kind: "creditCard", lastDigits: "4321" } }
  it("makes an empty one that waits for its balance", () => {
    const h = home(), { did, h: after, text } = opens(h, card), [, made] = after.ledger.accounts
    expect(made).toMatchObject({ name: "Visa ••4321", kind: "creditCard", waitingForBalance: true, known: { amount: 0, day: d(today) } })
    expect(after.importing.links).toEqual([{ account: made!.id, importKey: "4321" }])
    expect(register(after.ledger)).toEqual([])
    expect(text).toBe("Made the account Visa ••4321 (credit card), with no balance yet: it shows $0.00 until its first statement or download gives it one, whatever day that's as of. Later statements and downloads find it by its name or its last four digits.")
    expect(did).toBe("made the account Visa ••4321 (credit card).")
  })
  it("takes the balance that's known, the right way round", () => {
    const loan = opens(home(), { name: "Line of credit", kind: "loan", balance: 2500, balanceDate: "2026-12-01" })
    expect([known(loan.h, 1), balance(loan.h, 1)]).toEqual([{ amount: $(-2500), day: d("2026-12-01"), waits: false }, $(-2500)])
    expect(loan.text).toContain("Made the account Line of credit (loan), $2,500.00 owed as of Dec 1, 2026.")
    const zero = opens(home(), { name: "Store card", kind: "creditCard", balance: 0 })
    expect(zero.text).toContain("$0.00 owed as of Dec 7, 2026.")
    expect(zero.h.ledger.accounts[1]!.known.setAt).toBeDefined()
    expect(Object.is(zero.h.ledger.accounts[1]!.known.amount, 0)).toBe(true)
    const saved = opens(zero.h, { name: "Holiday savings", kind: "savings", balance: 1000 })
    expect([saved.h.ledger.accounts[2]!.includeInCash, balance(saved.h, 2)]).toEqual([true, $(1000)])
    expect(opens(home(), { ...card, name: "Visa", lastDigits: "••••4321" }).h.importing.links[0]!.importKey).toBe("4321")
  })
  it("names one that's there already, and changes nothing", () => {
    const { h } = opens(home(), { ...card, balance: 610.25 }), again = opens(h, { name: "visa ••4321", kind: "creditCard", balance: 300 }), other = opens(h, { ...card, name: "Rewards card" })
    expect([again.h, again.did, other.h, other.did]).toEqual([h, undefined, h, undefined])
    expect(again.text).toBe("There's already a credit card account called Visa ••4321 in the app: Visa ••4321 (credit card). Nothing was changed. Use that name with add_statement and the other tools, and set_balance to change its balance.")
    expect(other.text).toContain("ending in 4321")
    expect(refused(h, "add_account", { name: "Chequing", kind: "savings" })).toContain("Chequing is chequing in the app, not savings")
  })
  it.each([
    [{ lastDigits: "4520 1234 5678 4321" }, "only the last four digits"], [{ lastDigits: "4520123456784321" }, "only the last four digits"], [{ lastDigits: "321" }, "should be the last four digits"],
    [{ kind: "mortgage" }, "A mortgage is set up from its statement with set_up_mortgage. Nothing was added."], [{ kind: "cash" }, "should be chequing, savings, creditCard or loan"], [{ name: "" }, "It needs the account's name"],
    [{ balance: 10, balanceDate: "2026-12-08" }, "hasn't come yet"], [{ balanceDate: "2026-12-01" }, "goes with `balance`"], [{ balance: "lots" }, "in dollars"]
  ])("refuses %j, without saying a number back", (sent, why) => {
    const text = refused(home(), "add_account", { name: "Visa", kind: "creditCard", ...sent })
    expect(text).toContain(why)
    expect(text).not.toMatch(/4520|5678/)
  })
  it("gets its balance from its first statement, however old", () => {
    const h = opens(home(), card).h, { h: after, text } = adds(h, cardStatement)
    expect([after.ledger.accounts.length, rowsOf(after, 1).length, known(after, 1), balance(after, 1)]).toEqual([2, 3, { amount: $(-450.5), day: d("2026-11-20"), waits: false }, $(-450.5)])
    expect(text).toContain("Visa ••4321 now shows the statement's closing balance, as of Nov 20, 2026")
    const newer = adds(opens(home(), { ...card, balance: 610.25, balanceDate: "2026-12-05" }).h, cardStatement).h
    expect([known(newer, 1).amount, rowsOf(newer, 1).length]).toEqual([$(-610.25), 3])
  })
  it("gets it from its first download too, and only from the first", () => {
    const name = "VISA 4520********4321", h = opens(home(), card).h
    const first = dropped(h, name, [{ day: d("2026-11-12"), description: "BOOKSHOP", amount: $(-30.5) }, { day: d("2026-11-25"), description: "CAFE", amount: $(-6.5), balance: $(-480) }])
    expect([first.added, first.unknown, known(first.h, 1)]).toEqual([2, 0, { amount: $(-480), day: d("2026-11-25"), waits: false }])
    const older = [{ day: d("2026-10-30"), description: "GARAGE", amount: $(-90), balance: $(-400) }]
    expect(known(dropped(first.h, name, older).h, 1).amount).toBe($(-480))
    // Zero, said, is a balance.
    const set = does(allowing(h, { changing: true }), "set_balance", { account: "Visa ••4321", balance: 0 }).h
    expect(known(dropped(set, name, older).h, 1)).toEqual({ amount: 0, day: d(today), waits: false })
  })
  it("is what a statement without rows points to when there's no such account", () => {
    expect(refused(home(), "add_statement", { ...cardStatement, openingBalance: 0, closingBalance: 0, rows: [] })).toContain("the app has no such account yet. To make the account without any, use add_account")
  })
})
