import { Result } from "effect"
import * as fc from "fast-check"
import { describe, expect, it } from "vitest"
import { markAsDone } from "../src/application/dealing.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { importFile, importFiles, importWaiting, type NewAccount, proposedAccount, waitingWith } from "../src/application/import-file.ts"
import { recordTransaction } from "../src/application/transactions.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type PayeeRule, typedInPairs, typedInWithin } from "../src/contexts/importing/index.ts"
import { type Account, balanceOn, filingOf, madeUpOf, register, type RegisterRow, type TypedIn, unsound } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type AccountId, type CategoryId, type Day, Days, type LineId, type Moment, Money, type PartId } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, extra, ledger, monthly, mortgageOf, transfer } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"
import { cardOfx, itsSavings, otherBank, qfx } from "./support/statements.ts"

/* Bringing bank files into a household. */

let made = 0
const fresh = (now = 900_000_000) => ({ now: now as Moment, id: () => `ABCDEFAB-0000-4000-9000-${String(++made).padStart(12, "0")}` })
const today = d("2026-12-07")
interface Home { readonly items?: ReadonlyArray<ScheduledItem>; readonly keys?: Readonly<Record<string, string>>; readonly rules?: ReadonlyArray<PayeeRule> }
const home = (accounts: ReadonlyArray<Account>, { items = [], keys = {}, rules = [] }: Home = {}): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return {
    ...h, ledger: { ...ledger(accounts), categories: h.ledger.categories }, scheduling: { items }, payroll: {}, billing: [],
    importing: { links: accounts.flatMap((a) => (keys[a.name] ? [{ account: a.id, importKey: keys[a.name]! }] : [])), payeeRules: rules, history: [] }
  }
}
const sound = (h: Household): Household => {
  expect(unsound(h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(h))).household).toEqual(h)
  return h
}
const bringIn = (h: Household, text: string, { name = "download.csv", on = today, positiveIs }: { name?: string; on?: Day; positiveIs?: "moneyIn" | "moneyOut" } = {}) => {
  const imported = Result.getOrThrow(importFile(h, { name, text, positiveIs }, on, fresh()))
  return { ...imported, h: sound(Result.getOrThrow(change(h, imported.command))) }
}
const whyNot = (h: Household, text: string) => {
  const r = importFile(h, { name: "download.csv", text }, today, fresh())
  return Result.isFailure(r) ? r.failure.message : undefined
}
const rowsOf = (h: Household, a: Pick<Account, "id">) => register(h.ledger).filter((r) => r.account === a.id).toSorted((x, y) => x.day - y.day || x.amount - y.amount)
const say = (r: RegisterRow) => `${Days.toIso(r.day)} ${r.amount / 100} ${r.payee}`
const balance = (h: Household, a: Pick<Account, "id">, on = today) => balanceOn(h.ledger, a.id, on) / 100
const known = (h: Household, name: string) => {
  const { known: { amount, day } } = h.ledger.accounts.find((a) => a.name === name)!
  return [amount / 100, Days.toIso(day)]
}
const category = (name: string): CategoryId => demo().ledger.categories.find((c) => c.name === name)!.id
const groceries = category("Groceries")
/** A download for one account, whose rows are a day, words and dollars. */
const csv = (...rows: ReadonlyArray<readonly [string, string, number]>) =>
  `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n${
    rows.map(([day, words, n]) => `"cheq-0",${day.slice(5, 7)}/${day.slice(8)}/${day.slice(0, 4)},"${words}",,${n < 0 ? -n : ""},${n > 0 ? n : ""},`).join("\n")}\n`
const cheq = { keys: { Chequing: "cheq-0" } }
const chequing = (dollars = 3000, asOf = "2026-12-06") => account("Chequing", dollars, asOf)
const rule = (contains: string, more: Partial<PayeeRule> = {}): PayeeRule => ({ id: `ABCDEFAB-0000-4000-8000-${String(++made).padStart(12, "0")}` as PartId, contains: [contains], isTransfer: false, ...more })
const type = (h: Household, typed: Partial<TypedIn> & Pick<TypedIn, "account" | "amount" | "day" | "payee">, on: Day): Household =>
  Result.getOrThrow(change(h, Result.getOrThrow(recordTransaction(h, { kind: "spending", memo: "", ...typed }, on, fresh())).command))
const pay = (h: Household, item: { readonly name: string }, nominal: string, on: Day): Household => {
  const due = householdForecast(h, on).items.find((i) => i.name === item.name && i.nominal === d(nominal))!
  return Result.getOrThrow(change(h, Result.getOrThrow(markAsDone(h, due, on, fresh(), { day: on })).command))
}
const isExpected = (h: Household, item: { readonly name: string }, nominal: string, on: Day) => householdForecast(h, on).items.some((i) => i.name === item.name && i.nominal === d(nominal))

