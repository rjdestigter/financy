import { Result } from "effect"
import { describe, expect, it } from "vitest"
import type { ToolName } from "../src/contexts/assistance/index.ts"
import { recordReceipt } from "../src/application/receipts.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type Account, register, type RegisterRow, unsound } from "../src/contexts/ledger/index.ts"
import { itemCalled } from "../src/contexts/purchases/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import type { CatalogueItemId, LineId, Moment, ReceiptId } from "../src/shared-kernel/index.ts"
import { allowing, call, shown } from "./support/assistant.ts"
import { account, d, row as entry } from "./support/build.ts"
import { homeWith, inside, top } from "./support/budget.ts"

/* A receipt that an assistant read, put on its payment or kept until there is one. It needs no switch, and tells no more than it was sent without one. */

const today = "2026-12-14"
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
  return text
}
const adds = (h: Household, sent: object) => does(h, "add_receipt", sent), removes = (h: Household, sent: object) => does(h, "remove_receipt", sent)

const chequing = account("Everyday Chequing", 1000, "2026-12-01"), card = { kind: "creditCard" } as const
const amex = account("American Express", 0, "2026-12-01", card), tire = account("Canadian Tire", 0, "2026-12-01", card)
const auto = top("Auto"), food = top("Food"), maintenance = inside(auto, "Maintenance"), groceries = inside(food, "Groceries")
let prints = 0
/** A row as a statement has it. */
const has = (h: Household, a: Account, payee: string, dollars: number, day: string): readonly [Household, RegisterRow] => {
  const e = { ...entry(a, dollars, day, undefined, undefined, { bank: { fingerprint: `p${++prints}` }, needsReview: true }), payee }, after = { ...h, ledger: { ...h.ledger, entries: [...h.ledger.entries, e] } }
  return [after, register(after.ledger).find((r) => r.entry === e.id)!]
}
/** The American Express has cards ending 1004 and 7019, and the store's own card ends 5287. */
const home = (): Household => {
  const h = homeWith({ accounts: [chequing, amex, tire], categories: [auto, food, maintenance, groceries] })
  return { ...h, purchases: {}, importing: { ...h.importing, links: [{ account: amex.id, importKey: "1004", cardNumbers: ["7019"] }, { account: tire.id, importKey: "5287" }] } }
}
const reading = (h: Household) => allowing(h, { reading: true })
const now = (h: Household, r: RegisterRow) => register(h.ledger).find((x) => x.row === r.row)!
const names = (h: Household, r: RegisterRow) => now(h, r).parts.flatMap((p) => (p.line ? [p.line.name] : []))
const receiptOn = (h: Household) => h.purchases.receipts?.map((s) => s.transactionID)

const oilChange = (payment: object | undefined = { method: "American Express", last4: "1004" }) => ({
  store: "Canadian Tire #285", date: "2026-12-10", total: 193.17, payment, lines: [{ text: "OIL CHG SYN", name: "Synthetic oil change", amount: 183.97, category: "Auto › Maintenance" }], taxes: [{ name: "GST", amount: 9.2 }]
})
const turkey = {
  store: "Prairie Grocer #12", date: "2026-12-10", total: 52.85, payment: { last4: "1004" }, lines: [{ text: "TURKEY", name: "Turkey", amount: 50.33, category: "Food › Groceries" }], taxes: [{ name: "GST", amount: 2.52 }]
}

