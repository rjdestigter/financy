import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { mainAccount } from "../src/application/account-view.ts"
import { importFiles } from "../src/application/import-file.ts"
import { answering, type Built, dropped, saying, type SetupDraft, withoutAccount, withoutFile } from "../src/application/setup/draft.ts"
import { firstForecast } from "../src/application/setup/first-forecast.ts"
import { nextSteps } from "../src/application/setup/next-steps.ts"
import { finish, foundItems, lookedAt, turned } from "../src/application/setup/reviewing.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { accountPostings, isBalanced, register } from "../src/contexts/ledger/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type AccountId, Money } from "../src/shared-kernel/index.ts"
import { bareCard, bareChequing, day, draftWith, fresh, halfAYear, made, purchasesPositive, today, uuid } from "./support/setting-up.ts"
import { account, ledger, monthly, row, transfer } from "./support/build.ts"
import { cardOfx } from "./support/statements.ts"

const both = () => draftWith(["chequing.qfx", halfAYear], ["visa.ofx", cardOfx])
const without = (draft: SetupDraft, file: string): SetupDraft => withoutFile(draft, made(draft), file)
const counts = (b: Built) => b.accounts.map((a) => a.transactions), balances = (b: Built) => b.accounts.map((a) => a.balance)
const drop = (draft: SetupDraft, i: number, text: string, more: object = {}): SetupDraft => ({ ...draft, drops: draft.drops.with(i, { id: `${i}`, name: `${i}.csv`, text, ...more }) })

describe("statements become accounts", () => {
  it("with nothing asked when they say what they are, the same ones each time", () => {
    const b = made(both())
    expect(b.accounts.map((a) => a.name)).toEqual(["Chequing ••1234", "Credit card ••5560"])
    expect(b.accounts.map((a) => a.kind)).toEqual(["chequing", "creditCard"])
    expect(b.accounts.every((a) => a.isKindKnown && a.hasBalance)).toBe(true)
    expect(balances(b)).toEqual([318_452, -128_644])
    expect(b.accounts.map((a) => a.files)).toEqual([["chequing.qfx"], ["visa.ofx"]])
    expect(b.accounts[1]!.transactions).toBe(3)
    expect([b.accounts[0]!.from, b.accounts[0]!.to]).toEqual([day("2026-06-01"), day("2026-12-04")])
    expect(b.files.every((f) => f.problem === undefined && f.duplicates === 0)).toBe(true)
    expect(made(both()).accounts.map((a) => a.id)).toEqual(b.accounts.map((a) => a.id))
    expect(b.household.ledger.entries.every((e) => e.kind !== "recorded" || isBalanced(e.postings))).toBe(true)
    expect(Result.getOrThrow(read(writeHousehold(b.household))).household).toEqual(b.household)
  })
  it("keeps a name and a kind of the person's own", () => {
    const { key } = made(both()).accounts[0]!
    const [a] = made(saying(both(), key, { name: "Everyday", kind: "savings" })).accounts
    expect([a!.name, a!.kind]).toEqual(["Everyday", "savings"])
    expect(made(saying(both(), key, { name: "  " })).accounts[0]!.name).toBe("Chequing ••1234")
  })
  it("a file dropped twice makes nothing new, and one taken out takes its account along", () => {
    expect(dropped(both(), [{ id: "9", name: "chequing.qfx", text: halfAYear }]).drops).toHaveLength(2)
    const again = dropped(both(), [{ id: "9", name: "chequing copy.qfx", text: halfAYear }]), b = made(again)
    expect([b.accounts.length, b.files[2]!.added, b.files[2]!.duplicates]).toEqual([2, 0, b.accounts[0]!.transactions])
    expect(b.accounts[0]!.files).toEqual(["chequing.qfx", "chequing copy.qfx"])
    expect(made(without(without(again, "0"), "9")).accounts.map((a) => a.kind)).toEqual(["creditCard"])
    expect(withoutAccount(again, b, b.accounts[0]!).drops.map((d) => d.name)).toEqual(["visa.ofx"])
  })
  it("two cards that end alike are two accounts, in any order, with a third and with each one's next statement", () => {
    const numbered = (n: string, id: string) => cardOfx.replaceAll("4500000000005560", n).replaceAll("<FITID>", `<FITID>${id}`)
    expect(cardOfx).toContain("4500000000005560")
    const [first, second, third] = [cardOfx, numbered("5200000000005560", "S"), numbered("5300000000005560", "T")]
    const draft = draftWith(["one.ofx", first], ["two.ofx", second]), b = made(draft)
    expect([balances(b), counts(b)]).toEqual([[-128_644, -128_644], [3, 3]])
    expect(new Set(b.accounts.map((a) => a.key)).size).toBe(2)
    const more = dropped(draft, [{ id: "8", name: "three.ofx", text: third }, { id: "9", name: "two again.ofx", text: second.replace(/\n*$/, "\n") }]), all = made(more)
    expect(all.accounts.map((a) => a.files)).toEqual([["one.ofx"], ["two.ofx", "two again.ofx"], ["three.ofx"]])
    // What was said of one stays with it when the other goes.
    const [, card] = b.accounts, named = saying(draft, card!.key, { name: "Travel card" })
    expect(made(named).accounts.map((a) => a.name)).toEqual(["Credit card ••5560", "Travel card"])
    expect(made(without(named, "0")).accounts.map((a) => a.name)).toEqual(["Travel card"])
    expect(made(without(named, "1")).accounts.map((a) => a.name)).toEqual(["Credit card ••5560"])
  })
  it("one that its statements name keeps its changes whichever file is left", () => {
    const draft = draftWith(["a.qfx", halfAYear], ["b.qfx", halfAYear]), [a] = made(draft).accounts
    const after = made(without(saying(draft, a!.key, { name: "Everyday" }), "0"))
    expect(after.accounts.map((x) => [x.id, x.name])).toEqual([[a!.id, "Everyday"]])
  })
})