describe("a statement", () => {
  const both = () => {
    const a = account("Everyday", 0, "2026-10-01"), card = account("Visa", 0, "2026-10-01", { kind: "creditCard" })
    return { a, card, h: home([a, card], { keys: { Everyday: "7781234", Visa: "5560" } }) }
  }
  it("IM-44: brings in its rows and its balance, and nothing the second time", () => {
    const { a, card, h } = both(), one = bringIn(h, qfx, { name: "chequing.qfx" }), two = bringIn(one.h, cardOfx, { name: "visa.ofx" })
    expect([one.record.added, one.unknown, known(one.h, "Everyday"), balance(one.h, a)]).toEqual([5, [], [3184.52, "2026-12-04"], 3184.52])
    expect([two.record.added, known(two.h, "Visa"), rowsOf(two.h, card).length]).toEqual([3, [-1286.44, "2026-12-05"], 3])
    expect(one.says).toBe("chequing.qfx (QFX): 5 added to Everyday, 5 need a category.")
    const again = bringIn(two.h, qfx, { name: "chequing.qfx" })
    expect([again.record.added, again.record.duplicates, again.h.ledger, again.says]).toEqual([0, 5, two.h.ledger, "chequing.qfx (QFX): 0 added, 5 already here."])
    expect(again.h.importing.history.map((r) => r.fileName)).toEqual(["chequing.qfx", "visa.ofx", "chequing.qfx"])
    expect(one.record).toMatchObject({ firstDay: d("2026-11-13"), lastDay: d("2026-12-04"), accountNames: ["Everyday"], accountIDs: [a.id], needsReview: 5 })
  })
  it("IM-45: a later one adds what's new, though its balance is on another row", () => {
    const { h } = both(), one = bringIn(h, qfx).h
    const later = qfx.replace("</BANKTRANLIST>", "<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261208<TRNAMT>-96.10<FITID>90006<NAME>HYDRO</STMTTRN>\n</BANKTRANLIST>")
      .replace("3184.52<DTASOF>20261204", "3088.42<DTASOF>20261208")
    const two = bringIn(one, later, { on: d("2026-12-09") })
    expect([two.record.added, two.record.duplicates, known(two.h, "Everyday")]).toEqual([1, 5, [3088.42, "2026-12-08"]])
  })
  it("IM-55, IM-35: its balance is as of its own day, never ahead, and an older one changes nothing", () => {
    const asOf7 = qfx.replace("3184.52<DTASOF>20261204", "3184.52<DTASOF>20261207120000.000[-7:MST]")
    const after = (day: string, on = "2026-12-09") => {
      const a = account("Everyday", 1000, day)
      return known(bringIn(home([a], { keys: { Everyday: "7781234" } }), asOf7, { on: d(on) }).h, "Everyday")
    }
    expect([after("2026-12-05"), after("2026-12-08"), after("2026-12-05", "2026-12-06")]).toEqual([[3184.52, "2026-12-07"], [1000, "2026-12-08"], [3184.52, "2026-12-06"]])
  })
  it("the same numbers and ids in two accounts are two accounts' rows", () => {
    const statement = (type: string, payee: string) => qfx.replace("000-7781234<ACCTTYPE>CHECKING", `0004410<ACCTTYPE>${type}`).replaceAll("<NAME>", `<NAME>${payee} `)
    const a = account("Everyday", 0, "2026-10-01"), b = account("Savings", 0, "2026-10-01", { kind: "savings" })
    const h = home([a, b], { keys: { Everyday: "Checking 0004410", Savings: "Savings 0004410" } })
    const two = bringIn(bringIn(h, statement("CHECKING", "HARDWARE")).h, statement("SAVINGS", "BOOKSHOP"))
    expect([two.record.added, two.record.duplicates, bringIn(two.h, statement("SAVINGS", "BOOKSHOP")).record.duplicates]).toEqual([5, 0, 5])
  })
  it("one for an account that isn't known waits until someone says whose it is", () => {
    const a = account("Everyday", 0, "2026-10-01"), card = account("Visa", 0, "2026-10-01", { kind: "creditCard" })
    const h = home([a, card], { keys: { Everyday: "7781234" } }), first = bringIn(h, cardOfx, { name: "visa.ofx" })
    expect([first.record.added, first.record.problem, first.h.ledger]).toEqual([0, "No account matched, so nothing was added. Say which account it's for, or import it again to be asked.", h.ledger])
    expect(first.says).toBe("visa.ofx (OFX): 0 added. No account for: Card 4500000000005560.")
    const { waiting: [waits] } = importFiles(h, [{ name: "visa.ofx", text: cardOfx }], today, fresh())
    const say = (to: AccountId | NewAccount) => sound(Result.getOrThrow(change(first.h, Result.getOrThrow(importWaiting(first.h, waits!, to, today, fresh())).command)))
    const old = say(card.id), made = say(proposedAccount(waits!.unknown))
    expect([old.importing.history[0], known(old, "Visa")]).toMatchObject([{ added: 3, accountNames: ["Visa"] }, [-1286.44, "2026-12-05"]])
    expect([made.importing.history[0], made.ledger.accounts.at(-1)]).toMatchObject([{ added: 3, accountNames: ["Credit card ••5560"] }, { kind: "creditCard", includeInCash: false }])
    for (const then of [old, made]) expect(bringIn(then, cardOfx).record).toMatchObject({ added: 0, duplicates: 3 })
  })
  it("several dropped together are one change, and each says what it did", () => {
    const { card, h } = both()
    const signless = "Date,Description,Amount\n2026-12-03,COFFEE,4.50\n2026-12-04,SHOES,80.00\n"
    const files = [{ name: "chequing.qfx", text: qfx }, { name: "notes.txt", text: "hello" }, { name: "gone.csv", text: undefined }, { name: "which.csv", text: signless }, { name: "visa.ofx", text: cardOfx }, { name: "again.ofx", text: cardOfx }]
    const all = importFiles(h, files, today, fresh()), then = sound(Result.getOrThrow(change(h, all.command)))
    expect(all.says.split("\n").map((l) => l.slice(0, 40))).toEqual([
      "chequing.qfx (QFX): 5 added to Everyday,", "notes.txt: This file isn't a format the ", "gone.csv: Financy couldn't open this fil", "visa.ofx (OFX): 3 added to Visa, 3 need ", "again.ofx (OFX): 0 added, 3 already here"
    ])
    expect([all.isRefused, all.asks.map((f) => f.name), then.importing.history.length, rowsOf(then, card).length]).toEqual([false, ["which.csv"], 5, 3])
    const none = importFiles(h, [files[1]!], today, fresh())
    expect([none.isRefused, importFiles(h, [files[3]!], today, fresh())]).toMatchObject([true, { isRefused: true, says: "", asks: [{ name: "which.csv" }] }])
    expect(importFiles(h, [{ ...none, ...files[3]!, positiveIs: "moneyOut" }], today, fresh()).asks).toEqual([])
  })
  it("files for one unknown account wait together", () => {
    const h = home([account("Everyday", 0, "2026-10-01")], { keys: { Everyday: "7781234" } })
    const later = cardOfx.replaceAll("20261205", "20261206").replaceAll("C-", "D-")
    const { isRefused, waiting } = importFiles(h, [{ name: "b.ofx", text: later }, { name: "a.ofx", text: cardOfx }], today, fresh())
    expect([isRefused, waiting.length, waiting[0]!.files.map((f) => f.name), Days.toIso(waiting[0]!.unknown.to)]).toEqual([true, 1, ["b.ofx", "a.ofx"], "2026-12-06"])
    const said = Result.getOrThrow(importWaiting(h, waiting[0]!, { name: "My card", kind: "creditCard" }, today, fresh())), then = sound(Result.getOrThrow(change(h, said.command)))
    expect([said.waiting, said.isRefused, known(then, "My card")]).toEqual([[], false, [-1286.44, "2026-12-06"]])
    expect(rowsOf(then, then.ledger.accounts.at(-1)!).length).toBe(6)
  })
  it("two cards that end alike are asked about one at a time", () => {
    const h = home([account("Everyday", 0, "2026-10-01")], { keys: { Everyday: "7781234" } }), other = cardOfx.replace("4500000000005560", "5200000000005560").replaceAll("C-", "D-")
    const { waiting } = importFiles(h, [{ name: "a.ofx", text: cardOfx }, { name: "b.ofx", text: other }, { name: "c.ofx", text: cardOfx.replaceAll("C-", "E-") }], today, fresh())
    expect(waiting.map((w) => [w.unknown.accountText, w.files.map((f) => f.name)])).toEqual([["Card 4500000000005560", ["a.ofx", "c.ofx"]], ["Card 5200000000005560", ["b.ofx"]]])
    const one = sound(Result.getOrThrow(change(h, Result.getOrThrow(importWaiting(h, waiting[0]!, { name: "One", kind: "creditCard" }, today, fresh())).command)))
    // Its key is the whole number now, so the other's next file isn't taken for its own.
    expect(importFiles(one, [{ name: "b.ofx", text: other }], today, fresh()).waiting.length).toBe(1)
    expect(importFiles(one, [{ name: "a.ofx", text: cardOfx }], today, fresh()).waiting).toEqual([])
  })
  it("a file with neither names nor an account that has as much in common with two is nobody's", () => {
    const a = account("A", 0, "2026-10-01"), b = account("B", 0, "2026-10-01"), coffee = "2026-12-04,COFFEE SHOP,4.50,\n2026-12-03,BOOKS,20.00,\n"
    const [ha, hb] = ([a, b] as const).map((x) => bringIn(home([x], { keys: { [x.name]: "Bank download" } }), coffee).h) as [Household, Household]
    const nobodys: Household = { ...ha, ledger: { ...ha.ledger, accounts: [a, b], entries: [...ha.ledger.entries, ...hb.ledger.entries] }, importing: { ...ha.importing, links: [] } }
    expect(whyNot(nobodys, `2026-12-05,SHOES,80.00,\n${coffee}`)).toContain("This file could be for A or B")
  })
  it("both sides of a scheduled transfer take the amounts their bank has", () => {
    const a = chequing(3000, "2026-12-01"), b = account("Savings", 0, "2026-12-01", { kind: "savings" }), top = { ...transfer("Top up", 200, monthly(3), a, b), isEstimate: true, matchText: ["top up"] }
    const h = home([a, b], { keys: { Chequing: "cheq-0", Savings: "sav-0" }, items: [top] }), on = d("2026-12-05")
    const due = householdForecast(h, d("2026-12-02")).items.find((i) => i.name === "Top up" && i.day === d("2026-12-03"))!
    const paid = Result.getOrThrow(change(h, Result.getOrThrow(markAsDone(h, due, d("2026-12-03"), fresh())).command))
    const rows = ['"cheq-0",12/03/2026,"TOP UP",,210.00,,', '"sav-0",12/03/2026,"TOP UP",,,200.00,']
    for (const some of [rows, rows.toReversed()]) {
      const now = bringIn(paid, `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n${some.join("\n")}\n`, { on }).h
      expect([rowsOf(now, a).map((r) => r.amount), rowsOf(now, b).map((r) => r.amount)]).toEqual([[-21_000], [20_000]])
    }
  })
  it("names that differ only in their capitals are one new account", () => {
    const text = `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n"Checking 000-1234",12/03/2026,"TEA",,2.00,,\n"CHECKING 000-1234",12/04/2026,"COFFEE",,4.50,,\n`
    const { h: now, record } = bringIn(home([]), text), [only] = now.ledger.accounts
    expect([now.ledger.accounts.length, record.added, rowsOf(now, only!).map((r) => r.amount)]).toEqual([1, 2, [-200, -450]])
  })
  it("files with one name wait side by side, and one that's read again waits once", () => {
    const h = home([account("Everyday", 0, "2026-10-01")], { keys: { Everyday: "7781234" } }), name = "accountactivity.ofx"
    const later = cardOfx.replaceAll("20261205", "20261206").replaceAll("C-", "D-")
    const one = importFiles(h, [{ name, text: cardOfx }], today, fresh()).waiting, both = importFiles(h, [{ name, text: later }], today, fresh()).waiting
    expect(waitingWith(one, both).map((w) => [w.files.map((f) => f.text), w.unknown.transactions])).toEqual([[[cardOfx, later], 6]])
    expect(waitingWith(one, both).map((w) => w.id)).toEqual(one.map((w) => w.id))
    expect(waitingWith(one, importFiles(h, [{ name, text: cardOfx }], today, fresh()).waiting)).toEqual(one)
  })
  it("IM-08: a quiet month gives its balance alone", () => {
    const { card, h } = both()
    const quiet = (day: string) => `<OFX><CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS><CCACCTFROM><ACCTID>4500000000005560</ACCTID></CCACCTFROM><BANKTRANLIST></BANKTRANLIST>
      <LEDGERBAL><BALAMT>-12.00</BALAMT><DTASOF>${day}</DTASOF></LEDGERBAL></CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>`
    const one = bringIn(h, quiet("20261206"))
    expect([one.record.added, known(one.h, "Visa"), rowsOf(one.h, card), one.record.problem]).toEqual([0, [-12, "2026-12-06"], [], undefined])
    expect(bringIn(one.h, quiet("20261206")).h.ledger).toEqual(one.h.ledger)
  })
})