describe("add_receipt", () => {
  it("AO-42: goes by its card, also when another card names the store", () => {
    const [one, shop] = has(home(), tire, "CANADIAN TIRE #285", -193.17, "2026-12-10"), [h, paid] = has(one, amex, "CDN TIRE STORE 285", -193.17, "2026-12-11")
    const { did, h: after, text } = adds(h, oilChange())
    expect([receiptOn(after), names(after, paid), names(after, shop), now(after, paid).category]).toEqual([[paid.row], ["Synthetic oil change", "GST"], [], maintenance.id])
    expect(text).toBe([
      `Added the receipt from Canadian Tire #285, $193.17 on Dec 10, 2026. Status: matched. It matched a transaction in American Express (transaction id ${paid.row}), which is now split into 2 lines.`,
      "New in the item catalogue: Synthetic oil change."
    ].join("\n"))
    expect(did).toBe("added a receipt from Canadian Tire #285, $193.17 on Dec 10, 2026.")
    expect(after.purchases.receipts?.[0]).toMatchObject({ fileName: "From Claude" })
    expect(adds(reading(h), oilChange()).text).toContain("It matched “CDN TIRE STORE 285” on Dec 11, 2026 in American Express")
  })
  it("waits, and says why, when no payment can be it", () => {
    const [h, shop] = has(home(), tire, "CANADIAN TIRE #285", -193.17, "2026-12-10"), { h: after, text } = adds(h, oilChange())
    expect([receiptOn(after), names(after, shop)]).toEqual([[undefined], []])
    expect(text).toContain("Status: waiting. No transaction matches it yet (same amount, from the day before to five days after, in an account its card can be in)")
    expect(adds(h, oilChange({ last4: "8842" })).text).toContain("Status: waiting. No account has a card ending 8842, so it can't be matched until one does.")
    expect(adds(h, oilChange({ method: "Cash" })).text).toContain("It was paid in cash")
  })
  it("is refused when it doesn't add up to the cent, and leaves nothing behind", () => {
    const gum = { store: "Corner Store", date: "2026-12-10", total: 3.48, lines: [{ text: "GUM", name: "Gum", amount: 1.1 }, { text: "MINTS", name: "Mints", amount: 2.2 }], taxes: [{ name: "GST", amount: 0.17 }] }
    expect(refused(home(), "add_receipt", gum)).toBe("Its lines and taxes add up to $3.47, not the total of $3.48. Nothing was added.")
    const { h, text } = adds(home(), { ...gum, total: "$3.47" })
    expect(text).toContain("New in the item catalogue: Gum, Mints.")
    expect(h.purchases.catalogue).toHaveLength(2)
    // 0.1 + 0.2 isn't 0.3 in floating point.
    adds(home(), { store: "Corner Store", date: "2026-12-10", total: 0.3, lines: [{ text: "GUM", amount: 0.1 }, { text: "MINTS", amount: 0.2 }] })
  })
  it.each([
    [{ itemNames: "sometimes" }, "`itemNames` should be auto, rename or newItem."], [{ date: "2026-12-00" }, "`date` should be a date like"], [{ total: 1e12 }, "`total` should be in dollars"], [{ lines: [] }, "It has no lines."],
    [{ store: undefined }, "It needs `store`."], [{ lines: [{ text: "A", amount: "x" }, { amount: 1 }] }, "`lines[0].amount` should be in dollars, e.g. 1250.00. It needs `lines[1].text`."]
  ])("refuses %j", (sent, why) => {
    expect(refused(home(), "add_receipt", { ...turkey, ...sent })).toContain(why)
  })
  it("names categories the app doesn't have", () => {
    expect(adds(home(), { ...turkey, lines: [{ ...turkey.lines[0], category: "Food › Feasts" }] }).text)
      .toContain("Not categories the app has, so those lines go under the transaction's category: Food › Feasts.")
  })
  it("lets go of a payment that its card isn't on", () => {
    const [one, shop] = has(home(), tire, "CANADIAN TIRE #285", -193.17, "2026-12-10"), wrong = adds(one, oilChange({ last4: "5287" })).h
    // As a file from before can have it.
    const old = { ...wrong, purchases: { ...wrong.purchases, receipts: wrong.purchases.receipts!.map(({ receipt: { payment: _, ...receipt }, ...s }) => ({ ...s, receipt })) } }
    const [h, paid] = has(old, amex, "CDN TIRE STORE 285", -193.17, "2026-12-10"), { h: after, text } = adds(h, oilChange())
    expect([receiptOn(after), names(after, shop), now(after, shop).memo, names(after, paid).length]).toEqual([[paid.row], [], "", 2])
    expect(text).toContain(`It was matched to a transaction in Canadian Tire (transaction id ${shop.row}), which its card isn't on, so the lines it gave that were taken off.`)
    expect(text).toContain(`Status: matched to a transaction in American Express (transaction id ${paid.row}).\nIts transaction now has this receipt's 2 lines.`)
  })
})