describe("files that aren't read", () => {
  it("say why in plain words and make nothing, beside one that's fine", () => {
    const b = made(draftWith(["statement.pdf", undefined], ["letter.txt", "Dear customer,\nyour statement is ready.\n"], ["card.csv", purchasesPositive], ["empty.csv", ""], ["visa.ofx", cardOfx]))
    expect(b.files.map((f) => f.problem)).toEqual([
      "Financy reads QFX, OFX and CSV downloads. A PDF needs an AI assistant to read it.", "Financy couldn't read this file. Try your bank's QFX or OFX download.",
      "It doesn't say whether an amount like 200.00 is money coming in or going out.", "There are no transactions in this file.", undefined
    ])
    expect(b.files.map((f) => f.asksWhichWayIn)).toEqual([false, false, true, false, false])
    expect(b.accounts).toHaveLength(1)
  })
  it("UB-54: one that only leaves out which way money goes is read once that's said", () => {
    const b = made(answering(draftWith(["card.csv", purchasesPositive]), "0", { positiveIs: "moneyOut" }))
    expect(b.files[0]).toMatchObject({ problem: undefined, added: 3 })
  })
  it("headings with nothing under them are no transactions", () => {
    const b = made(draftWith(["nothing.csv", "\"FullAccount\",Date,\"Description\",\"ChequeNumber\",\"DebitAmount\",\"CreditAmount\",\"Balance\"\n"]))
    expect(b.files[0]).toMatchObject({ problem: "There are no transactions in this file.", alike: undefined })
    expect(b.accounts).toEqual([])
  })
})