describe("a file and what was typed in", () => {
  const prairie = () => {
    const a = chequing(), item = bill("Prairie Mutual", 140, { ...monthly(12), shift: "after" }, a, { category: groceries, matchText: ["prairie mutual"] })
    return { a, item, h: home([a], { ...cheq, items: [item] }) }
  }
  it("IM-46: the nearest row takes the place of one marked as paid, and it's paid once", () => {
    const { a, h, item } = prairie(), on = d("2026-12-14"), paid = pay(h, item, "2026-12-12", on)
    const { h: now, record } = bringIn(paid, csv(["2026-12-14", "PRAIRIE MUTUAL INS", -140], ["2026-12-08", "E-TRANSFER SAM", -140]), { on: d("2026-12-15") })
    expect(rowsOf(now, a).map((r) => [say(r), r.category, r.posting.settles, r.posting.needsReview])).toEqual([
      ["2026-12-08 -140 E-TRANSFER SAM", undefined, undefined, true], ["2026-12-14 -140 PRAIRIE MUTUAL INS", groceries, { item: item.id, nominal: d("2026-12-12") }, undefined]
    ])
    expect([record.replacedManual, record.matched, record.needsReview, isExpected(now, item, "2026-12-12", d("2026-12-15"))]).toEqual([1, 1, 1, false])
  })
  it("a row paired with a payment keeps it from an earlier row that would match", () => {
    const { a, h, item } = prairie(), paid = pay(h, item, "2026-12-12", d("2026-12-14"))
    const { h: now } = bringIn(paid, csv(["2026-12-14", "PRAIRIE MUTUAL INS", -140], ["2026-12-11", "PRAIRIE MUTUAL INS", -140]), { on: d("2026-12-15") })
    expect(rowsOf(now, a).filter((r) => r.posting.settles).map(say)).toEqual(["2026-12-14 -140 PRAIRIE MUTUAL INS"])
  })
  it("IM-47: of two as far away, the one that names it, else the earlier. Eight days off, neither", () => {
    const took = (words: string, days: readonly [string, string]) => {
      const a = chequing(), h = type(home([a], cheq), { account: a.id, amount: $(64.2), day: d("2026-12-09"), payee: "Farmers market", memo: "typed" }, d("2026-12-13"))
      return rowsOf(bringIn(h, csv([days[1], words, -64.2], [days[0], "GAS BAR", -64.2]), { on: d("2026-12-20") }).h, a).filter((r) => r.memo === "typed").map(say)
    }
    expect(took("FARMERS MARKET", ["2026-12-06", "2026-12-12"])).toEqual(["2026-12-12 -64.2 FARMERS MARKET"])
    expect(took("CORNER HARDWARE", ["2026-12-06", "2026-12-12"])).toEqual(["2026-12-06 -64.2 GAS BAR"])
    expect(took("FARMERS MARKET", ["2026-12-01", "2026-12-17"])).toEqual(["2026-12-09 -64.2 Farmers market"])
  })
  it("the bank's copy keeps its category, note and lines, and its balance counts it once", () => {
    const a = chequing(), h = type(home([a], cheq), {
      account: a.id, amount: $(64.2), day: d("2026-12-09"), payee: "Market", memo: "squash", category: groceries, lines: [{ line: { id: fresh().id() as never, name: "Eggs" }, amount: $(4.2) }]
    }, d("2026-12-09"))
    const { h: now, record } = bringIn(h, csv(["2026-12-10", "FARMERS MARKET", -64.2]), { on: d("2026-12-11") }), [r] = rowsOf(now, a)
    expect([rowsOf(now, a).length, say(r!), r!.memo, r!.category, r!.parts.map((p) => [p.amount, p.line?.name])]).toEqual([1, "2026-12-10 -64.2 FARMERS MARKET", "squash", groceries, [[-420, "Eggs"], [-6000, undefined]]])
    expect([record.needsReview, balance(now, a, d("2026-12-11"))]).toEqual([0, 2935.8])
  })
  it("IM-49: a transfer stays one with both its sides, whatever a rule says, and each bank's row takes its own", () => {
    const a = chequing(), b = account("Savings", 100, "2026-12-06", { kind: "savings" })
    const h = type(home([a, b], { ...cheq, rules: [rule("tfr", { categoryID: groceries })] }), { kind: "transfer", account: a.id, to: b.id, amount: $(200), day: d("2026-12-08"), payee: "To savings" }, d("2026-12-08"))
    const { h: now } = bringIn(h, csv(["2026-12-09", "TFR-TO 9990001", -200]), { on: d("2026-12-10") })
    expect(register(now.ledger).map((r) => [say(r), r.isMove, r.category, r.posting.awaitingReview])).toEqual([["2026-12-09 -200 TFR-TO 9990001", true, undefined, undefined], ["2026-12-08 200 To savings", true, undefined, undefined]])
    expect([balance(now, a, d("2026-12-10")), balance(now, b, d("2026-12-10"))]).toEqual([2800, 300])
  })
  it("a transfer recorded after one bank had shown its side is still only one", () => {
    const a = chequing(), b = account("Savings", 100, "2026-12-06", { kind: "savings" }), h = home([a, b], { keys: { Chequing: "cheq-0", Savings: "sav-0" } }), on = d("2026-12-12")
    const left = csv(["2026-12-09", "TFR-TO SAVINGS", -200]), arrived = csv(["2026-12-10", "TFR-FROM CHEQUING", 200]).replace("cheq-0", "sav-0")
    for (const [first, second] of [[arrived, left], [left, arrived]] as const) {
      const recorded = type(bringIn(h, first, { on }).h, { kind: "transfer", account: a.id, to: b.id, amount: $(200), day: d("2026-12-08"), payee: "Saving" }, on)
      const now = bringIn(recorded, second, { on }).h
      expect([rowsOf(now, a).map(say), rowsOf(now, b).map(say), now.ledger.entries.filter((e) => e.kind === "recorded").length]).toEqual([["2026-12-09 -200 TFR-TO SAVINGS"], ["2026-12-10 200 TFR-FROM CHEQUING"], 1])
      expect([balance(now, a, on), balance(now, b, on), bringIn(now, first, { on }).record.duplicates]).toEqual([2800, 300, 1])
    }
  })
  it("a payment that was recorded with another amount is the bank's now, not one more", () => {
    const a = chequing(), item = bill("Hydro", 100, monthly(8), a, { amountVaries: true, matchText: ["hydro"], category: groceries })
    const paid = pay(home([a], { ...cheq, items: [item] }), item, "2026-12-08", d("2026-12-08"))
    const { h: now, record } = bringIn(paid, csv(["2026-12-09", "HYDRO CO", -112.4]), { on: d("2026-12-10") })
    expect([rowsOf(now, a).map(say), rowsOf(now, a)[0]!.category, record.replacedManual, balance(now, a, d("2026-12-10"))]).toEqual([["2026-12-09 -112.4 HYDRO CO"], groceries, 1, 2887.6])
  })
  it("one between two accounts changes on both sides, unless the other's bank has said what it was", () => {
    const a = chequing(), b = account("Savings", 100, "2026-12-06", { kind: "savings" }), item = transfer("Save", 200, monthly(8), a, b, { amountVaries: true, matchText: ["tfr"] })
    const h = home([a, b], { keys: { Chequing: "cheq-0", Savings: "sav-0" }, items: [item] }), paid = pay(h, item, "2026-12-08", d("2026-12-08")), on = d("2026-12-10")
    const left = csv(["2026-12-09", "TFR-TO SAVINGS", -210]), arrived = csv(["2026-12-08", "TFR-FROM CHEQUING", 200]).replace("cheq-0", "sav-0")
    const one = bringIn(paid, left, { on }).h
    expect([balance(one, a, on), balance(one, b, on), register(one.ledger).length]).toEqual([2790, 310, 2])
    const two = bringIn(bringIn(paid, arrived, { on }).h, left, { on }).h
    expect([balance(two, a, on), balance(two, b, on), register(two.ledger).map((r) => [r.isMove, r.posting.bank?.description])]).toEqual([2790, 300, [[true, "TFR-FROM CHEQUING"], [true, "TFR-TO SAVINGS"]]])
  })
})

