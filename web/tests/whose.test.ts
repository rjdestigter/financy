import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { type FileRow, kindNamed, type KeyedAccount, newestBalance, ownersAmong, readBankFile, unknownAccounts, unnamedAccount } from "../src/contexts/importing/index.ts"
import type { AccountKind } from "../src/contexts/ledger/index.ts"
import { type AccountId, Days, Money } from "../src/shared-kernel/index.ts"

/* Which account a file's rows are for. Every account number, payee and amount is made up. */

const on = Days.fromIso as (iso: string) => ReturnType<typeof Days.addDays>
const today = on("2026-12-07")
const row = (accountText: string, day: string, dollars: number, more: Partial<FileRow> = {}): FileRow =>
  ({ accountText, day: on(day), description: "CORNER STORE", amount: Money.cents(dollars * 100), index: 0, ...more })
const has = (dollars: number) => ({ balance: Money.cents(dollars * 100) })
const account = (name: string, kind: AccountKind, importKey?: string): KeyedAccount => ({ id: name as AccountId, kind, ...(importKey === undefined ? {} : { importKey }) })
const owners = (accounts: ReadonlyArray<KeyedAccount>, ...names: ReadonlyArray<string>) => Object.fromEntries(ownersAmong(accounts)(names.map((n) => row(n, "2026-12-01", -1))))
const unknown = (rows: ReadonlyArray<FileRow>, accounts: ReadonlyArray<KeyedAccount> = []) => unknownAccounts(rows, accounts, today)

it.each([
  ["Checking 000-7781234", "chequing"], ["Savings 000-9990001", "savings"], ["Moneymrkt 5", "savings"], ["Creditline 77", "loan"], ["Card 4500000000005560", "creditCard"],
  ["4500********5560", "creditCard"], ["5200000000001234", "creditCard"], ["Visa", "creditCard"], ["MASTERCARD 5200000000001234", "creditCard"],
  ["Chequing Plan - 0 - 55501234-cheq-0", "chequing"], ["Compte chèques 12345", "chequing"], ["Épargne", "savings"], ["Prêt auto 55", "loan"], ["Marge de crédit 9", "loan"],
  ["Line of Credit", "loan"], ["Carte de crédit", "creditCard"], ["Hypothèque 1", "mortgage"], ["Mortgage 000-1", "mortgage"], ["01234-5551234", undefined], ["Maple Bank", undefined],
  ["", undefined], ["Sloan 123", undefined], ["Client card 5560", undefined],
  ["'5191230000001177'", "creditCard"]
])("the kind of account %s is", (name, kind) => expect(kindNamed(name)).toBe(kind))

describe("the account a name in a file is for", () => {
  it("IM-29: a key of digits has to end a number, its groups counted as one", () => {
    const visa = account("Visa", "creditCard", "1234"), cards = [visa, account("Mastercard", "creditCard", "5678")]
    for (const written of ["5200123400005678", "5200 1234 0000 5678", "5200-1234-0000-5678"]) {
      expect([owners(cards, written), owners([visa], written)]).toEqual([{ [written]: "Mastercard" }, {}])
    }
    for (const written of ["5200 1234  0000 5678", "5200 1234 - 0000 5678"]) expect(owners([visa], written)).toEqual({})
    expect(owners([visa], "Visa 1234 (joint)")).toEqual({ "Visa 1234 (joint)": "Visa" })
  })
  it("is found by the key as it's written", () => {
    expect(owners([account("Everyday", "chequing", "000 778 1234")], "Checking 000-7781234")).toEqual({})
    expect(owners([account("Everyday", "chequing", "CHEQ-0")], "Chequing Plan - 0 - 55501234-cheq-0")).toEqual({ "Chequing Plan - 0 - 55501234-cheq-0": "Everyday" })
    expect(owners([account("Everyday", "chequing", ""), account("Joint", "chequing")], "Checking 1")).toEqual({})
  })
  it("IM-30: two with one number are told apart by the kind it says", () => {
    const both = [account("Savings", "savings", "0001"), account("Chequing", "chequing", "0001")]
    expect(owners(both, "Checking 000-4440001", "000-4440001")).toEqual({ "Checking 000-4440001": "Chequing" })
  })
  it("the longest key counts for more", () => {
    expect(owners([account("Card", "creditCard", "7788"), account("Visa", "creditCard", "Visa 4500000000007788")], "Visa 4500000000007788")).toEqual({ "Visa 4500000000007788": "Visa" })
  })
  it("IM-31: one that fits two names in the file is neither's, however one name is written", () => {
    const card = [account("Card", "creditCard", "7788")], visa = "Visa 4500000000007788", master = "Mastercard 5200000000007788"
    expect(owners(card, visa, master)).toEqual({})
    expect(owners(card, visa, "VISA  4500000000007788")).toEqual({ [visa]: "Card", "VISA  4500000000007788": "Card" })
    expect(unknown([row(visa, "2026-12-03", -42), row(master, "2026-12-03", -10)], card).map((u) => [u.accountText, u.mayBe, u.importKey]))
      .toEqual([[visa, "Card", visa], [master, "Card", master]])
    // A number that's only somewhere inside another card's doesn't make it that card.
    expect(unknown([row("Card 5200123400005678", "2026-12-03", -42)], [account("Visa", "creditCard", "1234")]).map((u) => u.mayBe)).toEqual([undefined])
  })
})