describe("files that name no account", () => {
  const next = `${bareChequing}\n12/08/2026,HYDRO,96.10,,1512.53`
  const one = draftWith(["chequing.csv", bareChequing])
  const two = draftWith(["chequing.csv", bareChequing], ["card.csv", bareCard])
  it("the first makes an account, whose kind has to be said", () => {
    const b = made(one), [a] = b.accounts
    expect(a).toMatchObject({ name: "New account", isKindKnown: false, kind: "chequing", balance: 160_863, transactions: 5 })
    expect(b.files[0]!.alike).toBeUndefined()
    expect(made(saying(one, a!.key, { kind: "chequing" })).accounts[0]!.isKindKnown).toBe(true)
  })
  it("one with rows that are here, or that carries on from the balance, is more of it", () => {
    const on = day("2026-12-10"), more = made(drop(two, 1, next), on)
    expect(more.files[1]).toMatchObject({ added: 1, duplicates: 5, alike: { account: more.accounts[0]!.id, isApart: false } })
    expect([counts(more), balances(more)]).toEqual([[6], [151_253]])
    const later = "12/08/2026,HYDRO,96.10,,1512.53\n12/09/2026,COFFEE SHOP,4.50,,1508.03"
    expect(counts(made(drop(two, 1, later), on))).toEqual([7])
    // From the account's last day on, only the balance ties them.
    const tied = made(drop(two, 1, "12/04/2026,PHARMACY,20.00,,1588.63\n12/09/2026,COFFEE SHOP,4.50,,1584.13\n"), on)
    expect([counts(tied), balances(tied), tied.files[1]!.duplicates]).toEqual([[7], [158_413], 0])
    // The same balances on days it covers already are a coincidence.
    expect(counts(made(drop(two, 1, "11/20/2026,PHARMACY,20.00,,1588.63\n12/03/2026,COFFEE SHOP,4.50,,1584.13\n"), on))).toEqual([5, 2])
  })
  it("one over the same days is another, and either can be had the other way", () => {
    const b = made(two)
    expect(b.files[1]!.alike).toEqual({ account: b.accounts[0]!.id, isApart: true })
    expect([counts(b), balances(b)]).toEqual([[5, 3], [160_863, -128_668]])
    // Each keeps the layout worked out for its own file.
    const [a, c] = b.household.importing.links
    expect(a!.csv).toBeDefined()
    expect(c!.csv).not.toEqual(a!.csv)
    const together = made(answering(two, "1", { isApart: false }))
    expect([counts(together), together.files[1]!.alike!.isApart]).toEqual([[8], false])
    expect(counts(made(drop(two, 1, next, { isApart: true })))).toEqual([5, 6])
    const third = made(dropped(two, [{ id: "2", name: "later.csv", text: next }]))
    expect([counts(third), third.files[2]!.accounts]).toEqual([[6, 3], [third.accounts[0]!.id]])
  })

  const header = "Date,Description,Withdrawals,Deposits\n"
  it("two stretches of one account are one whichever is read first", () => {
    const older = `${header}2026-10-03,CORNER GROCER,54.20,\n2026-10-14,PAYROLL NORTHWIND,,2480.12\n`
    const newer = `${header}2026-11-03,CORNER GROCER,61.00,\n2026-11-14,PAYROLL NORTHWIND,,2480.12\n2026-12-01,RENT MAPLE COURT,1650.00,\n`
    for (const texts of [[older, newer], [newer, older]]) expect(counts(made(draftWith(["a.csv", texts[0]], ["b.csv", texts[1]])))).toEqual([5])
  })
  it("goes with the one it shares most with, and with the first when that's as much", () => {
    const shared = "2026-10-14,PAYROLL NORTHWIND,,2480.12\n", first = `${header}2026-10-03,CORNER GROCER,54.20,\n${shared}`, second = `${header}${shared}2026-10-20,CITY HYDRO,96.10,\n`, book = "2026-10-25,BOOK NOOK,18.40,\n"
    const more = made(draftWith(["0", first], ["1", second, { isApart: true }], ["2", second + book]))
    expect([counts(more), more.files[2]!.alike]).toEqual([[2, 3], { account: more.accounts[1]!.id, isApart: false }])
    const tied = made(draftWith(["0", first], ["1", first, { isApart: true }], ["2", first + book]))
    expect([counts(tied), tied.files[2]!.alike!.account]).toEqual([[3, 2], tied.accounts[0]!.id])
    const neither = made(draftWith(["0", first], ["1", second, { isApart: true }], ["2", `${header}2026-11-03,CORNER GROCER,61.00,\n`]))
    expect([counts(neither), neither.files[2]!.alike]).toEqual([[2, 2, 1], { account: neither.accounts[0]!.id, isApart: true }])
    const pharmacy = "12/04/2026,PHARMACY,20.00,,1588.63\n"
    const row = made(draftWith(["0", bareChequing], ["1", `11/24/2026,IRON GYM,42.00,,1608.63\n${pharmacy}`, { isApart: true }], ["2", `${pharmacy}12/05/2026,COFFEE SHOP,4.50,,1584.13\n`]))
    expect([counts(row), row.files[2]!.duplicates]).toEqual([[5, 3], 1])
  })
  it("which way its amounts go, once said, holds in the account it's more of too", () => {
    const bank = "Date,Date Processed,Description,Amount\n04 Nov 2026,04 Nov 2026,CORNER GROCER,-54.20\n01 Nov 2026,01 Nov 2026,RENT MAPLE COURT,\"-1,650.00\"\n30 Oct 2026,30 Oct 2026,PAYROLL NORTHWIND,\"2,480.12\"\n"
    const b = made(draftWith(["bank.csv", bank], ["card.csv", purchasesPositive, { positiveIs: "moneyOut", isApart: false }]))
    expect(counts(b)).toEqual([6])
    expect(register(b.household.ledger).filter((r) => r.day > day("2026-11-10")).map((r) => r.amount).toSorted((x, y) => x - y)).toEqual([-123_456, -4200, 50_000])
  })
  it("an account of its own is read by its own layout or not at all", () => {
    const bank = "Date,Date Processed,Description,Amount\n04 Dec 2026,04 Dec 2026,CORNER GROCER,-54.20\n01 Dec 2026,01 Dec 2026,RENT MAPLE COURT,\"-1,650.00\"\n27 Nov 2026,27 Nov 2026,PAYROLL NORTHWIND,\"2,480.12\"\n"
    const draft = draftWith(["bank.csv", bank], ["card.csv", purchasesPositive]), b = made(draft)
    expect(counts(b)).toEqual([3])
    expect(b.files[1]).toMatchObject({ added: 0, asksWhichWayIn: true, alike: { account: b.accounts[0]!.id, isApart: true } })
    expect(counts(made(answering(draft, "1", { isApart: false })))).toEqual([6])
    // Only cheques, each described by its number: nothing to guess from.
    const cheques = draftWith(["a.csv", `${header}2026-12-01,RENT MAPLE COURT,1650.00,\n2026-12-04,PAYROLL NORTHWIND,,2480.12\n`], ["b.csv", `${header}2026-12-02,0412,350.00,\n2026-12-03,0413,80.00,\n`])
    const c = made(cheques)
    expect(c.files[1]!.problem).toContain("which column is which")
    expect(c.files[1]!.alike).toEqual({ account: c.accounts[0]!.id, isApart: true })
    expect(counts(made(answering(cheques, "1", { isApart: false })))).toEqual([4])
  })

  const plain = "2026-12-04,COFFEE SHOP,4.50,\n2026-12-01,PAYROLL NORTHWIND,,2480.12\n2026-11-28,RENT MAPLE COURT,1650.00,\n", savings = "2026-12-03,INTEREST PAID,,3.10\n2026-11-30,TRANSFER IN,,200.00\n"
  it("without headings either, two accounts stay two, and the next download joins its own", () => {
    const draft = draftWith(["chequing.csv", plain], ["savings.csv", savings]), b = made(draft)
    expect([counts(b), b.accounts.map((a) => a.isKindKnown), b.files[1]!.alike]).toEqual([[3, 2], [false, false], { account: b.accounts[0]!.id, isApart: true }])
    expect(b.household.importing.links.every((l) => l.importKey === undefined && l.csv === undefined)).toBe(true)
    expect(counts(made(answering(draft, "1", { isApart: false })))).toEqual([5])
    const again = made(dropped(draft, [{ id: "2", name: "chequing (1).csv", text: `2026-12-06,BOOK NOOK,18.40,\n${plain}` }, { id: "3", name: "savings (1).csv", text: `2026-12-05,TRANSFER IN,,50.00\n${savings}` }]))
    expect([counts(again), again.files.map((f) => f.duplicates)]).toEqual([[4, 3], [0, 0, 3, 2]])
    // An account column that's there and empty is no account either.
    const blank = "2026-12-04,COFFEE SHOP,4.50,,\n2026-12-01,PAYROLL NORTHWIND,,2480.12,\n"
    expect(counts(made(draftWith(["a.csv", blank], ["b.csv", `2026-12-05,BOOK NOOK,18.40,,\n${blank}`])))).toEqual([3])
  })
  it("isn't compared with accounts whose files say more", () => {
    const card = made(draftWith(["chequing.csv", plain], ["visa.csv", "2026-12-04,COFFEE SHOP,4.50,,4500********5560\n2026-12-01,PAYMENT THANK YOU,,500.00,4500********5560\n"]))
    expect([card.accounts.length, card.accounts[1]!.kind, card.files[1]!.alike]).toEqual([2, "creditCard", undefined])
    const headed = made(draftWith(["headings.csv", header + plain], ["chequing.csv", plain]))
    expect([counts(headed), headed.files[1]!.alike]).toEqual([[3, 3], undefined])
  })
})