describe("a file and what's scheduled", () => {
  it("IM-51: a bill that varies is matched $20 off, and takes its category", () => {
    const a = chequing(), item = bill("Internet", 80, monthly(8), a, { amountVaries: true, matchText: ["fibre"], category: groceries }), h = home([a], { ...cheq, items: [item] })
    const { h: now, record } = bringIn(h, csv(["2026-12-09", "NORTH FIBRE CO", -100]), { on: d("2026-12-10") }), [r] = rowsOf(now, a)
    expect([r!.posting.settles, r!.category, r!.posting.needsReview, r!.posting.awaitingReview, record.matched]).toEqual([{ item: item.id, nominal: d("2026-12-08") }, groceries, undefined, undefined, 1])
    expect(isExpected(now, item, "2026-12-08", d("2026-12-10"))).toBe(false)
  })
  it("one that doesn't vary only within 2%, and one with no words only to the cent within three days", () => {
    const matched = (item: (a: Account) => ScheduledItem, day: string, words: string, dollars: number) => {
      const a = chequing()
      return bringIn(home([a], { ...cheq, items: [item(a)] }), csv([day, words, dollars]), { on: d("2026-12-20") }).record.matched
    }
    const rent = (a: Account) => bill("Rent", 1000, monthly(10), a, { matchText: ["rent"] }), bare = (a: Account) => bill("Rent", 1000, monthly(10), a)
    expect([matched(rent, "2026-12-10", "RENT", -1020), matched(rent, "2026-12-10", "RENT", -1020.01), matched(rent, "2026-12-19", "RENT", -1000), matched(rent, "2026-12-20", "RENT", -1000),
      matched(rent, "2026-12-04", "RENT", -1000), matched(rent, "2026-12-03", "RENT", -1000), matched(rent, "2026-12-10", "RENT", 1000), matched(rent, "2026-12-10", "SHOES", -1000)]).toEqual([1, 0, 1, 0, 1, 0, 0, 0])
    expect([matched(bare, "2026-12-13", "ANY", -1000), matched(bare, "2026-12-14", "ANY", -1000), matched(bare, "2026-12-10", "ANY", -1000.01)]).toEqual([1, 0, 0])
  })
  it("a moved payment is found by the day it's on, or the one it was planned for", () => {
    const a = chequing(), moved = (day: string) => {
      const item = bill("Rent", 1000, monthly(10), a, { matchText: ["rent"], moved: [{ from: d("2026-12-10"), to: d("2026-12-28") }] })
      return bringIn(home([a], { ...cheq, items: [item] }), csv([day, "RENT", -1000]), { on: d("2026-12-31") }).record.matched
    }
    expect([moved("2026-12-10"), moved("2026-12-28"), moved("2026-12-20")]).toEqual([1, 1, 0])
  })
  it("a transfer's two sides become one, whichever came first", () => {
    const a = chequing(), b = account("Savings", 100, "2026-12-06", { kind: "savings" }), item = transfer("Save", 200, monthly(8), a, b, { matchText: ["tfr-to"] })
    const h = home([a, b], { keys: { Chequing: "cheq-0", Savings: "sav-0" }, items: [item] }), on = d("2026-12-12")
    const left = csv(["2026-12-08", "TFR-TO SAVINGS", -200]), arrived = csv(["2026-12-10", "TFR-FROM CHEQUING", 200]).replace("cheq-0", "sav-0")
    for (const files of [[left, arrived], [arrived, left]]) {
      const now = files.reduce((so, f) => bringIn(so, f, { on }).h, h), entries = now.ledger.entries.filter((e) => e.kind === "recorded")
      expect([entries.length, rowsOf(now, a).map(say), rowsOf(now, b).map(say)]).toEqual([1, ["2026-12-08 -200 TFR-TO SAVINGS"], ["2026-12-10 200 TFR-FROM CHEQUING"]])
      expect([balance(now, a, on), balance(now, b, on), register(now.ledger).some((r) => r.posting.needsReview)]).toEqual([2800, 300, false])
      expect(files.map((f) => bringIn(now, f, { on }).record.duplicates)).toEqual([1, 1])
    }
  })
  it("what the side that arrived was said to be for stays when its other side comes", () => {
    const a = chequing(), b = account("Savings", 100, "2026-12-06", { kind: "savings" }), item = transfer("Save", 200, monthly(8), a, b, { matchText: ["tfr-to"] }), on = d("2026-12-12")
    const h = home([a, b], { keys: { Chequing: "cheq-0", Savings: "sav-0" }, items: [item] }), first = bringIn(h, csv(["2026-12-10", "TFR-FROM CHEQUING", 200]).replace("cheq-0", "sav-0"), { on }).h
    const said = [{ amount: $(150), category: groceries, line: { id: fresh().id() as LineId, name: "For the shop" } }, { amount: $(50) }]
    const split = { ...first, ledger: { ...first.ledger, entries: first.ledger.entries.map((e) => (e.kind === "recorded" ? madeUpOf(e, rowsOf(first, b)[0]!.row, said) : e)) } }
    const now = bringIn(split, csv(["2026-12-08", "TFR-TO SAVINGS", -200]), { on }).h
    expect([now.ledger.entries.filter((e) => e.kind === "recorded").length, rowsOf(now, b)[0]!.parts]).toEqual([1, said])
    // Also when someone recorded both sides in between.
    const between = bringIn(pay(split, item, "2026-12-08", on), csv(["2026-12-08", "TFR-TO SAVINGS", -200]), { on }).h
    expect([between.ledger.entries.filter((e) => e.kind === "recorded").length, rowsOf(between, b).map((r) => r.parts), balance(between, b, on)]).toEqual([1, [said], 300])
  })
  it("the side that arrived is found when tax was kept from what left", () => {
    const a = chequing(), b = account("Savings", 100, "2026-12-06", { kind: "savings" }), item = transfer("Save", 250, monthly(8), a, b, { matchText: ["tfr-to"] }), on = d("2026-12-12"), tax = category("Income tax")
    const h = home([a, b], { keys: { Chequing: "cheq-0", Savings: "sav-0" }, items: [item] }), first = bringIn(h, csv(["2026-12-10", "TFR-FROM CHEQUING", 200]).replace("cheq-0", "sav-0"), { on }).h
    const paid = pay(first, item, "2026-12-08", on), kept = { ...paid, ledger: { ...paid.ledger, entries: paid.ledger.entries.map((e): typeof e => (e.kind !== "recorded" || !e.postings.some((p) => p.to === "account" && p.account === a.id) ? e
      : { ...e, postings: [...e.postings.map((p) => (p.to === "account" && p.account === b.id ? { ...p, amount: $(200) } : p)), { to: "category", category: tax, amount: $(50) }] })) } }
    const now = bringIn(kept, csv(["2026-12-08", "TFR-TO SAVINGS", -250]), { on }).h
    expect([rowsOf(now, a).map((r) => r.amount), rowsOf(now, b).map((r) => r.amount), now.ledger.entries.flatMap((e) => (e.kind === "recorded" ? e.postings : [])).filter((p) => p.to === "category").map((p) => p.amount)]).toEqual([[$(-250)], [$(200)], [$(50)]])
  })
  it("a row of nothing pays nothing", () => {
    const a = chequing(), item = bill("Parking", 15, monthly(10), a, { isEstimate: true, matchText: ["parking"] }), on = d("2026-12-12")
    const now = bringIn(home([a], { ...cheq, items: [item] }), csv(["2026-12-10", "PARKING NOTE", 0], ["2026-12-11", "SHOES", -20]), { on }).h
    expect(rowsOf(now, a).map((r) => r.posting.settles)).toEqual([undefined, undefined])
  })
  it("two moves that no schedule knows become one when they fit only each other", () => {
    const a = chequing(), b = account("Savings", 100, "2026-12-06", { kind: "savings" }), c = account("Holidays", 100, "2026-12-06", { kind: "savings" }), on = d("2026-12-14")
    const h = home([a, b, c], { keys: { Chequing: "cheq-0", Savings: "sav-0", Holidays: "hol-0" }, rules: [rule("tfr", { isTransfer: true })] })
    const into = (key: string, day: string, words = "TFR-FROM CHEQUING") => csv([day, words, 200]).replace("cheq-0", key)
    const left = csv(["2026-12-08", "TFR-TO SAVINGS", -200]), entries = (...files: ReadonlyArray<string>) => files.reduce((so, f) => bringIn(so, f, { on }).h, h).ledger.entries.filter((e) => e.kind === "recorded").length
    expect([entries(left, into("sav-0", "2026-12-10")), entries(into("sav-0", "2026-12-10"), left)]).toEqual([1, 1])
    const now = bringIn(bringIn(h, left, { on }).h, into("sav-0", "2026-12-10"), { on }).h
    expect([balance(now, a, on), balance(now, b, on), register(now.ledger).map((r) => r.isMove), bringIn(now, left, { on }).record.duplicates]).toEqual([2800, 300, [true, true], 1])
    // Too far apart, not a move, or as well another's.
    expect([entries(left, into("sav-0", "2026-12-12")), entries(left, into("sav-0", "2026-12-10", "GIFT"))]).toEqual([2, 2])
    const either = [into("sav-0", "2026-12-10"), into("hol-0", "2026-12-09")].map((f) => f.split("\n")[1]!).join("\n")
    expect(entries(`${left.split("\n")[0]}\n${either}\n`, left)).toBe(3)
  })
  it("a side that's another row's stays when two stood for the first", () => {
    const a = chequing(), b = account("Savings", 100, "2026-12-06", { kind: "savings" }), item = transfer("Save", 200, monthly(8), a, b, { matchText: ["tfr"] }), on = d("2026-12-12")
    const h = home([a, b], { keys: { Chequing: "cheq-0", Savings: "sav-0" }, items: [item] })
    const typed = type(pay(h, item, "2026-12-08", d("2026-12-08")), { account: a.id, amount: $(200), day: d("2026-12-10"), payee: "Tfr" }, on)
    const both = csv(["2026-12-10", "TFR-TO SAVINGS", -200], ["2026-12-10", "TFR-FROM CHEQUING", 200]).replace(/"cheq-0"(?=.*TFR-FROM)/, '"sav-0"')
    const { h: now } = bringIn(typed, both, { on })
    expect([rowsOf(now, a).map(say), rowsOf(now, b).map(say)]).toEqual([["2026-12-10 -200 TFR-TO SAVINGS"], ["2026-12-10 200 TFR-FROM CHEQUING"]])
    expect([balance(now, a, on), balance(now, b, on)]).toEqual([2800, 300])
  })
  it("IM-50: the mortgage's payment is the row its words name, in interest, principal and tax", () => {
    const a = chequing(5000, "2026-11-25"), house = account("Mortgage", -200_000, "2026-11-25", { kind: "mortgage", includeInCash: false })
    const base = home([a, house], cheq), h: Household = { ...base, mortgage: mortgageOf(house, a, { paymentMatchText: ["loan"] }) }, on = d("2026-12-05")
    const file = csv(["2026-12-04", "TRANSFER OUT TO LOAN", -1500], ["2026-11-28", "E-TRANSFER", -1500])
    const due = householdForecast(h, d("2026-12-01")).items.find((i) => i.source.kind === "mortgagePayment")!
    const paid = Result.getOrThrow(change(h, Result.getOrThrow(markAsDone(h, due, d("2026-12-01"), fresh())).command))
    for (const [from, replaced] of [[h, undefined], [paid, 1]] as const) {
      const { h: now, record } = bringIn(from, file, { on }), r = rowsOf(now, a).find((r) => r.posting.settles)!
      expect([say(r), record.replacedManual, r.isMove, r.parts.map((p) => p.line?.name), Money.sum(r.parts.map((p) => p.amount)), r.parts.every((p) => p.category)])
        .toEqual(["2026-12-04 -1500 TRANSFER OUT TO LOAN", replaced, true, ["Interest", "Principal", "Property tax"], -150_000, true])
    }
  })
  it("the mortgage's payment and an extra are one move each with what the mortgage's own statement shows, whichever comes first", () => {
    const a = chequing(5000, "2026-11-25"), house = account("Mortgage", -200_000, "2026-11-25", { kind: "mortgage", includeInCash: false }), on = d("2026-12-05")
    const h: Household = { ...home([a, house], { keys: { Chequing: "cheq-0", Mortgage: "loan-1" } }), mortgage: mortgageOf(house, a, { paymentMatchText: ["loan"], extras: [{ ...extra("Extra", 300, monthly(3)), matchText: ["lump"] }] }) }
    const left = csv(["2026-12-01", "TRANSFER OUT TO LOAN", -1500], ["2026-12-03", "LUMP SUM", -300]), arrived = csv(["2026-12-02", "PAYMENT", 1500], ["2026-12-03", "PREPAYMENT", 300]).replaceAll("cheq-0", "loan-1")
    for (const files of [[left, arrived], [arrived, left]]) {
      const now = files.reduce((so, f) => bringIn(so, f, { on }).h, h), entries = now.ledger.entries.filter((e) => e.kind === "recorded")
      expect(entries.map((e) => [e.isMove, e.postings.map((p) => p.to)])).toEqual([[true, ["account", "account"]], [true, ["account", "account"]]])
      expect([rowsOf(now, a).map(say).toSorted(), rowsOf(now, house).map((r) => r.amount).toSorted()]).toEqual([["2026-12-01 -1500 TRANSFER OUT TO LOAN", "2026-12-03 -300 LUMP SUM"], [150_000, 30_000]])
    }
  })
  it("a line someone wrote on the mortgage's payment stays, also under one of its categories", () => {
    const a = chequing(5000, "2026-11-25"), house = account("Mortgage", -200_000, "2026-11-25", { kind: "mortgage", includeInCash: false })
    const h: Household = { ...home([a, house], cheq), mortgage: mortgageOf(house, a, { paymentMatchText: ["loan"] }) }, on = d("2026-12-05")
    const paid = bringIn(h, csv(["2026-12-04", "TRANSFER OUT TO LOAN", -1500]), { on }).h, r = rowsOf(paid, a)[0]!, tax = category("Property tax")
    const parts = [{ amount: Money.cents(-140_000), category: category("Principal"), line: { id: r.parts[0]!.line!.id, name: "Principal" } }, { amount: Money.cents(-10_000), category: tax, line: { id: r.parts[1]!.line!.id, name: "Escrow adjustment" } }]
    const own: Household = { ...paid, ledger: { ...paid.ledger, entries: paid.ledger.entries.map((e) => (e.kind === "recorded" && e.id === r.entry ? madeUpOf(e, r.row, parts) : e)) } }
    const after = bringIn(own, csv(["2026-12-05", "BAKERY", -12]), { on }).h
    expect(rowsOf(after, a).find((x) => x.row === r.row)!.parts.map((p) => [p.line!.name, p.amount])).toEqual([["Principal", -140_000], ["Escrow adjustment", -10_000]])
  })
  it("lines a person changed stay as they are, also by the names the app gives them", () => {
    const a = chequing(5000, "2026-11-25"), house = account("Mortgage", -200_000, "2026-11-25", { kind: "mortgage", includeInCash: false })
    const h: Household = { ...home([a, house], cheq), mortgage: mortgageOf(house, a, { paymentMatchText: ["loan"] }) }, on = d("2026-12-05")
    const paid = bringIn(h, csv(["2026-12-04", "TRANSFER OUT TO LOAN", -1500]), { on }).h, r = rowsOf(paid, a)[0]!
    const lines = r.parts.map(({ amount, category, line }) => ({ amount: Money.negate(amount), category, line: line! })), [first, second] = lines
    const changed = [{ ...first!, amount: Money.add(first!.amount, $(100)) }, { ...second!, amount: Money.subtract(second!.amount, $(100)) }, ...lines.slice(2)]
    const { parts } = filingOf({ kind: "spending", account: a.id, amount: $(1500), day: r.day, payee: r.payee, memo: r.memo, category: undefined, lines: changed })
    const own: Household = { ...paid, ledger: { ...paid.ledger, entries: paid.ledger.entries.map((e) => (e.kind === "recorded" && e.id === r.entry ? madeUpOf(e, r.row, parts) : e)) } }
    const after = rowsOf(bringIn(own, csv(["2026-12-05", "BAKERY", -12]), { on }).h, a).find((x) => x.row === r.row)!
    expect(after.parts.map((p) => [p.line!.name, -p.amount])).toEqual(changed.map((l) => [l.line.name, l.amount]))
  })
  it("an item that stands for the mortgage's payment doesn't match in its place", () => {
    const a = chequing(5000, "2026-11-25"), house = account("Mortgage", -200_000, "2026-11-25", { kind: "mortgage", includeInCash: false })
    const terms = mortgageOf(house, a, { paymentMatchText: ["loan"] }), standsIn: ScheduledItem = { ...bill("Old mortgage", 42, monthly(3), a), id: terms.paymentRuleID, matchText: ["bakery"] }
    const { h, record } = bringIn({ ...home([a, house], { ...cheq, items: [standsIn] }), mortgage: terms }, csv(["2026-12-03", "BAKERY", -42]), { on: d("2026-12-05") })
    expect([record.matched, rowsOf(h, a)[0]!.isMove]).toEqual([0, false])
  })
})