describe("the names on a receipt", () => {
  const almond = "Earth's Own Almond, Unsweetened 1.75 L", drink = (name?: string) => ({ ...turkey, total: 5.49, taxes: [], lines: [{ text: "So Nice", amount: 5.49, category: "Food › Groceries", ...(name === undefined ? {} : { name }) }] })
  const soy = { id: "00000000-0000-4000-9000-00000000A001" as CatalogueItemId, name: "So Nice soy milk", aliases: ["So Nice"], note: "", categoryID: groceries.id }
  /** Soy milk is in the catalogue, and maybe on a line from November. */
  const withSoy = (isUsed: boolean) => {
    const [one, before] = has(home(), amex, "PRAIRIE GROCER", -4.49, "2026-11-02"), base = { ...one, purchases: { catalogue: [soy] } }
    const used = isUsed ? Result.getOrThrow(change(base, { domain: "ledger", command: {
      kind: "splitRow", row: before.row, receipt: "00000000-0000-4000-9000-00000000B001" as ReceiptId, category: groceries.id, note: "", isLookedAt: true,
      lines: [{ amount: 449 as never, category: groceries.id, line: { id: "00000000-0000-4000-9000-00000000C001" as LineId, name: soy.name, item: soy.id } }]
    } })) : base
    const [h, paid] = has(used, amex, "PRAIRIE GROCER #12", -5.49, "2026-12-10")
    return { h, paid }
  }
  it("a new item is made when the one it's printed as is on other lines", () => {
    const { h, paid } = withSoy(true), { h: after, text } = adds(h, drink(almond)), catalogue = after.purchases.catalogue!
    expect([names(after, paid), itemCalled(catalogue, "So Nice")?.name, catalogue.find((i) => i.id === soy.id)?.aliases]).toEqual([[almond], almond, []])
    expect(text).toContain(`Catalogue: Made a new catalogue item “${almond}” for “So Nice”. “So Nice soy milk” is unchanged and keeps its past line, and no longer matches “So Nice”.`)
    expect(text).not.toContain("New in the item catalogue")
  })
  it("it's renamed when nothing else is it, or when that's asked", () => {
    const free = withSoy(false), asked = withSoy(true)
    expect(adds(free.h, drink(almond)).text).toContain(`Renamed the catalogue item “So Nice soy milk” to “${almond}” (no other transaction's line used it).`)
    const forced = adds(asked.h, { ...drink(almond), itemNames: "rename" })
    expect(forced.text).toContain("; 1 past line links to it and keep their own names")
    expect(forced.h.purchases.catalogue?.map((i) => i.name)).toEqual([almond])
    expect(adds(free.h, { ...drink(almond), itemNames: "newItem" }).h.purchases.catalogue).toHaveLength(2)
  })
  it("one that has the name is it from now on", () => {
    const { h } = withSoy(true), other = { ...soy, id: "00000000-0000-4000-9000-00000000A002" as CatalogueItemId, name: almond, aliases: [] }
    const { h: after, text } = adds({ ...h, purchases: { ...h.purchases, catalogue: [soy, other] } }, drink(almond))
    expect(text).toContain(`“So Nice” now links to the catalogue item “${almond}” instead of “So Nice soy milk”.`)
    expect(after.purchases.catalogue).toHaveLength(2)
  })
  it("none is the item's own", () => {
    const { h, paid } = withSoy(true)
    expect(names(adds(h, drink()).h, paid)).toEqual(["So Nice soy milk"])
  })
  it("read again, its lines are what the new copy says, told line by line to an assistant that may see them", () => {
    const [one, paid] = has(home(), amex, "PRAIRIE GROCER #12", -5.49, "2026-12-10"), h = adds(one, drink("Soy milk")).h
    const seen = adds(reading(h), drink(almond))
    expect(seen.text).toContain(`Its transaction's lines: “${almond}”: renamed “Soy milk” to “${almond}”`)
    expect([names(seen.h, paid), seen.h.purchases.receipts?.length]).toEqual([[almond], 1])
    expect(adds(seen.h, drink(almond)).text).toContain("nothing on it changed.")
    const unseen = adds(h, drink(almond)).text
    expect(unseen).toContain("Its transaction now has this receipt's 1 line.")
    expect(unseen).not.toContain("PRAIRIE")
  })
  it("read again, lines that were changed since stay", () => {
    const [one, paid] = has(home(), amex, "PRAIRIE GROCER #12", -5.49, "2026-12-10"), h = allowing(adds(one, drink("Soy milk")).h, { changing: true })
    const mine = does(h, "update_transaction", { id: paid.row, editLines: [{ line: 1, name: "My own words" }] }).h, { h: after, text } = adds(mine, drink(almond))
    expect(text).toContain("Its lines were changed since it was read, so they're left as they are.")
    expect(names(after, paid)).toEqual(["My own words"])
  })
})

