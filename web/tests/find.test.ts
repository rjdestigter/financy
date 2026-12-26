import { describe, expect, it } from "vitest"
import { find, foundWords } from "../src/application/find.ts"
import type { Household } from "../src/contexts/household/index.ts"
import { type Entry, postingFor, type RowPart } from "../src/contexts/ledger/index.ts"
import type { CategoryId, EntryId, LineId, RowId } from "../src/shared-kernel/index.ts"
import { readSought } from "../src/ui/field-number.ts"
import { $, account, d, ledger, row } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

const visa = account("Rewards Visa", -100, "2026-12-01", { kind: "creditCard" }), chequing = account("Chequing", 100, "2026-12-01")
const food = demo().ledger.categories.find((c) => c.name === "Groceries")!.id as CategoryId
let n = 0
const paid = (day: string, dollars: number, payee: string, more: { readonly memo?: string; readonly parts?: ReadonlyArray<RowPart>; readonly bank?: string } = {}): Entry => {
  const amount = $(-dollars)
  return {
    kind: "recorded", id: `E${n += 1}` as EntryId, day: d(day), payee, memo: more.memo ?? "", isMove: false, postings: [
      { to: "account", account: visa.id, amount, row: `R${n}` as RowId, ...(more.bank ? { bank: { description: more.bank } } : {}) },
      ...(more.parts ?? [{ amount, category: food }]).map(postingFor)
    ]
  }
}
const home = (...entries: ReadonlyArray<Entry>): Household => {
  const h = demo()
  return { ...h, ledger: { ...ledger([visa, chequing], entries), categories: h.ledger.categories } }
}
const seek = (h: Household, typed: string) => find(h, readSought(typed)).found
const names = (h: Household, typed: string) => seek(h, typed).map((f) => f.payee)

describe("finding a transaction", () => {
  const line = (name: string, dollars: number): RowPart => ({ amount: $(-dollars), category: food, line: { id: name as LineId, name } })
  it("UA-24: an amount finds a receipt by its line, and any payment of it", () => {
    const h = home(paid("2026-12-01", 60, "Superstore", { parts: [line("Olive oil", 42.17), line("Bread", 17.83)] }), paid("2026-12-02", 42.17, "Hardware"), paid("2026-12-03", 42.9, "Gas"))
    expect(seek(h, "42.17").map((f) => [f.payee, f.line?.name])).toEqual([["Hardware", undefined], ["Superstore", "Olive oil"]])
    expect(names(h, "42")).toEqual(["Gas", "Hardware", "Superstore"])
    expect(names(h, "$60 olive")).toEqual(["Superstore"])
    expect(names(h, "60.01")).toEqual([])
  })
  it("an accent or a sign by itself isn't in everything", () => {
    const h = home(paid("2026-12-01", 5, "Café"))
    for (const typed of ["^", "`", "\u0301"]) expect(names(h, typed)).toEqual([])
    const shops = home(paid("2026-12-01", 5, "がま"), paid("2026-12-02", 5, "Ǘber"), paid("2026-12-03", 5, "Καφές"), paid("2026-12-04", 5, "ΟΣΤΡΑΚΟ"))
    expect(["か", "が", "uber", "καφες", "ΟΣ", "ος"].map((typed) => names(shops, typed))).toEqual([[], ["がま"], ["Ǘber"], ["Καφές"], ["ΟΣΤΡΑΚΟ"], ["ΟΣΤΡΑΚΟ"]])
  })
  it("UA-25: capitals and accents don't matter, and every word has to be somewhere", () => {
    const h = home(paid("2026-12-01", 5, "Café Aurora", { memo: "with Sam", bank: "SQ *AURORA 0142" }))
    for (const typed of ["cafe", "CAFÉ sam", "sq *aurora", "aur 5.00", "$ cafe"]) expect(names(h, typed)).toEqual(["Café Aurora"])
    expect(names(h, "cafe zebra")).toEqual([])
    expect(names(h, "   ")).toEqual([])
  })
  it("UA-26: in every account, newest first, the one recorded last first within a day", () => {
    const h = home(paid("2026-12-01", 1, "A shop"), row(chequing, -1, "2026-12-03", undefined, visa), paid("2026-12-01", 1, "B shop"))
    expect(seek(h, "1").map((f) => [f.day, f.payee === "A shop" || f.payee === "B shop" ? f.payee : f.detail])).toEqual([
      [d("2026-12-03"), expect.stringContaining("Transfer")], [d("2026-12-03"), expect.stringContaining("Transfer")], [d("2026-12-01"), "B shop"], [d("2026-12-01"), "A shop"]
    ])
    expect(seek(h, "a shop")[0]!.detail).toBe("Rewards Visa · Food › Groceries")
  })
  it("lists 200 at most, and says so", () => {
    const h = home(...Array.from({ length: 230 }, () => paid("2026-12-01", 1, "Coffee")))
    const { count, found } = find(h, readSought("coffee"))
    expect([count, found.length, foundWords(count), foundWords(1)]).toEqual([230, 200, "The newest 200 of 230 transactions. Type more to narrow it down.", "1 transaction, newest first"])
  })
  it("reads a number the way this computer writes it", () => {
    expect(readSought("2 100,50 loyer", "fr-CA")).toEqual([{ text: "2 100,50", amount: { exact: $(2100.5) } }, { text: "loyer" }])
    expect(readSought("1,250 $", "en-CA")).toEqual([{ text: "1,250", amount: { dollars: 1250 } }])
    expect(readSought("42,17 42.17 -$1,250.00 1.250", "de-DE").map((w) => w.amount)).toEqual([{ exact: $(42.17) }, { exact: $(42.17) }, { exact: $(1250) }, { dollars: 1250 }])
    expect(readSought("2 100", "en-CA").map((w) => w.text)).toEqual(["2", "100"])
  })
})