describe("filing as it comes in", () => {
  const filed = (words: string, ...rules: ReadonlyArray<PayeeRule>) => {
    const a = chequing(), { h, record } = bringIn(home([a], { ...cheq, rules }), csv(["2026-12-07", words, -20])), [r] = rowsOf(h, a)
    return { payee: r!.payee, memo: r!.memo, category: r!.category, isMove: r!.isMove, waits: r!.posting.awaitingReview, needs: r!.posting.needsReview, words: r!.posting.bank!.description, record }
  }
  it("IM-52: by the first rule that says where it goes, and it waits for a look", () => {
    expect(filed("CORNER STORE 12", rule("corner"), rule("corner store", { categoryID: groceries }))).toMatchObject({ category: groceries, waits: true, needs: undefined, record: { needsReview: 0 } })
    expect(filed("TFR 1", rule("tfr", { isTransfer: true }))).toMatchObject({ isMove: true, waits: true, needs: undefined })
    expect(filed("INDIGO PARKING", rule("Indigo", { whole: true, categoryID: groceries }))).toMatchObject({ category: undefined, needs: true })
    expect(filed("  indigo   books ", rule("Indigo books", { whole: true, categoryID: groceries }))).toMatchObject({ category: groceries })
  })
  it("IM-53: a new name comes from the first that fits and has one, and the bank's words are kept", () => {
    expect(filed("CORNER STORE 12", rule("corner", { renameTo: "Corner Store" }), rule("store", { categoryID: groceries, renameTo: "No" })))
      .toMatchObject({ payee: "Corner Store", memo: "CORNER STORE 12", words: "CORNER STORE 12", category: groceries })
    expect(filed("CORNER STORE 12", rule("store", { categoryID: groceries }), rule("corner", { renameTo: "Corner Store" }))).toMatchObject({ payee: "Corner Store", category: groceries })
  })
})