describe("remove_receipt", () => {
  const which = { store: "Prairie Grocer", date: "2026-12-10", total: 52.85 }, [start, paid] = has(home(), amex, "PRAIRIE GROCER #12", -52.85, "2026-12-10"), h = adds(start, turkey).h
  it("frees its transaction, which keeps the lines", () => {
    const { did, h: after, text } = removes(h, which)
    expect([names(after, paid), after.purchases.receipts]).toEqual([["Turkey", "GST"], []])
    expect(text).toBe(`Removed the receipt from Prairie Grocer #12 on Dec 10, 2026. Its transaction, a transaction in American Express (transaction id ${paid.row}), keeps its lines (clear_lines takes them off). A receipt can be matched to it again.`)
    expect(did).toBe("removed the receipt from Prairie Grocer #12 on Dec 10, 2026.")
    expect(receiptOn(adds(after, turkey).h)).toEqual([paid.row])
  })
  it("takes the lines off when that's asked, and it stays under its one category", () => {
    const { h: after, text } = removes(reading(h), { ...which, clear_lines: true })
    expect([names(after, paid), now(after, paid).category, now(after, paid).memo]).toEqual([[], groceries.id, ""])
    expect(text).toContain("no longer has its lines: it's filed under Food › Groceries as one amount.")
    expect(removes(h, { ...which, clear_lines: true }).text).not.toMatch(/Groceries|PRAIRIE GROCER/)
    expect(receiptOn(adds(after, turkey).h)).toEqual([paid.row])
    // Also after someone put them in other words.
    const own = does(allowing(h, { changing: true }), "update_transaction", { id: paid.row, editLines: [{ line: 1, name: "Butterball" }] }).h
    expect(names(removes(own, { ...which, clear_lines: true }).h, paid)).toEqual([])
  })
  it("says when it had none, and what to do with one that was typed in", () => {
    expect(removes(adds(home(), turkey).h, which).text).toBe("Removed the receipt from Prairie Grocer #12 on Dec 10, 2026. It wasn't matched to a transaction.")
    // Cash, written down from the receipt itself.
    const waits = adds(home(), turkey).h, cash = Result.getOrThrow(recordReceipt(waits, waits.purchases.receipts![0]!.id, amex.id, d(today), { now: 1e9 as Moment, id: () => `00000000-0000-4000-9000-00000000D${String(++prints).padStart(3, "0")}` }))
    expect(removes(Result.getOrThrow(change(waits, cash.command)), which).text).toContain("It was typed in, maybe recorded from this receipt: the user can delete it (delete_transaction) if it shouldn't be there.")
  })
  it.each([[{ total: undefined }, "It needs the receipt's store, date (yyyy-mm-dd) and total. Nothing was changed."], [{ total: 52.86 }, "No receipt from Prairie Grocer on Dec 10, 2026 for $52.86."], [{ time: "09:00" }, "at 09:00."]])("refuses %j", (sent, why) => {
    expect(refused(h, "remove_receipt", { ...which, ...sent })).toContain(why)
  })
  it("asks which of two alike", () => {
    const two = adds(adds(home(), { ...turkey, time: "09:05" }).h, { ...turkey, time: "16:30" }).h
    expect(two.purchases.receipts).toHaveLength(2)
    expect(refused(two, "remove_receipt", which)).toContain("More than one receipt fits; give the store's full name, or the time list_receipts shows.")
    expect(removes(two, { ...which, time: "09:05" }).h.purchases.receipts?.map((s) => s.receipt.time)).toEqual(["16:30"])
  })
  it("is what the other tools show after it", () => {
    expect(shown(reading(h), "get_transaction", { id: paid.row })).toMatchObject({ receipt: { store: "Prairie Grocer #12", paymentLast4: "1004" }, lines: [{ name: "Turkey" }, { name: "GST" }] })
    expect(shown(h, "list_receipts").matched[0]).toMatchObject({ transactionId: paid.row, account: "American Express" })
  })
})