describe("the balance a file gives", () => {
  it("IM-35, IM-55: is of its own day, never before its row and never ahead", () => {
    const of = (balanceDay: string) => newestBalance([row("", "2026-12-04", -5, { ...has(95), balanceDay: on(balanceDay) })], today)
    expect([of("2026-12-06"), of("2026-12-02"), of("2026-12-20")].map((b) => Days.toIso(b!.day))).toEqual(["2026-12-06", "2026-12-04", "2026-12-07"])
  })
  it("IM-57: is the newest, by its day, then its row's, then its place in the file", () => {
    const newest = (...rows: ReadonlyArray<FileRow>) => [rows, rows.toReversed()].map((r) => newestBalance(r, today)?.amount)
    const alone = (day: string, dollars: number) => row("", day, 0, { ...has(dollars), isBalanceOnly: true })
    expect(newest(alone("2026-12-07", 7), alone("2026-12-06", 6))).toEqual([700, 700])
    expect(newest(row("", "2026-12-04", -5, { ...has(90), index: 0 }), row("", "2026-12-04", -5, { ...has(95), index: 1 }), row("", "2026-12-05", -5))).toEqual([9_000, 9_000])
    expect([newestBalance([row("", "2026-12-05", -5)], today), newestBalance([alone("2026-12-09", 7)], today)]).toEqual([undefined, { amount: 700, day: today, isAlone: true }])
  })
})

describe("an account that isn't here yet", () => {
  it.each([
    ["450000******5560", "Credit card ••5560", "5560"], ["4500********5560", "Credit card ••5560", "5560"], ["Visa 4500 00** **** 5560", "Credit card ••5560", "5560"],
    ["Chequing Plan - 0 - 12345678-cheq-0", "Chequing ••5678", "Chequing Plan - 0 - 12345678-cheq-0"], ["Creditline 77", "Loan ••77", "Creditline 77"], ["Épargne", "Savings", "Épargne"],
    [" Maple Bank ", "Maple Bank", "Maple Bank"], ["", "New account", undefined], [unnamedAccount, "New account", undefined]
  ])("%s is called and kept as", (text, name, importKey) => {
    const [found] = unknown([row(text, "2026-12-01", -10)])
    expect([found!.name, found!.importKey]).toEqual([name, importKey])
  })
  it("IM-34: is found in its next file, with more or fewer stars", () => {
    const [found] = unknown([row("450000******5560", "2026-12-01", -10)])
    expect(unknown([row("4500********5560", "2026-12-05", -20)], [account("Visa", "creditCard", found!.importKey)])).toEqual([])
  })
  it("takes all of its name when another ends the same", () => {
    const found = unknown([
      row("Checking 000-4440001", "2026-12-01", -50, has(1_200)), row("Checking 000-4440001", "2026-11-20", 900, { index: 1 }), row("Savings 000-4440001", "2026-12-02", 200, has(8_000)),
      row("Visa 4500000000007788", "2026-12-03", -42), row("Mastercard 5200000000007788", "2026-12-03", -10)
    ])
    expect(found.map((f) => [f.name, f.importKey === f.accountText, f.balance?.amount, f.transactions])).toEqual([
      ["Chequing ••0001", true, 120_000, 2], ["Savings ••0001", true, 800_000, 1], ["Credit card ••7788", true, undefined, 1], ["Credit card ••7788", true, undefined, 1]
    ])
    expect([found[0]!.from, found[0]!.to]).toEqual([on("2026-11-20"), on("2026-12-01")])
  })
  it("from a file with both", () => {
    const { rows } = Result.getOrThrow(readBankFile(
      `Account Number,Date,Description,Amount\n01234-5551234,2026-11-13,PAYROLL,2480.12\n01234-5551234,2026-12-01,RENT,-1650.00\n4500000000005560,2026-12-03,FURNITURE BARN,-1234.56\n`, [], ownersAmong([])))
    expect(unknown(rows).map((f) => [f.name, f.kind, f.importKey, f.transactions])).toEqual([["Account ••1234", undefined, "01234-5551234", 2], ["Credit card ••5560", "creditCard", "5560", 1]])
    expect(unknown(rows.map((r) => ({ ...r, account: "Everyday" as AccountId })))).toEqual([])
  })
})