describe("a CSV that nothing knows, after setup", () => {
  const start = () => {
    const a = account("Everyday", 0, "2026-10-01"), one = bringIn(home([a], { keys: { Everyday: "7781234" } }), qfx).h
    return { a, h: one }
  }
  const setUp = () => {
    const { h } = bringIn(home([]), otherBank, { name: "chequing.csv" })
    return { h, chequing: h.ledger.accounts[0]! }
  }
  const names = (h: Household) => h.ledger.accounts.map((a) => a.name)
  it("IM-36: makes an account that keeps its layout, and the next file reads without guessing", () => {
    const { h } = start(), one = bringIn(h, otherBank, { name: "other-bank.csv" }), mine = one.h.ledger.accounts.at(-1)!
    expect([one.record.added, one.unknown, one.says]).toEqual([4, [], "other-bank.csv (CSV): 4 added to the new account New account, 4 need a category."])
    expect([mine.kind, known(one.h, mine.name), balance(one.h, mine), rowsOf(one.h, mine).map((r) => r.amount / 100)]).toEqual(["chequing", [1613.13, "2026-12-04"], 1613.13, [2480.12, -1650, -200, -16.99]])
    const two = bringIn(one.h, "Date,Description,Withdrawals,Deposits,Balance\n2026-12-05,COFFEE SHOP,4.50,,1608.63\n2026-12-06,BOOK NOOK,18.40,,1590.23\n")
    expect([two.record.accountNames, two.record.added, known(two.h, mine.name), two.h.ledger.accounts.length]).toEqual([["New account"], 2, [1590.23, "2026-12-06"], 2])
  })
  it("one that can't be settled changes nothing, and one that only needs a word asks for it", () => {
    const { h } = start(), unsure = "Date,Description,Amount\n2026-12-01,RENT MAPLE COURT,1650.00\n2026-12-02,COFFEE SHOP,4.50\n2026-12-03,PAYROLL NORTHWIND,2480.12\n"
    expect(whyNot(h, unsure)).toBe("Financy can't tell whether the positive amounts in this file are money in or money out.")
    const total = (positiveIs: "moneyIn" | "moneyOut") => {
      const { h: now } = bringIn(h, unsure, { positiveIs })
      return Money.sum(rowsOf(now, now.ledger.accounts.at(-1)!).map((r) => r.amount))
    }
    expect([total("moneyIn"), total("moneyOut")]).toEqual([413_462, -413_462])
    expect(whyNot(h, "Date,Description,Amount\n03/04/2026,COFFEE SHOP,-4.50\n05/04/2026,BOOKS,-20.00\n")).toContain("whether its dates put the day or the month first")
  })
  it("its name says what kind it is, and an unused account of that kind is filled", () => {
    const { h } = start(), other = account("Rainy day", 0, "2026-12-07", { kind: "savings" })
    const withOne = Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "openAccount", account: other, entry: fresh().id() as never } }))
    const filled = bringIn(withOne, itsSavings, { name: "savings.csv" }), made = bringIn(h, itsSavings, { name: "savings.csv" })
    expect([filled.record.accountNames, known(filled.h, "Rainy day"), balance(filled.h, other)]).toEqual([["Rainy day"], [8404.1, "2026-12-02"], 8404.1])
    expect([made.record.accountNames, made.h.ledger.accounts.at(-1)!.kind]).toEqual([["Savings"], "savings"])
  })
  it("IM-37: one laid out like another account's, for the same days, is an account of its own", () => {
    const { chequing, h } = setUp(), two = bringIn(h, itsSavings, { name: "savings.csv" })
    expect([names(two.h), rowsOf(two.h, chequing), known(two.h, chequing.name)]).toEqual([["Chequing", "Savings"], rowsOf(h, chequing), [1613.13, "2026-12-04"]])
    // Each one's next file carries on from its own balance.
    const next = (line: string) => bringIn(two.h, `Date,Description,Withdrawals,Deposits,Balance\n${line}\n`).record.accountNames
    expect([next("2026-12-05,INTEREST BONUS,,1.00,8405.10"), next("2026-12-05,COFFEE SHOP,4.50,,1608.63")]).toEqual([["Savings"], ["Chequing"]])
    expect(whyNot(two.h, "Date,Description,Withdrawals,Deposits,Balance\n2026-12-01,TFSA CONTRIBUTION,,500.00,500.00\n2026-12-03,TFSA INTEREST,,0.50,500.50\n"))
      .toBe("This file could be for Chequing or Savings: their statements are laid out the same way, and it doesn't say which account it's from.")
  })
  it("more of the same account goes there", () => {
    const { h } = setUp(), more = bringIn(h, `${otherBank}2026-12-05,COFFEE SHOP,4.50,,1608.63\n`)
    expect([more.record.added, more.record.duplicates, known(more.h, "Chequing")]).toEqual([1, 4, [1608.63, "2026-12-05"]])
  })
  it("IM-38, IM-42: a later file with another balance is another account's, and after a gap it's still more of it", () => {
    const { chequing, h } = setUp(), on = d("2027-01-20")
    for (const [first, isApart] of [["2026-12-05", true], ["2026-12-11", true], ["2026-12-12", false], ["2027-01-11", false]] as const) {
      const now = bringIn(h, `Date,Description,Withdrawals,Deposits,Balance\n${first},INTEREST,,4.10,8408.20\n`, { on })
      expect([first, now.record.added, now.h.ledger.accounts.length, rowsOf(now.h, chequing).length]).toEqual([first, 1, isApart ? 2 : 1, isApart ? 4 : 5])
      expect(known(now.h, chequing.name)[0]).toBe(isApart ? 1613.13 : 8408.2)
    }
  })
  it("IM-25, IM-26: a balance settles which way the amounts go for an account that isn't a debt", () => {
    const deposits = (withBalance: boolean) => ["2026-11-02,PAY,1000.00,1500.00", "2026-11-16,PAY,1000.00,2500.00", "2026-11-20,FEE,-5.00,2495.00", "2026-11-30,PAY,1000.00,3495.00"]
      .reduce((so, l) => `${so}${withBalance ? l : l.slice(0, l.lastIndexOf(","))}\n`, `Account,Date,Description,Amount${withBalance ? ",Balance" : ""}\n`).replace(/^2/gm, "000-7781234,2")
    const { a, h } = start(), card = account("Visa", 0, "2026-10-01", { kind: "creditCard" })
    expect([bringIn(h, deposits(true)).record.added, whyNot(h, deposits(false))]).toEqual([4, "Financy can't tell whether the positive amounts in this file are money in or money out."])
    expect(Money.sum(rowsOf(bringIn(h, deposits(true)).h, a).filter((r) => r.day < d("2026-12-01") && r.payee !== "PAYROLL NORTHWIND LOGISTICS").map((r) => r.amount))).toBe(299_500)
    const cards = home([card], { keys: { Visa: "7781234" } })
    expect(whyNot(cards, deposits(true))).toContain("money in or money out")
    expect(rowsOf(bringIn(cards, deposits(true), { positiveIs: "moneyOut" }).h, card).map((r) => r.amount / 100)).toEqual([-1000, -1000, 5, -1000])
  })
})

