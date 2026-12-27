import { Result } from "effect"
import * as fc from "fast-check"
import { describe, expect, it } from "vitest"
import type { Dealt, NotDealt } from "../src/application/dealing.ts"
import { importFiles } from "../src/application/import-file.ts"
import { addReceipt, receiptsAfter, receiptsHere, receiptsOffered, recordReceipt, removeReceipt, splitWithReceipts } from "../src/application/receipts.ts"
import { reviewList, reviewRows } from "../src/application/review.ts"
import { changeTransaction, deleteTransaction, openTransaction, recordTransaction } from "../src/application/transactions.ts"
import { change, type Household, type HouseholdCommand } from "../src/contexts/household/index.ts"
import { cardEndings } from "../src/contexts/importing/index.ts"
import { type Account, categoryCalled, register, type RegisterRow, unsound } from "../src/contexts/ledger/index.ts"
import { isReceiptFile, itemCalled, readReceipt, type Receipt } from "../src/contexts/purchases/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type AccountId, type CategoryId, Days, type EntryId, type LineId, type PartId, type Moment, Money, type RowId } from "../src/shared-kernel/index.ts"
import { $, account, d, ledger } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* Receipts: which payment one is of, and the lines it puts it in. */

let made = 0
const id = () => `ABCDEFAB-0000-4000-B000-${String(++made).padStart(12, "0")}`
const at = (now: number) => ({ now: now as Moment, id }), fresh = at(900_000_000), today = d("2026-12-20")
const visa = account("Visa", 0, "2026-12-01", { kind: "creditCard" }), mastercard = account("Mastercard", 0, "2026-12-01", { kind: "creditCard" })
const groceries = id() as CategoryId, supplies = id() as CategoryId, food = id() as CategoryId
const nameOf = (c: CategoryId | undefined) => (c === groceries ? "Groceries" : c === supplies ? "Household" : c)

const home = (accounts: ReadonlyArray<Account> = [visa, mastercard]): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  const top = { isIncome: false, isIrregular: false, colorKey: "blue" } as const
  return {
    ...h, scheduling: { items: [] }, payroll: {}, billing: [], purchases: {},
    ledger: { ...ledger(accounts), categories: [
      { kind: "top", id: food, name: "Food", ...top }, { kind: "inside", id: groceries, name: "Groceries", parent: food }, { kind: "top", id: supplies, name: "Household", ...top }
    ] },
    importing: { links: [{ account: visa.id, importKey: "visa-4021" }, { account: mastercard.id, importKey: "7788" }], payeeRules: [], history: [] }
  }
}
const sound = (h: Household): Household => {
  expect(unsound(h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(h))).household).toEqual(h)
  return h
}
const done = (h: Household, command: HouseholdCommand): Household => sound(Result.getOrThrow(change(h, command)))
/** A row as a statement leaves it, with whatever's given. */
const row = (h: Household, payee: string, dollars: number, day: string, { category, on = visa.id, isMove = false, byRule = false }: { on?: AccountId; category?: CategoryId; isMove?: boolean; byRule?: boolean } = {}): Household => {
  const amount = $(dollars), other = Money.negate(amount)
  return done(h, { domain: "ledger", command: { kind: "recordEntry", adjustments: [id() as EntryId], entry: {
    kind: "recorded", id: id() as EntryId, day: d(day), payee, memo: "", isMove, postings: [
      { to: "account", account: on, amount, row: id() as RowId, bank: { fingerprint: id() }, ...(category || isMove ? {} : { needsReview: true }), ...(byRule ? { awaitingReview: true } : {}) },
      isMove ? { to: "transit", amount: other } : category ? { to: "category", category, amount: other } : { to: "unfiled", amount: other }
    ]
  } } })
}
type Line = Receipt["lines"][number]
const line = (text: string, amount: number, more: Partial<Line> = {}): Line => ({ text, amount, ...more })
const receipt = (store: string, day: string, total: number, lines: ReadonlyArray<Line>, more: Partial<Receipt> = {}): Receipt => ({ format: "finances-receipt", version: 1, store, date: d(day), total, lines, ...more })
const tax = (amount: number, name = "GST") => [{ name, amount }]
const add = (h: Household, r: Receipt, name = "receipt.json", when = fresh) => {
  // As its file has it, so that only what can be read is tried.
  const text = JSON.stringify({ ...r, date: Days.toIso(r.date) })
  expect(isReceiptFile(text)).toBe(true)
  const { command, says } = addReceipt(h, Result.getOrThrow(readReceipt(text)), name, when)
  return { h: done(h, command), says }
}
const does = (h: Household, doing: Result.Result<Dealt, NotDealt>) => {
  const { command, says } = Result.getOrThrow(doing)
  return { h: done(h, command), says }
}
const whyNot = (doing: Result.Result<Dealt, NotDealt>) => (Result.isFailure(doing) ? doing.failure.message : undefined)
const follow = (h: Household) => {
  const after = receiptsAfter(h, fresh)
  return { h: after ? done(h, after.command) : h, matched: after?.matched ?? 0 }
}
const rows = (h: Household) => register(h.ledger)
const last = (h: Household): RegisterRow => rows(h).at(-1)!
const lines = (r: RegisterRow) => r.parts.map((p) => `${p.line?.name ?? "?"} ${p.amount}`)
const byCategory = (r: RegisterRow) => Object.fromEntries([...Map.groupBy(r.parts, (p) => nameOf(p.category) ?? "none")].map(([c, parts]) => [c, Money.sum(parts.map((p) => p.amount))]))
const matchedTo = (h: Household) => (h.purchases.receipts ?? []).map((s) => rows(h).findIndex((r) => r.row === s.transactionID))
const items = (h: Household) => (h.purchases.catalogue ?? []).map((i) => [i.name, ...i.aliases].join(" | "))