describe("a kind that a later file tells", () => {
  const csv = "\"FullAccount\",Date,\"Description\",\"ChequeNumber\",\"DebitAmount\",\"CreditAmount\"\n\"12345678\",12/02/2026,\"FUEL STOP\",\"\",61.75,\n\"12345678\",12/03/2026,\"CORNER GROCER\",\"\",54.20,\n"
  const card = cardOfx.replace(/<ACCTID>[^<\n]*/, "<ACCTID>12345678"), draft = draftWith(["all.csv", csv], ["card.ofx", card])
  it("is the account's, with how a card is paid", () => {
    expect(made(draftWith(["all.csv", csv])).accounts[0]).toMatchObject({ kind: "chequing", isKindKnown: false })
    const b = made(draft), [a] = b.accounts
    expect(b.accounts).toHaveLength(1)
    expect(a).toMatchObject({ kind: "creditCard", isKindKnown: true, payment: { kind: "inFull" } })
    expect(b.household.ledger.accounts[0]!.includeInCash).toBe(false)
    expect(balances(b)).toEqual(balances(made(draftWith(["card.ofx", card]))))
  })
  it("stays the same account, with what was said of it, whichever file is taken out", () => {
    const [a] = made(draft).accounts, said = saying(draft, a!.key, { name: "Travel card", payment: { kind: "asYouGo" } })
    expect([a!.key, made(draftWith(["card.ofx", card])).accounts[0]!.key]).toEqual(["named|12345678", "named|card 12345678"])
    for (const file of ["0", "1"]) {
      const left = made(without(said, file))
      expect(left.accounts.map((x) => [x.id, x.name, x.key])).toEqual([[a!.id, "Travel card", a!.key]])
    }
    expect(made(without(said, "0")).accounts[0]!.payment).toEqual({ kind: "asYouGo" })
    // And with the first one back.
    expect(made(dropped(without(said, "0"), [{ id: "9", name: "all.csv", text: csv }])).accounts.map((x) => x.name)).toEqual(["Travel card"])
  })
  it("doesn't win from what the person said", () => {
    const [a] = made(draft).accounts
    expect(made(saying(draft, a!.key, { kind: "loan" })).accounts[0]).toMatchObject({ kind: "loan", isKindKnown: true })
  })
})