describe("a file with neither names nor an account in it", () => {
  const plain = (...rows: ReadonlyArray<string>) => rows.map((r) => `${r}\n`).join("")
  const november = plain("2026-11-20,COFFEE SHOP,4.50,", "2026-11-13,PAYROLL,,2480.12"), december = plain("2026-12-04,BOOKS,20.00,", "2026-11-20,COFFEE SHOP,4.50,")
  it("IM-40, IM-41: the next goes where the first one did, and one that could be either's is refused", () => {
    const one = bringIn(home([]), november).h, two = bringIn(one, december)
    expect([two.record.added, two.record.duplicates, two.h.ledger.accounts.length]).toEqual([1, 1, 1])
    // A later one shares no days with the only account such files came into.
    expect(bringIn(two.h, plain("2026-12-06,GYM,42.00,")).record.accountNames).toEqual(["New account"])
    const other = bringIn(two.h, plain("2026-11-18,SHOES,80.00,", "2026-12-01,HATS,10.00,"))
    expect(other.h.ledger.accounts.length).toBe(2)
    expect(bringIn(other.h, plain("2026-12-05,SOCKS,8.00,", "2026-12-01,HATS,10.00,")).record).toMatchObject({ added: 1, duplicates: 1 })
    expect(whyNot(other.h, plain("2026-12-06,GYM,42.00,"))).toContain("This file could be for")
  })
})

