import { describe, expect, it } from "vitest"
import { copyName, csvHeader, csvName, plainAmount, transactionsCsv } from "../src/application/transactions-csv.ts"
import type { Entry, RowPart } from "../src/contexts/ledger/index.ts"
import { register } from "../src/contexts/ledger/index.ts"
import type { EntryId, LineId, RowId } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, monthly, row } from "./support/build.ts"
import { homeWith, inside, top } from "./support/budget.ts"
import { demo } from "./support/fixtures.ts"

/* Taking every transaction out as a spreadsheet. */

/** Reads a file back as a spreadsheet would. */
const sheet = (text: string): ReadonlyArray<ReadonlyArray<string>> => {
  const rows: Array<Array<string>> = [[]]
  for (const [, quoted, plain, end] of text.replace(/^\uFEFF/, "").matchAll(/(?:"((?:[^"]|"")*)"|([^,\r\n]*))(,|\r\n)/g)) {
    rows.at(-1)!.push(quoted?.replaceAll("\"\"", "\"") ?? plain!)
    if (end === "\r\n") rows.push([])
  }
  return rows.slice(0, -1)
}

const chequing = account("Chequing", 1000, "2026-12-07"), savings = account("Savings", 5000, "2026-12-07", { kind: "savings" })
const food = top("Food"), groceries = inside(food, "Groceries"), household = top("Household")
let made = 0
const rowId = () => `00000000-0000-4000-7100-${String(++made).padStart(12, "0")}` as RowId
const receipt = (parts: ReadonlyArray<RowPart>, bank = {}): Entry => ({
  kind: "recorded", id: "00000000-0000-4000-7200-000000000001" as EntryId, day: d("2026-11-03"), payee: "Corner Grocer", memo: "", isMove: false,
  postings: [
    { to: "account", account: chequing.id, amount: $(-20), row: rowId(), bank: { fingerprint: "made-up", ...bank } },
    ...parts.map(({ amount, category, line }) => ({ to: "category" as const, category: category!, amount: -amount as typeof amount, ...(line ? { line } : {}) }))
  ]
})
const line = (name: string, more = {}) => ({ id: "00000000-0000-4000-7300-000000000001" as LineId, name, ...more })

describe("every transaction as a spreadsheet", () => {
  it("DM-83: a row for each line and one for the rest, by day, then account, then as recorded, and nothing a spreadsheet would run", () => {
    const rent = bill("Rent", 1, monthly(4), chequing)
    const split = receipt([
      { amount: $(-6.5), category: groceries.id, line: line("Milk 2% 4L", { quantity: 1, unit: "carton" }) }, { amount: $(-4.25), category: household.id, line: line("Soap") }, { amount: $(-9.25), category: food.id }
    ])
    const jo = { ...row(savings, 250, "2026-11-04", undefined, undefined, { bank: { foreignAmount: "€9.99" } }), payee: "Smith, \"Jo\"\nJr", isMove: true } as Entry
    const formula = { ...row(chequing, -1, "2026-11-04", { item: rent.id, nominal: d("2026-11-04") }, undefined, { bank: { balance: $(812.34) }, needsReview: true }), payee: "=HYPERLINK(1)", memo: "-x" } as Entry
    const h = homeWith({ accounts: [chequing, savings], categories: [food, groceries, household], entries: [jo, formula, split], items: [rent] })
    const { text, transactions } = transactionsCsv(h), idOf = (payee: string) => register(h.ledger).find((r) => r.payee === payee)!.row
    expect(transactions).toBe(3)
    expect(text.split("\r\n")).toEqual([
      `\uFEFF${csvHeader.join(",")}`,
      `2026-11-03,Chequing,Corner Grocer,-6.50,Food › Groceries,Milk 2% 4L,1,carton,,No,-20.00,,,,No,Imported,${idOf("Corner Grocer")}`,
      `2026-11-03,Chequing,Corner Grocer,-4.25,Household,Soap,,,,No,-20.00,,,,No,Imported,${idOf("Corner Grocer")}`,
      `2026-11-03,Chequing,Corner Grocer,-9.25,Food,,,,,No,-20.00,,,,No,Imported,${idOf("Corner Grocer")}`,
      `2026-11-04,Chequing,'=HYPERLINK(1),-1.00,,,,,'-x,No,-1.00,812.34,,Rent,Yes,Typed in,${idOf("=HYPERLINK(1)")}`,
      `2026-11-04,Savings,"Smith, ""Jo""\nJr",250.00,,,,,,Yes,250.00,,€9.99,,No,Typed in,${idOf("Smith, \"Jo\"\nJr")}`,
      ""
    ])
  })
  it("DM-84: has every transaction, and its rows add up to it to the cent", () => {
    const h = demo(), rows = register(h.ledger), { text, transactions } = transactionsCsv(h), [head, ...cells] = sheet(text)
    expect(head).toEqual(csvHeader)
    expect(cells.every((c) => c.length === csvHeader.length)).toBe(true)
    const at = (name: (typeof csvHeader)[number]) => csvHeader.indexOf(name), sums = new Map<string, number>()
    for (const c of cells) sums.set(c[at("Transaction ID")]!, (sums.get(c[at("Transaction ID")]!) ?? 0) + Math.round(Number(c[at("Amount")]) * 100))
    expect(transactions).toBe(rows.length)
    expect(sums).toEqual(new Map(rows.map((r) => [r.row, r.amount])))
  })
  it("a transaction whose lines come to more than it still adds up", () => {
    const h = homeWith({ accounts: [chequing], categories: [food], entries: [receipt([{ amount: $(-21.5), category: food.id, line: line("Over") }, { amount: $(1.5), category: food.id }])] })
    expect(sheet(transactionsCsv(h).text).slice(1).map((c) => c[3])).toEqual(["-21.50", "1.50"])
  })
  it("without any, it's the header alone", () => {
    expect(transactionsCsv(homeWith({ accounts: [chequing], categories: [] })).text).toBe(`\uFEFF${csvHeader.join(",")}\r\n`)
  })
  it("writes amounts and names plainly", () => {
    expect([$(0.05), $(-1200), $(0), $(-0.05)].map(plainAmount)).toEqual(["0.05", "-1200.00", "0.00", "-0.05"])
    expect([csvName(d("2026-12-07")), copyName(d("2026-12-07"))]).toEqual(["Financy transactions 2026-12-07.csv", "Financy backup 2026-12-07.json"])
  })
})