describe("two accounts whose files are laid out alike", () => {
  const rows = (account: string, sign: 1 | -1) => ["Account,Date,Description,Amount", ...[["2026-12-01", "PAYROLL NORTHWIND", 2480], ["2026-12-02", "CORNER GROCER", -54.2], ["2026-12-03", "FUEL STOP", -61.75]]
    .map(([on, what, amount]) => `${account},${on},${what},${(amount as number) * sign}`)].join("\n") + "\n"
  it("the second asks which way its amounts go, as the first did", () => {
    const first = answering(draftWith(["a.csv", rows("Everyday 1111", 1)]), "0", { positiveIs: "moneyIn" })
    expect(made(first).accounts).toHaveLength(1)
    const both = dropped(first, [{ id: "1", name: "b.csv", text: rows("Visa 2222", -1) }])
    expect([made(both).accounts.length, made(both).files[1]!.asksWhichWayIn]).toEqual([1, true])
    const b = made(answering(both, "1", { positiveIs: "moneyOut" }))
    expect(b.accounts).toHaveLength(2)
    expect(register(b.household.ledger).filter((r) => r.account === b.accounts[1]!.id).map((r) => r.amount)).toContain(-5_420)
    // More of one that's here goes by what's known of it.
    expect(made(dropped(first, [{ id: "1", name: "c.csv", text: rows("Everyday 1111", 1).replaceAll("2026-12", "2026-11") }])).files[1]).toMatchObject({ asksWhichWayIn: false, added: 3 })
  })
  it("what a card owes isn't read as money in it, also with a column each for money out and in", () => {
    const file = (account: string, lines: ReadonlyArray<string>) => ["Account,Date,Description,Debit,Credit,Balance", ...lines.map((l) => `${account},${l}`)].join("\n") + "\n"
    const bank = file("Everyday 1111", ["2026-12-01,PAYROLL NORTHWIND,,2480.00,3000.00", "2026-12-02,CORNER GROCER,54.20,,2945.80", "2026-12-03,FUEL STOP,61.75,,2884.05"])
    const card = file("Visa 2222", ["2026-12-01,PAYMENT - THANK YOU,,480.00,300.00", "2026-12-02,CORNER GROCER,54.20,,354.20", "2026-12-03,FUEL STOP,61.75,,415.95"])
    expect(balances(made(draftWith(["bank.csv", bank], ["card.csv", card])))).toEqual([288_405, -41_595])
    expect(balances(made(draftWith(["card.csv", card], ["bank.csv", bank])))).toEqual([-41_595, 288_405])
  })
})