it("IM-33: a household with one unused chequing account has it filled, and a card gets its own", () => {
  const a = account("Chequing", 0, "2026-12-07"), one = bringIn(home([a]), qfx, { name: "chequing.qfx" })
  expect([one.record.accountNames, one.says, known(one.h, "Chequing"), balance(one.h, a)]).toEqual([["Chequing"], "chequing.qfx (QFX): 5 added to Chequing, 5 need a category.", [3184.52, "2026-12-04"], 3184.52])
  expect(one.h.importing.links).toEqual([{ account: a.id, importKey: "Checking 000-7781234" }])
  const two = bringIn(one.h, cardOfx)
  expect([two.record.added, two.unknown.map((u) => u.name)]).toEqual([0, ["Credit card ••5560"]])
})

it("IM-48: whatever order a file is in, the same days pair with what was typed in, the nearest first, and the money adds up", async () => {
  const start = d("2026-11-01"), amounts = [$(-10), $(-20), $(10)], one = fc.record({ off: fc.nat(29), amount: fc.constantFrom(...amounts), words: fc.constantFrom("BAKERY", "GARAGE", "ROW") })
  await fc.assert(fc.property(fc.array(one, { minLength: 1, maxLength: 6 }), fc.array(one, { minLength: 1, maxLength: 8 }).chain((rows) => fc.tuple(fc.constant(rows), fc.shuffledSubarray(rows, { minLength: rows.length }))), (typed, [rows, shuffled]) => {
    const account = "A" as AccountId, dated = ({ amount, off, words }: typeof typed[number]) => ({ account, amount, day: Days.addDays(start, off), words, names: [words] })
    const pairs = (file: typeof rows) => [...typedInPairs(file.map(dated), typed.map(dated))].map(([row, entry]) => ({ r: file[row]!, t: typed[entry]!, entry, row }))
    const mine = pairs(rows)
    // The same days, however the file is ordered.
    const days = (p: typeof mine) => p.map(({ r, t }) => `${t.off} ${t.amount} ${r.off}`).toSorted()
    expect(days(pairs(shuffled))).toEqual(days(mine))
    expect([new Set(mine.map((p) => p.row)).size, new Set(mine.map((p) => p.entry)).size]).toEqual([mine.length, mine.length])
    expect(mine.every(({ r, t }) => r.amount === t.amount && Math.abs(r.off - t.off) <= typedInWithin)).toBe(true)
    // Nothing nearer to an entry than its own row is free, or held by an entry further off.
    typed.forEach((t, entry) => {
      const own = mine.find((p) => p.entry === entry), gap = own ? Math.abs(own.r.off - t.off) : typedInWithin + 1
      rows.forEach((r, row) => {
        const apart = Math.abs(r.off - t.off), holder = mine.find((p) => p.row === row)
        if (r.amount === t.amount && apart < gap) expect(holder && Math.abs(holder.t.off - r.off) <= apart).toBe(true)
      })
    })
  }), { numRuns: 300 })
})

it("IM-56: a mortgage's balance that's known for a later day stays", () => {
  const a = chequing(), house = account("Mortgage", -200_000, "2026-12-01", { kind: "mortgage", includeInCash: false })
  const h = (balanceKnown: string): Household => ({ ...home([a, house], { keys: { Mortgage: "loan-1" } }), mortgage: { ...mortgageOf(house, a), balanceKnown: d(balanceKnown) } })
  const file = `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n"loan-1",12/03/2026,"PAYMENT",,,1000.00,-199000.00\n`
  const [older, newer] = [bringIn(h("2026-12-05"), file).h, bringIn(h("2026-12-02"), file).h]
  expect([known(older, "Mortgage")[0], known(newer, "Mortgage"), newer.mortgage!.balance]).toEqual([-200_000, [-199_000, "2026-12-03"], $(199_000)])
  expect(rowsOf(newer, house).map((r) => [r.isMove, r.posting.needsReview])).toEqual([[true, undefined]])
})