const grocer = (day = "2026-12-10", last4?: string) => receipt("Prairie Grocer #12", day, 14, [
  line("WW BREAD 675G", 3.49, { name: "Whole wheat bread", category: "Groceries" }), line("DISH SOAP 1L", 4.99, { name: "Dish soap", category: "Household" }),
  line("GALA APPLES", 5.27, { name: "Gala apples", quantity: 1.2, unit: "kg", category: "Food > Groceries" })
], { taxes: tax(0.25), ...(last4 === undefined ? {} : { payment: { method: "Visa", last4 } }) })
const morning = receipt("Tim Hortons #4410", "2026-12-07", 5.78, [line("LG COFFEE", 2.39, { name: "Large coffee" }), line("BAGEL BLT", 3.12, { name: "Bagel BLT" })], { taxes: tax(0.27), time: "08:12" })
const afternoon = receipt("Tim Hortons #4410", "2026-12-07", 5.78, [line("TIMBITS 10PK", 5.51, { name: "Timbits (10)" })], { taxes: tax(0.27), time: "15:40" })

describe("which payment", () => {
  it("IM-73: one from the day before to five days after, and the nearest of two", () => {
    for (const [day, matched] of [["2026-12-08", -1], ["2026-12-09", 0], ["2026-12-10", 0], ["2026-12-15", 0], ["2026-12-16", -1]] as const) {
      expect(matchedTo(add(row(home(), "PRAIRIE GROCER #12", -14, day), grocer()).h)).toEqual([matched])
    }
    expect(matchedTo(add(row(row(home(), "PRAIRIE GROCER", -14, "2026-12-13"), "PRAIRIE GROCER", -14, "2026-12-11"), grocer()).h)).toEqual([1])
  })
  it("the same amount, the store's name first, else only one that's the only one", () => {
    const h = home(), day = "2026-12-10"
    expect(matchedTo(add(row(row(h, "PRAIRIE GROCER", -14.01, day), "PRAIRIE GROCER", 14, day), grocer()).h)).toEqual([-1])
    expect(matchedTo(add(row(row(h, "CO-OP GAS BAR", -14, day), "PRAIRIE GROCER", -14, "2026-12-11"), grocer()).h)).toEqual([1])
    expect(matchedTo(add(row(h, "CO-OP GAS BAR", -14, day), grocer()).h)).toEqual([0])
    expect(matchedTo(add(row(row(h, "CO-OP GAS BAR", -14, day), "PETROL", -14, day), grocer()).h)).toEqual([-1])
    expect(matchedTo(add(row(h, "PRAIRIE GROCER", -14, day, { isMove: true }), grocer()).h)).toEqual([-1])
  })
  it("never one that's in parts already, nor by a receipt from a file that doesn't add up", () => {
    const h = row(home(), "PRAIRIE GROCER", -14, "2026-12-10"), r = last(h)
    const parts = done(h, { domain: "ledger", command: { kind: "fileRow", row: r.row, payee: r.payee, memo: "", parts: [{ amount: $(-10), category: groceries }, { amount: $(-4), category: supplies }] } })
    expect(matchedTo(add(parts, grocer()).h)).toEqual([-1])
    const odd = done(h, { domain: "purchases", command: { kind: "keepReceipt", receipt: { id: id() as never, receipt: { ...grocer(), lines: [line("BREAD", 3.49)] }, fileName: "odd.json", added: fresh.now } } })
    expect(receiptsAfter(odd, fresh)).toBeUndefined()
  })
  it("a store is named by whole words, or the start of a longer one", () => {
    const ace = receipt("Ace Hardware", "2026-12-10", 6, [line("NAILS", 6)])
    const pick = (...payees: ReadonlyArray<string>) => matchedTo(add(payees.reduce((h, p, i) => row(h, p, -6, `2026-12-1${i}`), home()), ace).h)
    expect([pick("FACEBOOK", "ACE HARDWARE #12"), pick("SOMEWHERE", "HARDWAR 0012"), pick("PLACE", "FACEBOOK"), pick("SOMEWHERE", "ACEHARDWARE 12"), pick("SOMEWHERE", "ACEHARDWARECA")]).toEqual([[1], [1], [-1], [1], [1]])
    const market = receipt("Marketplace Cafe", "2026-12-10", 6, [line("TEA", 6)])
    expect(matchedTo(add(row(row(home(), "SOMEWHERE", -6, "2026-12-10"), "MARK SMITH", -6, "2026-12-11"), market).h)).toEqual([-1])
  })
  it("IM-74: the card decides, before the name and the day", () => {
    const coffee = receipt("Tim Hortons #4410", "2026-12-07", 5.78, [line("LG COFFEE", 5.78)], { payment: { method: "Visa", last4: "4021" } }), { payment: _, ...noCard } = coffee
    const two = row(row(home(), "TIM HORTONS #4410", -5.78, "2026-12-07", { on: mastercard.id }), "TIM HORTONS #4410", -5.78, "2026-12-08")
    expect([matchedTo(add(two, coffee).h), matchedTo(add(two, noCard).h)]).toEqual([[1], [0]])
    expect(matchedTo(add(row(row(home(), "TIM HORTONS", -5.78, "2026-12-07", { on: mastercard.id }), "SQ *KIOSK 22", -5.78, "2026-12-09"), coffee).h)).toEqual([1])
    expect(matchedTo(add(row(row(home(), "SQ *KIOSK 22", -5.78, "2026-12-07"), "TIM HORTONS", -5.78, "2026-12-10"), coffee).h)).toEqual([1])
  })
  it("IM-75: a card nobody has waits and says so, until an account has it", () => {
    const { h, says } = add(row(home(), "PRAIRIE GROCER", -14, "2026-12-10"), grocer("2026-12-10", "8842"))
    expect(says).toBe("receipt.json: receipt from Prairie Grocer #12, $14.00 on Dec 10, 2026. No account has a card ending 8842, so it can't be matched until one does.")
    expect([matchedTo(h), receiptsHere(h)!.waiting[0]!.payable, follow(h).matched]).toEqual([[-1], [], 0])
    const linked = done(h, { domain: "importing", command: { kind: "link", link: { account: visa.id, cardNumbers: ["7019", "•••• 8842"] } } })
    expect([...cardEndings(linked.importing.links[0]!)]).toEqual(["7019", "8842", "4021"])
    expect(matchedTo(follow(linked).h)).toEqual([0])
  })
  it("without its digits, the kind of card picks the accounts named for it, debit the bank's, and cash none", () => {
    const paid = (method: string) => ({ ...grocer(), payment: { method } }), cheq = account("Everyday", 100, "2026-12-01")
    const both = row(row(home(), "PRAIRIE GROCER", -14, "2026-12-10"), "SQ *STALL", -14, "2026-12-10", { on: mastercard.id })
    expect(matchedTo(add(both, paid("Master Card")).h)).toEqual([1])
    expect(matchedTo(add(both, paid("Gift card")).h)).toEqual([0])
    expect(add(both, paid("Cash")).says).toMatch(/It was paid in cash, so no statement will have it\.$/)
    expect(add(both, paid("Interac debit")).says).toMatch(/there's no chequing or savings account to match it in\.$/)
    const withBank = row(row(home([visa, mastercard, cheq]), "PRAIRIE GROCER", -14, "2026-12-10"), "POS 114", -14, "2026-12-11", { on: cheq.id })
    expect(matchedTo(add(withBank, paid("Interac debit")).h)).toEqual([1])
  })
})

describe("what it does to the payment", () => {
  it("puts it in its lines as printed, then its taxes, and files it", () => {
    const { h, says } = add(row(home(), "PRAIRIE GROCER #12", -14, "2026-12-11"), grocer(), "grocer.json"), r = last(h)
    expect(says).toBe("grocer.json: receipt from Prairie Grocer #12, $14.00 on Dec 10, 2026, matched to PRAIRIE GROCER #12 on Dec 11, 2026 and split into 3 lines.")
    expect(lines(r)).toEqual(["Whole wheat bread -349", "Dish soap -499", "Gala apples -527", "GST -25"])
    expect(byCategory(r)).toEqual({ Groceries: -901, Household: -499 })
    expect([r.category, r.memo, r.posting.needsReview, r.parts[2]!.line!.quantity, r.parts[2]!.line!.unit]).toEqual([groceries, "Receipt from Prairie Grocer #12", undefined, 1.2, "kg"])
    expect(items(h)).toEqual(["Whole wheat bread | WW BREAD 675G", "Dish soap | DISH SOAP 1L", "Gala apples"])
    // Next week a line says nothing, so it goes where its item does; "Garden" isn't a category.
    const next = add(row(h, "PRAIRIE GROCER", -7.86, "2026-12-17"), receipt("Prairie Grocer #12", "2026-12-17", 7.86, [line("DISH SOAP 1L", 4.99), line("BASIL SEEDS", 2.5, { name: "Basil seeds", category: "Garden" })], { taxes: tax(0.37) }))
    expect([lines(last(next.h)), byCategory(last(next.h))]).toEqual([["Dish soap -499", "Basil seeds -250", "GST -37"], { Household: -786 }])
  })
  it("keeps the category and note a payment has, and one a rule filed still waits for a look", () => {
    const h = add(row(home(), "PRAIRIE GROCER", -14, "2026-12-10", { category: supplies, byRule: true }), grocer()).h
    expect([last(h).category, byCategory(last(h)), last(h).posting.awaitingReview]).toEqual([supplies, { Groceries: -876, Household: -524 }, true])
  })
  it("IM-76: a coupon takes off its own category, and the tax goes with the most of it", () => {
    const r = receipt("Prairie Grocer", "2026-12-10", 39.7, [line("TURKEY", 25, { name: "Turkey", category: "Groceries" }), line("DETERGENT", 20, { name: "Detergent", category: "Household" }), line("COUPON", -6, { name: "Coupon", category: "Household" })], { taxes: [...tax(0.7), ...tax(0, "PST")] })
    const h = add(row(home(), "PRAIRIE GROCER", -39.7, "2026-12-10"), r).h
    expect([byCategory(last(h)), last(h).category, items(h)]).toEqual([{ Groceries: -2570, Household: -1400 }, groceries, ["Turkey", "Detergent"]])
  })
  it("IM-77: a refund is money that came in, and only what went back is a thing", () => {
    const two = row(row(home(), "CANADIAN TIRE", -13.65, "2026-12-10"), "CANADIAN TIRE", 13.65, "2026-12-10")
    const h = add(two, receipt("Canadian Tire #204", "2026-12-10", -13.65, [line("CERAMIC HTR", -31.99, { name: "Ceramic heater", category: "Household" }), line("DESK FAN", 18.99, { name: "Desk fan", category: "Household" })], { taxes: tax(-0.65) })).h
    expect([matchedTo(h), lines(last(h)), byCategory(last(h)), items(h)]).toEqual([[1], ["Ceramic heater 3199", "Desk fan -1899", "GST 65"], { Household: 1365 }, ["Ceramic heater | CERAMIC HTR"]])
  })
  it("with nothing above zero under any category it stays to be filed", () => {
    const h = add(row(home(), "PRAIRIE GROCER", -19, "2026-12-10"), receipt("Prairie Grocer", "2026-12-10", 19, [line("TURKEY", 25), line("COUPON", -6, { category: "Household" })])).h
    expect([last(h).category, last(h).posting.needsReview]).toEqual([undefined, true])
  })
  it("the lines always make up the payment, whatever is on it", async () => {
    const cents = fc.integer({ min: -9_999, max: 99_999 })
    await fc.assert(fc.property(fc.array(fc.record({ cents, category: fc.constantFrom(undefined, "Groceries", "Household", "Nowhere"), name: fc.constantFrom(undefined, "Milk", "Bread") }), { minLength: 1, maxLength: 8 }), cents, (bought, taxed) => {
      const total = bought.reduce((n, l) => n + l.cents, taxed)
      fc.pre(total !== 0)
      const r = receipt("Prairie Grocer", "2026-12-10", total / 100, bought.map((l, i) => line(`L${i}`, l.cents / 100, { ...(l.category ? { category: l.category } : {}), ...(l.name ? { name: l.name } : {}) })), { taxes: tax(taxed / 100) })
      const h = add(row(home(), "PRAIRIE GROCER", -total / 100, "2026-12-10"), r).h
      expect([Money.sum(last(h).parts.map((p) => p.amount)), last(h).amount]).toEqual([-total, -total])
    }), { numRuns: 60 })
  })
})

describe("the same receipt again", () => {
  const two = () => row(row(home(), "TIM HORTONS #4410", -5.78, "2026-12-07"), "TIM HORTONS #4410", -5.78, "2026-12-07")
  it("IM-78, IM-79: another time is another purchase, and the same one takes its copy's place", () => {
    const both = add(add(two(), morning).h, afternoon).h
    expect([matchedTo(both), rows(both).map(lines)]).toEqual([[0, 1], [["Large coffee -239", "Bagel BLT -312", "GST -27"], ["Timbits (10) -551", "GST -27"]]])
    const corrected = { ...morning, lines: [{ ...morning.lines[0]!, amount: 2.49 }, { ...morning.lines[1]!, amount: 3.02 }] }
    const fixed = add(both, corrected, "fixed.json")
    expect(fixed.says).toBe("fixed.json: receipt from Tim Hortons #4410, $5.78 on Dec 7, 2026, read before: updated.")
    expect([fixed.h.purchases.receipts!.length, lines(rows(fixed.h)[0]!), fixed.h.purchases.catalogue!.length]).toEqual([2, ["Large coffee -249", "Bagel BLT -302", "GST -27"], 3])
  })
  it("one without a time is the same when its lines are, and the time that's known stays", () => {
    const { time: _, ...untimed } = morning, turned = { ...untimed, lines: [line("bagel blt", 3.12), line("Lg Coffee", 2.39)] }
    const h = add(add(two(), morning).h, turned).h
    expect([matchedTo(h), h.purchases.receipts![0]!.receipt.time]).toEqual([[0], "08:12"])
    expect(matchedTo(add(h, { ...morning, time: "15:40" }).h)).toEqual([0, 1])
  })
  it("the same time says which copy it is, before a line that was misread", () => {
    const { time: _, ...untimed } = morning, again = { ...morning, time: "15:40" }, misread = { ...again, lines: [line("LG C0FFEE", 2.39), morning.lines[1]!] }
    const h = add(add(add(two(), untimed, "untimed.json").h, misread, "misread.json").h, again, "again.json").h
    expect(h.purchases.receipts!.map((s) => s.fileName)).toEqual(["untimed.json", "again.json"])
  })
  it("one without a time that was paid with another card is another purchase", () => {
    const from = (last4: string) => ({ ...grocer("2026-12-10", last4) }), h = row(row(home(), "PRAIRIE GROCER", -14, "2026-12-10"), "PRAIRIE GROCER", -14, "2026-12-10", { on: mastercard.id })
    expect(matchedTo(add(add(h, from("4021")).h, from("7788")).h)).toEqual([0, 1])
    // A copy that says which card it was fills that in.
    expect(matchedTo(add(add(h, grocer()).h, from("4021")).h)).toEqual([0])
  })
  it("a bill shared over two cards in one minute is two purchases", () => {
    const from = (last4: string) => ({ ...grocer("2026-12-10", last4), time: "08:12" }), h = row(row(home(), "PRAIRIE GROCER", -14, "2026-12-10"), "PRAIRIE GROCER", -14, "2026-12-10", { on: mastercard.id })
    const both = add(add(h, from("4021")).h, from("7788")).h
    expect([matchedTo(both), rows(both).map((r) => r.parts.length)]).toEqual([[0, 1], [4, 4]])
  })
  it("lets go of a payment on another card than its own, and finds the right one", () => {
    const h = add(row(home(), "PRAIRIE GROCER", -14, "2026-12-10", { on: mastercard.id }), { ...grocer(), time: "10:00" }).h
    const { h: after, says } = add(row(h, "SQ *12", -14, "2026-12-10"), { ...grocer("2026-12-10", "4021"), time: "10:00" })
    expect([matchedTo(after), lines(rows(after)[0]!), rows(after)[0]!.memo, rows(after)[0]!.category]).toEqual([[1], ["? -1400"], "", groceries])
    expect(says).toContain("read before: updated. It was on PRAIRIE GROCER on Dec 10, 2026, which its card isn't on, so its lines were taken off that.")
  })
})

describe("names and things", () => {
  const almond = "Oat Hill Almond 1.75 L", drink = (name?: string) => receipt("Prairie Grocer", "2026-12-10", 5.49, [line("So Nice", 5.49, name === undefined ? {} : { name })])
  const soy = (isUsed: boolean): Household => {
    const first = add(row(home(), "PRAIRIE GROCER", -4.49, "2026-11-02"), receipt("Prairie Grocer", "2026-11-02", 4.49, [line("So Nice", 4.49, { name: "Soy milk" })])).h
    return row(isUsed ? first : done(first, { domain: "ledger", command: { kind: "unsplitRow", row: last(first).row, note: "" } }), "PRAIRIE GROCER", -5.49, "2026-12-10")
  }
  it("IM-80: a name that isn't the item's makes a new one while that's used, and renames it when it isn't", () => {
    const used = add(soy(true), drink(almond)).h
    expect([items(used), lines(last(used)), itemCalled(used.purchases.catalogue!, "SO NICE")!.name]).toEqual([["Soy milk", `${almond} | So Nice`], [`${almond} -549`], almond])
    expect(rows(used)[0]!.parts[0]!.line!.item).toBe(used.purchases.catalogue![0]!.id)
    expect(items(add(soy(false), drink(almond)).h)).toEqual([`${almond} | So Nice`])
    expect(lines(last(add(soy(true), drink()).h))).toEqual(["Soy milk -549"])
  })
  it("IM-80: also when what's printed is the first one's own name", () => {
    const first = add(row(home(), "PRAIRIE GROCER", -4.49, "2026-11-02"), receipt("Prairie Grocer", "2026-11-02", 4.49, [line("So Nice", 4.49, { name: "So Nice" })])).h
    const h = add(row(first, "PRAIRIE GROCER", -5.49, "2026-12-10"), drink(almond)).h, next = add(row(h, "PRAIRIE GROCER", -3, "2026-12-15"), receipt("Prairie Grocer", "2026-12-15", 3, [line("So Nice", 3)])).h
    expect(items(h).toSorted()).toEqual([`${almond} | So Nice`, "So Nice"])
    expect(lines(last(next))).toEqual([`${almond} -300`])
    expect(rows(next)[0]!.parts[0]!.line!.item).toBe(next.purchases.catalogue!.find((i) => i.name === "So Nice")!.id)
  })
  it("a line that's named like a thing is that thing, and goes where it does", () => {
    const h = add(home(), grocer()).h, typed = recordTransaction(h, {
      kind: "spending", account: visa.id, amount: $(20), day: d("2026-12-19"), payee: "Corner store", memo: "", category: groceries,
      lines: [{ line: { id: id() as LineId, name: "dish  SOAP" }, amount: $(5) }]
    }, today, fresh)
    const after = follow(does(h, typed).h).h, [soap] = last(after).parts
    expect([soap!.line!.item, soap!.category, last(after).category]).toEqual([itemCalled(h.purchases.catalogue!, "dish soap")!.id, supplies, groceries])
    expect(receiptsAfter(after, fresh)).toBeUndefined()
  })
  it("linking a line leaves what waits, and what doesn't, as it was", () => {
    const typed = does(home(), recordTransaction(home(), {
      kind: "spending", account: visa.id, amount: $(8), day: d("2026-12-19"), payee: "Corner store", memo: "", lines: [{ line: { id: id() as LineId, name: "Dish soap" }, amount: $(5) }]
    }, today, fresh)).h
    const after = add(typed, grocer()).h
    expect([last(after).parts[0]!.category, last(after).posting.needsReview, reviewList(after).left]).toEqual([supplies, undefined, 0])
  })
  it("a category is known by its path, or by a name only one has", () => {
    const h = home(), named = categoryCalled(h.ledger.categories)
    expect(["food › groceries", "Food>Groceries", " groceries ", "Garden", "", "Food > Garden"].map(named)).toEqual([groceries, groceries, groceries, undefined, undefined, undefined])
    const twice = categoryCalled([...h.ledger.categories, { kind: "inside", id: id() as CategoryId, name: "Groceries", parent: supplies }])
    expect([twice("Groceries"), twice("Food > Groceries")]).toEqual([undefined, groceries])
    const top = { kind: "top", isIncome: false, isIrregular: false, colorKey: "blue" } as const, its = id() as CategoryId, onTop = categoryCalled([...h.ledger.categories, { ...top, id: its, name: "Groceries" }])
    // The name of one that's in no other is its path too, the only one it has.
    expect([onTop("Groceries"), onTop("Food > Groceries")]).toEqual([its, groceries])
    const samePath = categoryCalled([...h.ledger.categories, { kind: "inside", id: id() as CategoryId, name: "Groceries", parent: food }])
    expect(samePath("Food > Groceries")).toBeUndefined()
  })
})

describe("waiting", () => {
  const statement = `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount"\n"visa-4021",12/11/2026,"PRAIRIE GROCER #12",,14.00,\n`
  it("one that came first is matched by the import that brings its payment, in one change", () => {
    const { h, says } = add(home(), grocer())
    expect([says.endsWith("It's waiting for the statement with that purchase."), items(h).length, receiptsHere(h)!.says]).toEqual([true, 3, "1 waiting for the statement with that purchase. They match when it's imported."])
    const brought = importFiles(h, [{ name: "card.csv", text: statement }], today, fresh), after = done(h, brought.command)
    expect([brought.says, matchedTo(after), after.importing.history[0]!.receiptsMatched, after.importing.history[0]!.needsReview]).toEqual([
      "card.csv (Bank CSV): 1 added to Visa, 1 receipt matched.", [0], 1, 0])
    expect(receiptsHere(after)).toMatchObject({ says: "All matched to their transactions.", waiting: [], matched: [{ row: last(after).row }] })
  })
  it("an older payment its receipt files isn't taken off what the statement leaves to be filed", () => {
    const wants = add(row(home(), "PRAIRIE GROCER", -14, "2026-12-10"), grocer("2026-12-10", "5555")).h
    expect(matchedTo(wants)).toEqual([-1])
    // The card is known from here on, which only the next import finds out.
    const known = done(wants, { domain: "importing", command: { kind: "link", link: { account: visa.id, importKey: "visa-5555" } } })
    const after = done(known, importFiles(known, [{ name: "card.csv", text: statement.replace("4021", "5555").replace("PRAIRIE GROCER", "SOMEWHERE").replace("14.00", "19.00") }], today, fresh).command)
    expect(matchedTo(after)).toEqual([0])
    expect(after.importing.history[0]!.needsReview).toBe(1)
  })
  it("a receipt is told from a statement by what's in it, and one that doesn't add up leaves nothing", () => {
    const h = home(), file = (r: Receipt, name: string) => ({ name, text: JSON.stringify({ ...r, date: Days.toIso(r.date) }) })
    const off = importFiles(h, [file({ ...grocer(), total: 14.01 }, "off.json")], today, fresh), after = done(h, off.command)
    expect([off.says, off.isRefused, after.purchases]).toEqual(["off.json: Its lines and taxes add up to $14.00, not the total of $14.01.", true, {}])
    const both = importFiles(h, [file(grocer(), "grocer.json"), { name: "card.csv", text: statement }], today, fresh)
    expect([both.isRefused, matchedTo(done(h, both.command)), both.says.split("\n").length]).toEqual([false, [0], 2])
  })
  it("the earliest added goes first, and one whose payment is deleted waits again", () => {
    const h = add(add(home(), morning, "a", at(2)).h, { ...afternoon, time: "16:00" }, "b", at(1)).h
    const one = follow(row(h, "TIM HORTONS", -5.78, "2026-12-07"))
    expect([one.matched, matchedTo(one.h)]).toEqual([1, [-1, 0]])
    const gone = does(one.h, deleteTransaction(one.h, openTransaction(one.h, last(one.h).row)!, fresh)).h
    expect(receiptsHere(gone)!.waiting.length).toBe(2)
    expect(matchedTo(follow(row(row(gone, "TIM HORTONS", -5.78, "2026-12-08"), "TIM HORTONS", -5.78, "2026-12-08")).h).toSorted()).toEqual([0, 1])
  })
  it("one that's changed to another account takes its receipt along, and as a transfer it's no purchase", () => {
    const wants = add(home(), { ...grocer(), payment: { method: "Cash" } }).h, stored = wants.purchases.receipts![0]!
    const paid = does(wants, recordReceipt(wants, stored.id, visa.id, today, fresh))
    expect([paid.says, matchedTo(paid.h), byCategory(last(paid.h)), last(paid.h).memo]).toEqual(["Recorded the Prairie Grocer #12 receipt from Visa.", [0], { Groceries: -901, Household: -499 }, "Receipt from Prairie Grocer #12"])
    const was = openTransaction(paid.h, last(paid.h).row)!, moved = follow(does(paid.h, changeTransaction(paid.h, was, { ...was.typed, account: mastercard.id }, today, fresh)).h).h
    expect([matchedTo(moved), last(moved).account, lines(last(moved)).length]).toEqual([[0], mastercard.id, 4])
    const { category: _, lines: __, ...typed } = was.typed, transfer = follow(does(paid.h, changeTransaction(paid.h, was, { ...typed, kind: "transfer", to: mastercard.id }, today, fresh)).h).h
    expect(receiptsHere(transfer)!.waiting.length).toBe(1)
    // Read again, one that was recorded for cash stays where it is.
    expect(matchedTo(add(paid.h, { ...grocer(), payment: { method: "Cash" } }).h)).toEqual([0])
  })
  it("follows its payment past one that became a transfer before", () => {
    const wants = add(home(), { ...grocer(), payment: { method: "Cash" } }).h, id = wants.purchases.receipts![0]!.id
    const first = does(wants, recordReceipt(wants, id, visa.id, today, fresh)).h, was = openTransaction(first, last(first).row)!, { category: _, lines: __, ...typed } = was.typed
    const transfer = does(first, changeTransaction(first, was, { ...typed, kind: "transfer", to: mastercard.id }, today, fresh)).h, transferred = new Set(rows(transfer).map((r) => r.row))
    const second = does(transfer, recordReceipt(transfer, id, visa.id, today, fresh)).h, paid = openTransaction(second, rows(second).find((r) => !transferred.has(r.row))!.row)!
    const moved = follow(does(second, changeTransaction(second, paid, { ...paid.typed, account: mastercard.id }, today, fresh)).h).h
    expect(receiptsHere(moved)!.waiting).toEqual([])
    expect(rows(moved).find((r) => r.row === moved.purchases.receipts![0]!.transactionID)).toMatchObject({ isMove: false, account: mastercard.id })
  })
  it("one that's recorded with nothing to file it under is in To review", () => {
    const h = add(home(), receipt("Corner Shop", "2026-12-10", 6, [line("THING", 6)])).h, paid = does(h, recordReceipt(h, h.purchases.receipts![0]!.id, visa.id, today, fresh)).h
    expect(reviewList(paid).shown.map((r) => r.payee)).toEqual(["Corner Shop"])
  })
  it("the statement's copy of one that was recorded keeps its receipt", () => {
    const h = add(home(), grocer()).h, paid = does(h, recordReceipt(h, h.purchases.receipts![0]!.id, visa.id, today, fresh)).h
    const after = done(paid, importFiles(paid, [{ name: "card.csv", text: statement }], today, fresh).command)
    expect([rows(after).length, matchedTo(after), lines(last(after)).length, last(after).posting.bank !== undefined]).toEqual([1, [0], 4, true])
  })
  it("read again, it leaves alone what someone changed the amount of", () => {
    const h = add(home(), grocer()).h, paid = does(h, recordReceipt(h, h.purchases.receipts![0]!.id, visa.id, today, fresh)).h, last = rows(paid).at(-1)!
    const was = openTransaction(paid, last.row)!, changed = does(paid, changeTransaction(paid, was, { ...was.typed, amount: $(15) }, today, fresh)).h, before = lines(rows(changed).at(-1)!)
    const again = add(changed, grocer(), "again.json")
    expect([lines(rows(again.h).at(-1)!), again.h.purchases.receipts!.length]).toEqual([before, 1])
    expect(again.says).toMatch(/read before: updated\. .* was changed since, so its lines were left as they are\.$/)
  })
  it("lines someone changed stay when the payment moves to another account, and its receipt is removed and added again", () => {
    const h = add(home(), grocer()).h, paid = does(h, recordReceipt(h, h.purchases.receipts![0]!.id, visa.id, today, fresh)).h, was = openTransaction(paid, last(paid).row)!
    const own = does(paid, changeTransaction(paid, was, { ...was.typed, lines: was.typed.lines!.map((l, i) => (i === 0 ? { ...l, line: { ...l.line, name: "Mine" } } : l)) }, today, fresh)).h, now = openTransaction(own, last(own).row)!
    const moved = does(own, changeTransaction(own, now, { ...now.typed, account: mastercard.id }, today, fresh)).h, gone = does(moved, removeReceipt(moved, moved.purchases.receipts![0]!.id)).h
    const again = add(gone, grocer()).h
    expect([last(again).account, lines(last(again))[0], matchedTo(again)]).toEqual([mastercard.id, "Mine -349", [-1]])
  })
  it("read again, it leaves alone the lines and categories someone changed, and not the ones that are as it gave them", () => {
    const paid = add(row(home(), "PRAIRIE GROCER", -14, "2026-12-10"), grocer()).h, was = last(paid)
    const other = done(paid, { domain: "ledger", command: { kind: "fileRow", row: was.row, payee: was.payee, memo: was.memo, parts: was.parts.map((p, i) => (i === 0 ? { ...p, category: supplies } : p)) } })
    const again = add(other, { ...grocer(), lines: grocer().lines.map((l, i) => (i === 0 ? { ...l, name: "Bread" } : l)) }, "again.json")
    expect([last(again.h).parts, again.says.endsWith("was changed since, so its lines were left as they are.")]).toEqual([last(other).parts, true])
    expect(lines(last(add(paid, { ...grocer(), lines: grocer().lines.map((l, i) => (i === 0 ? { ...l, name: "Bread" } : l)) }).h))[0]).toBe("Bread -349")
  })
  it("a line that's filed where the rest goes, by name, isn't one that follows it any more", () => {
    const paid = add(row(home(), "PRAIRIE GROCER", -14, "2026-12-10"), grocer()).h, was = last(paid), tax = was.parts.length - 1
    const { followsPayment: _, ...line } = was.parts[tax]!.line!
    const own = done(paid, { domain: "ledger", command: { kind: "fileRow", row: was.row, payee: was.payee, memo: was.memo, parts: was.parts.with(tax, { ...was.parts[tax]!, line }) } })
    expect(was.parts[tax]!.line!.followsPayment).toBe(true)
    expect(last(add(own, grocer()).h).parts).toEqual(last(own).parts)
  })
  it("a bill's lines put on the payment since are someone's own", () => {
    const paid = add(row(home(), "PRAIRIE GROCER", -14, "2026-12-10"), grocer()).h, was = last(paid)
    const billed = done(paid, { domain: "ledger", command: { kind: "fileRow", row: was.row, payee: was.payee, memo: was.memo, parts: was.parts.map((p) => ({ ...p, line: { ...p.line!, billLine: id() as PartId } })) } })
    expect(last(add(billed, grocer()).h).parts).toEqual(last(billed).parts)
  })
  it("lines typed in with a payment are never taken for a receipt's, whatever its note says", () => {
    const typed = does(home(), recordTransaction(home(), {
      kind: "spending", account: visa.id, amount: $(14), day: d("2026-12-10"), payee: "Prairie Grocer", memo: "Receipt from Prairie Grocer #12", lines: [{ line: { id: id() as LineId, name: "Picnic" }, amount: $(14) }]
    }, today, fresh)).h
    const after = add(typed, grocer()).h
    expect([lines(last(after)), last(after).posting.receipt]).toEqual([["Picnic -1400"], undefined])
  })
  it("read again for another card, lines someone changed stay on the payment, which is its no more", () => {
    const paid = add(row(home(), "PRAIRIE GROCER", -14, "2026-12-10", { on: mastercard.id }), { ...grocer(), time: "10:00" }).h, was = last(paid)
    const own = done(paid, { domain: "ledger", command: { kind: "fileRow", row: was.row, payee: was.payee, memo: was.memo, parts: was.parts.map((p, i) => (i === 0 ? { ...p, category: supplies } : p)) } })
    const { h, says } = add(row(own, "SQ *12", -14, "2026-12-10"), { ...grocer("2026-12-10", "4021"), time: "10:00" })
    expect([matchedTo(h), rows(h)[0]!.parts, rows(h)[0]!.memo, rows(h)[0]!.posting.receipt]).toEqual([[1], last(own).parts, "", undefined])
    expect(says).toContain("but that was changed since, so the lines stay on it.")
  })
  it("one from a file that doesn't add up isn't recorded, and says why", () => {
    const h = add(home(), grocer()).h, s = h.purchases.receipts![0]!, off = done(h, { domain: "purchases", command: { kind: "keepReceipt", receipt: { ...s, receipt: { ...s.receipt, total: 15 } } } })
    expect(receiptsHere(off)!.waiting[0]).toMatchObject({ payable: [], why: "Its lines and taxes don't add up to its total, so it can't be matched. Add it again once they do." })
    expect(whyNot(recordReceipt(off, s.id, visa.id, today, fresh))).toBe("Its lines and taxes don't add up to its total.")
  })
  it("UB-41: it can only be recorded where its card is", () => {
    const h = add(home(), grocer("2026-12-10", "4021")).h, { payable, stored } = receiptsHere(h)!.waiting[0]!
    expect([payable.map((a) => a.name), whyNot(recordReceipt(h, stored.id, mastercard.id, today, fresh))]).toEqual([["Visa"], "Its card isn't on Mastercard."])
    expect(whyNot(recordReceipt(h, stored.id, visa.id, d("2026-12-09"), fresh))).toMatch(/in the future/)
  })
  it("one that's removed leaves its lines, and another can take their place", () => {
    const h = add(row(home(), "PRAIRIE GROCER", -14, "2026-12-10"), grocer()).h, gone = does(h, removeReceipt(h, h.purchases.receipts![0]!.id))
    expect([gone.says, lines(last(gone.h)).length, receiptsHere(gone.h)]).toEqual(["Removed the Prairie Grocer #12 receipt.", 4, undefined])
    expect(matchedTo(add(gone.h, grocer()).h)).toEqual([0])
    // Lines someone wrote aren't a receipt's to take.
    const typed = row(home(), "PRAIRIE GROCER", -14, "2026-12-10"), r = last(typed)
    const mine = done(typed, { domain: "ledger", command: { kind: "fileRow", row: r.row, payee: r.payee, memo: "", parts: [{ amount: r.amount, category: groceries, line: { id: id() as LineId, name: "Mine" } }] } })
    expect(matchedTo(add(mine, grocer()).h)).toEqual([-1])
    // Nor are the ones it left, once someone changed them. That it's called or filed otherwise is no change to them.
    const left = last(gone.h), said = (payee: string, parts?: typeof left.parts) => done(gone.h, { domain: "ledger", command: { kind: "fileRow", row: left.row, payee, memo: left.memo, ...(parts ? { parts } : {}) } })
    const edited = said(left.payee, left.parts.map((p, i) => (i === 0 ? { ...p, line: { ...p.line!, name: "Mine" } } : p)))
    expect([matchedTo(add(edited, grocer()).h), matchedTo(add(said("Grocer"), grocer()).h), matchedTo(add(said(left.payee, left.parts), grocer()).h)]).toEqual([[-1], [0], [0]])
    const sheet = done(gone.h, { domain: "ledger", command: { kind: "fileRow", row: left.row, payee: left.payee, memo: left.memo, parts: left.parts.toReversed() } })
    expect(last(add(sheet, grocer()).h).parts).toEqual(last(sheet).parts)
  })
  it("a bill's lines are never taken off", () => {
    const h = row(home(), "POWER CO", -14, "2026-12-10"), r = last(h), parts = [{ amount: r.amount, category: groceries, line: { id: id() as LineId, name: "Usage", billLine: id() as never } }]
    const billed = done(h, { domain: "ledger", command: { kind: "fileRow", row: r.row, payee: r.payee, memo: "", parts } })
    const after = done(billed, { domain: "ledger", command: { kind: "unsplitRow", row: r.row, note: "" } })
    expect(last(after).parts).toEqual(last(billed).parts)
    // Nor when they came after those of a receipt that was removed.
    const had = add(h, grocer()).h, freed = does(had, removeReceipt(had, had.purchases.receipts![0]!.id)).h
    const later = done(freed, { domain: "ledger", command: { kind: "fileRow", row: r.row, payee: r.payee, memo: "", parts } })
    expect(matchedTo(add(later, grocer()).h)).toEqual([-1])
  })
})

describe("splitting what waits to be looked at", () => {
  const warehouse = (given?: ReadonlyArray<Line>) => receipt("Made-up Warehouse", "2026-12-03", 123.45, given ?? [
    line("MILK 4L", 6.49, { category: "Groceries" }), line("BREAD", 4.99, { category: "Groceries" }), line("PAPER TOWEL", 21.99, { category: "Household" }), line("CHEESE", 89.98, { category: "Groceries" })
  ])
  /** Two that don't say whose they are, so nothing is matched by itself. */
  const queue = (given?: ReadonlyArray<Line>) => add(row(row(home(), "BIG BOX #12", -123.45, "2026-12-04"), "MARKET", -123.45, "2026-12-05"), warehouse(given)).h
  const which = (h: Household, ...at: ReadonlyArray<number>) => new Set(at.map((i) => rows(h)[i]!.row))
  it("UB-37: it's filed line by line and leaves the list, and moves no money", () => {
    const h = queue()
    expect([matchedTo(h), receiptsOffered(h, reviewList(h).shown).size]).toEqual([[-1], 2])
    const { h: after, says } = does(h, splitWithReceipts(h, which(h, 0), fresh))
    expect([says, reviewList(after).left, matchedTo(after)]).toEqual(["Split BIG BOX #12 using its receipt: 4 items in 2 categories.", 1, [0]])
    expect(receiptsOffered(after, reviewList(after).shown).size).toBe(0)
    expect(whyNot(splitWithReceipts(after, which(after, 1), fresh))).toBe("No receipt fits that one.")
  })
  it("one receipt goes to one row, and the rest is still there", () => {
    const h = queue(), { h: after, says } = does(h, splitWithReceipts(h, which(h, 0, 1), fresh))
    expect([says, matchedTo(after)]).toEqual(["Split 1 purchase using its receipt. 1 has no receipt and is still here.", [0]])
  })
  it("one that was left without a category isn't asked about again", () => {
    const paid = row(home(), "CORNER SHOP", -6, "2026-12-10"), left = does(paid, reviewRows(paid, new Set([last(paid).row]), { kind: "leaveAsIs" }, fresh, { learns: false })).h
    const after = add(left, receipt("Corner Shop", "2026-12-10", 6, [line("THING", 6)])).h
    expect([matchedTo(after), reviewList(after).left]).toEqual([[0], 0])
  })
  it("with no category on any line it's still there", () => {
    const h = queue([line("THING", 123.45)]), { h: after, says } = does(h, splitWithReceipts(h, which(h, 0), fresh))
    expect([says, reviewList(after).left]).toEqual(["Split BIG BOX #12 using its receipt. It still needs a category, so it's still here. Press C to choose one.", 2])
  })
})