describe("what's in an account", () => {
  it("is what the person types, today, while no file says", () => {
    const draft = draftWith(["everyday.csv", "Date,Description,Withdrawals,Deposits\n2026-11-03,CORNER GROCER,54.20,\n2026-11-14,PAYROLL NORTHWIND,,2480.12\n2026-12-01,RENT MAPLE COURT,1650.00,"])
    const [bare] = made(draft).accounts
    expect(bare).toMatchObject({ hasBalance: false, balance: undefined, transactions: 3 })
    const typed = made(saying(draft, bare!.key, { balance: Money.cents(91_240) }))
    expect(typed.accounts[0]).toMatchObject({ balance: 91_240, hasBalance: false, id: bare!.id })
    expect(typed.household.ledger.accounts[0]!.known.day).toBe(today)
    expect(balances(made(saying(draft, bare!.key, { balance: Money.cents(91_240), kind: "creditCard" })))).toEqual([-91_240])
    // Paid too much, it's the card that owes.
    expect(balances(made(saying(draft, bare!.key, { balance: Money.cents(-10_000), kind: "creditCard" })))).toEqual([10_000])
  })
  it("is what the bank says in any of its files, never what's typed", () => {
    const newer = "\"FullAccount\",Date,\"Description\",\"ChequeNumber\",\"DebitAmount\",\"CreditAmount\"\n\"100-CHQ-7\",12/03/2026,\"FUEL STOP\",\"\",61.75,\n\"100-CHQ-7\",12/02/2026,\"CORNER GROCER\",\"\",54.20,\n"
    const older = "\"FullAccount\",Date,\"Description\",\"ChequeNumber\",\"DebitAmount\",\"CreditAmount\",\"Balance\"\n\"100-CHQ-7\",11/27/2026,\"PAYROLL NORTHWIND\",\"\",,2480.12,3000.00\n\"100-CHQ-7\",11/20/2026,\"RENT MAPLE COURT\",\"\",1650.00,,519.88\n"
    for (const texts of [[newer, older], [older, newer]]) {
      const draft = draftWith(["a.csv", texts[0]], ["b.csv", texts[1]]), b = made(draft)
      expect([counts(b), b.accounts[0]!.hasBalance]).toEqual([[4], true])
      expect(b.household.ledger.accounts[0]!.known).toMatchObject({ amount: 300_000, day: day("2026-11-27") })
      expect(balances(made(saying(draft, b.accounts[0]!.key, { balance: Money.cents(5) })))).toEqual(balances(b))
    }
    expect(made(draftWith(["newer.csv", newer])).accounts[0]!.hasBalance).toBe(false)
  })
  it("is typed as it's said for one added by hand", () => {
    const id = () => uuid() as AccountId
    const b = made({ ...draftWith(), byHand: [{ id: id(), name: "Cash jar", kind: "cash", amount: Money.cents(12_000) }, { id: id(), name: "Store card", kind: "creditCard", amount: Money.cents(45_000) }] })
    expect(b.accounts.map((a) => [a.name, a.balance, a.files.length, a.isKindKnown])).toEqual([["Cash jar", 12_000, 0, true], ["Store card", -45_000, 0, true]])
    expect(b.household.ledger.accounts.every((a) => a.known.day === today)).toBe(true)
  })
})

describe("how cards are paid", () => {
  const store = uuid() as AccountId
  const draft: SetupDraft = { ...both(), byHand: [{ id: store, name: "Store card", kind: "creditCard", amount: Money.cents(45_000) }] }
  const inLedger = (b: Built, i: number) => {
    const { cardHabit, paidFrom } = b.household.ledger.accounts[i]!
    return [cardHabit, paidFrom]
  }
  it("likely in full, on the day its payments fall, from the everyday account", () => {
    const b = made(draft), chequing = b.accounts[0]!.id
    expect(b.accounts[0]!.payment).toBeUndefined()
    expect(b.accounts[1]).toMatchObject({ payment: { kind: "inFull", day: 20 }, paidFrom: chequing })
    expect(inLedger(b, 1)).toEqual([{ kind: "statementInFull", statementDay: 29, dueDay: 20 }, chequing])
    // With no payment to go by.
    expect(inLedger(b, 2)).toEqual([{ kind: "statementInFull", statementDay: 24, dueDay: 15 }, chequing])
  })
  it("as the person says, through every change", () => {
    const { key } = made(draft).accounts[1]!, out = made(saying(draft, key, { payment: { kind: "leftOut" } }))
    expect(inLedger(out, 1)).toEqual([undefined, undefined])
    expect(firstForecast(out.household, today)!.unpaidCards).toEqual(["Credit card ••5560"])
    // Paid from one that's since been taken out: the everyday account again.
    const go = made(saying(draft, key, { payment: { kind: "asYouGo" }, paidFrom: uuid() as AccountId }))
    expect(inLedger(go, 1)).toEqual([{ kind: "payAsYouGo", lagDays: 2 }, go.accounts[0]!.id])
    expect(inLedger(made(without(draft, "0")), 0)).toEqual([undefined, undefined])
  })
  it("payments into a card aren't regular income, also with no bank account to show for them", () => {
    const rows = ["09", "10", "11"].map((m) => `2026-${m}-20,PAYMENT - THANK YOU,,300.00\n2026-${m}-03,CLOUD STORAGE,3.99,\n`).join("")
    const draft = draftWith(["card.csv", `Date,Description,Withdrawals,Deposits\n${rows}`]), [a] = made(draft).accounts
    expect(foundItems(made(saying(draft, a!.key, { kind: "creditCard" })).household, []).map((f) => f.item.name)).toEqual(["Cloud Storage"])
  })
  it("a refund's day isn't the day it's paid", () => {
    const rows = (pays: string) => ["09", "10", "11"].map((m) => `2026-${m}-20,${pays},,300.00\n2026-${m}-25,HARDWARE STORE REFUND,,20.00\n2026-${m}-26,BOOK NOOK,45.00,\n`).join("")
    const draft = draftWith(["card.csv", `Date,Description,Withdrawals,Deposits\n${rows("PAYMENT - THANK YOU")}`]), [a] = made(draft).accounts
    expect(made(saying(draft, a!.key, { kind: "creditCard" })).accounts[0]!.payment).toEqual({ kind: "inFull", day: 20 })
  })
})

describe("what repeats, and the first forecast", () => {
  const built = () => made(both()).household
  const finished = (h: Household, isKept: (name: string) => boolean) => finish(h, foundItems(h, []).map((f) => ({ ...f, isOn: isKept(f.item.name) })), { today, fresh })
  it("schedules what's kept and says when it's tightest", () => {
    const h = built(), found = foundItems(h, [])
    expect(found.map((f) => f.item.name)).toEqual(["Payroll Northwind Logistics", "Rent Maple Court", "City Hydro", "Prairie Mobile"])
    expect(found.every((f) => f.isOn && !f.isSeen)).toBe(true)
    const done = finished(h, (n) => n !== "Prairie Mobile")
    expect(done.scheduling.items.map((i) => i.name)).toEqual(["Payroll Northwind Logistics", "Rent Maple Court", "City Hydro"])
    expect(done.ledger.entries.flatMap((e) => (e.kind === "recorded" ? accountPostings(e).filter((p) => p.settles) : [])))
      .toHaveLength(found.filter((f) => f.item.name !== "Prairie Mobile").reduce((n, f) => n + f.item.rows.length, 0))
    expect([done.preferences.setupPending, done.preferences.nextSteps]).toEqual([undefined, true])

    const f = firstForecast(done, today)!
    expect([f.daily.length, f.daily[0], f.isFlat]).toEqual([43, 318_452, false])
    expect(f.nextPay).toEqual({ name: "Payroll Northwind Logistics", amount: 248_012, day: day("2026-12-18") })
    expect(f.goingOutNames).toEqual(["City Hydro"])
    expect(f.goingOut).toBeGreaterThan(8_000)
    expect(f.goingOut).toBeLessThan(12_000)
    expect([f.lowest.day, f.relief]).toEqual([day("2026-12-12"), day("2026-12-18")])
    expect(f.unpaidCards).toEqual([])
    // The card's payment on the 18th is what its last statement closed at: owed now, less what's been bought since.
    const at = (iso: string) => f.daily[day(iso) - today]!
    expect(at("2026-12-18") - at("2026-12-17")).toBe(248_012 - 988)
  })
  it("with nothing kept only the card moves it, and with no account it starts with an empty one", () => {
    const bare = finished(built(), () => false), f = firstForecast(bare, today)!
    expect([f.isFlat, f.nextPay]).toEqual([false, undefined])
    const card = bare.ledger.accounts[1]!.id
    const unpaid = Result.getOrThrow(change(bare, { domain: "ledger", command: { kind: "setCardPayment", card, habit: undefined, from: undefined } }))
    expect(firstForecast(unpaid, today)!.isFlat).toBe(true)
    const nothing = finish(made(draftWith()).household, [], { today, fresh })
    expect(nothing.ledger.accounts.map((a) => a.name)).toEqual(["Chequing"])
    expect(firstForecast(made(draftWith()).household, today)).toBeUndefined()
  })
  it("puts the account the forecast was about first, where Overview follows it", () => {
    const h = made(draftWith(["b.csv", bareChequing], ["chequing.qfx", halfAYear])).household, done = finished(h, () => false)
    expect([h, done].map((x) => [mainAccount(x)!.name, firstForecast(x, today)!.account.name])).toEqual([["New account", "Chequing ••1234"], ["Chequing ••1234", "Chequing ••1234"]])
  })
  it("ticks stay with the transactions they were put on, and what's found later waits to be seen", () => {
    const first = made(draftWith(["chequing.qfx", halfAYear])).household, seen = foundItems(first, [])
    const looked = lookedAt([], turned(seen, seen[1]!, false))
    // Worked out again: other rows, the same transactions.
    const again = foundItems(made(draftWith(["chequing.qfx", halfAYear])).household, looked)
    expect(again.map((f) => [f.isOn, f.isSeen])).toEqual([[true, true], [false, true], [true, true], [true, true]])
    // Kept while its file is out.
    expect(foundItems(made(draftWith(["chequing.qfx", halfAYear])).household, lookedAt(looked, []))[1]!.isOn).toBe(false)
    const gym = Array.from({ length: 6 }, (_, i) => `2026-${String(6 + i).padStart(2, "0")}-09,CLOUD DRIVE,9.99,,4500********5560\n`).join("")
    const more = foundItems(made(draftWith(["chequing.qfx", halfAYear], ["card.csv", `Date,Description,Withdrawals,Deposits,Card\n${gym}`])).household, looked)
    expect(more.filter((f) => !f.isSeen).map((f) => f.item.name)).toEqual(["Cloud Drive"])
    expect(more.find((f) => f.item.name === "Rent Maple Court")!.isOn).toBe(false)
  })
  it("next steps go by what the statements show, the done ones first", () => {
    const h = finished(built(), () => true), steps = nextSteps(h, false)
    expect(steps.map((s) => s.kind)).toEqual(["statements", "regular", "olderDownload", "pay", "bill", "budget", "assistant"])
    expect(steps.map((s) => s.isDone)).toEqual([true, true, false, false, false, false, false])
    expect(steps.slice(0, 3).map((s) => [s.title, s.detail])).toEqual([["Statements added", "2 accounts"], ["Regular items scheduled", "4 items"], ["Add an older download of Credit card ••5560", "So its monthly bills can be found"]])
    expect(nextSteps(made(draftWith()).household, false).map((s) => s.kind)).toEqual(["statements", "regular", "budget", "assistant"])
  })
  it("IM-126: sees money coming from another account, what a card owes now, and what came since the balance", () => {
    const everyday = account("Everyday", 1000, "2026-12-01"), rainy = account("Rainy day", 5000, "2026-12-01", { kind: "savings" })
    const visa = account("Rewards Visa", 0, "2026-12-01", { kind: "creditCard" }), store = account("Store card", -200, "2026-11-20", { kind: "creditCard" })
    const h: Household = {
      ...made(draftWith()).household, scheduling: { items: [transfer("Top up", 300, monthly(20), rainy, everyday)] },
      ledger: ledger([everyday, rainy, visa, store], [row(everyday, -54.2, "2026-12-03"), row(visa, -18.4, "2026-12-04"), row(store, 200, "2026-11-28")])
    }
    const f = firstForecast(h, today)!
    expect(f).toMatchObject({ isFlat: false, nextPay: undefined, goingOut: 0, current: 94_580, hasMovedSince: true, unpaidCards: ["Rewards Visa"] })
    expect(f.daily.at(-1)).toBe(100_000 - 5_420 + 30_000)
  })

  it("UB-55, UB-56: a later file finds the account its layout made, and another account's never lands in it without a word", () => {
    const h = finish(made(draftWith(["chequing.csv", bareChequing])).household, [], { today, fresh }), on = day("2026-12-10")
    const later = importFiles(h, [{ name: "later.csv", text: `${bareChequing}\n12/08/2026,HYDRO,96.10,,1512.53` }], on, fresh())
    const after = Result.getOrThrow(change(h, later.command))
    expect([after.ledger.accounts.length, after.importing.history[0]]).toMatchObject([1, { added: 1, duplicates: 5 }])
    expect(after.ledger.accounts[0]!.known.amount).toBe(151_253)
    const other = importFiles(h, [{ name: "card.csv", text: bareCard }], on, fresh())
    const apart = Result.getOrThrow(change(h, other.command)), [chequing, card] = apart.ledger.accounts
    expect(chequing).toEqual(h.ledger.accounts[0])
    expect(apart.importing.history[0]!.accountIDs).toEqual([card!.id])
    expect(other.says).toContain(`the new account ${card!.name}`)
    // The same for a statement that names its account.
    const named = finish(made(both()).household, [], { today, fresh }), again = importFiles(named, [{ name: "chequing.qfx", text: halfAYear }], on, fresh())
    expect(Result.getOrThrow(change(named, again.command)).importing.history[0]).toMatchObject({ added: 0 })
    expect(again.waiting).toEqual([])
  })
})
