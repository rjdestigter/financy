import { Result } from "effect"
import { describe, expect, it } from "vitest"
import type { ToolName } from "../src/contexts/assistance/index.ts"
import type { Household } from "../src/contexts/household/index.ts"
import { register, unsound } from "../src/contexts/ledger/index.ts"
import { itemCalled } from "../src/contexts/purchases/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { allowing, call } from "./support/assistant.ts"
import { demo } from "./support/fixtures.ts"

/* An assistant tidies up the catalogue as the Items screen would. */

const start = allowing(demo(), { changing: true })
const does = (h: Household, tool: ToolName, sent: unknown) => {
  const done = call(h, tool, sent)
  expect(done.ok, done.text).toBe(true)
  expect(unsound(done.h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(done.h))).household).toEqual(done.h)
  return done
}
const refused = (tool: ToolName, sent: unknown, h = start): string => {
  const { ok, text } = call(h, tool, sent)
  expect(ok, text).toBe(false)
  return text
}
const named = (h: Household, name: string) => itemCalled(h.purchases.catalogue ?? [], name)
const linesOf = (h: Household, name: string) => register(h.ledger).flatMap((r) => r.parts.flatMap(({ line }) => (line?.item !== undefined && line.item === named(h, name)?.id ? [line.name] : [])))
const count = (n: number, word = "line") => `${n} ${word}${n === 1 ? "" : "s"}`
const milk = "Milk 2% 4L", eggs = "Eggs large 12", dozens = "Eggs large 24"

describe("the item catalogue, by an assistant", () => {
  const lines = linesOf(start, milk).length
  it("renames one, its lines only when asked", () => {
    expect(lines).toBeGreaterThan(0)
    const { did, h, text } = does(start, "rename_item", { item: "ks 2% milk 4l", newName: "Milk" })
    expect(text).toBe(`Renamed the catalogue item “${milk}” to “Milk”. Its ${count(lines)} keep their own names (renameLines renames them).`)
    expect(did).toBe(`renamed the item “${milk}” to “Milk”.`)
    expect(linesOf(h, "Milk")).toEqual(linesOf(start, milk))
    const along = does(h, "rename_item", { item: "Milk", newName: "Milk", renameLines: true })
    expect(along.text).toBe(`“Milk” already had that name; ${count(lines, "past line")} took it.`)
    expect(new Set(linesOf(along.h, "Milk"))).toEqual(new Set(["Milk"]))
    expect(does(start, "rename_item", { item: milk, newName: "Milk", renameLines: true }).h.ledger).toEqual(along.h.ledger)
    expect(does(along.h, "rename_item", { item: "Milk", newName: "Milk", renameLines: true })).toMatchObject({ did: undefined, text: "It's already called “Milk” and its lines have that name. Nothing changed." })
    expect(refused("rename_item", { item: milk, newName: "bananas" })).toContain("“Bananas” is another item already. To make them one, use merge_items.")
  })
  it("merges two, and only the lines that moved take the name", () => {
    const { did, h, text } = does(start, "merge_items", { item: dozens, into: eggs, renameLines: true }), kept = linesOf(start, eggs), moved = linesOf(start, dozens)
    expect(text).toContain(`Merged “${dozens}” into “${eggs}”: ${count(moved.length)} now link to it, and “${dozens}” and its writtenAs are ways it's written.`)
    expect(did).toBe(`merged the item “${dozens}” into “${eggs}”.`)
    expect(named(h, "KS LG EGGS 24")).toMatchObject({ name: eggs })
    expect(linesOf(h, eggs).toSorted()).toEqual([...kept, ...moved.map(() => eggs)].toSorted())
    expect(refused("merge_items", { item: eggs, into: "EGGS LRG 12" })).toContain("`item` and `into` are the same item.")
  })
  it("deletes one once its lines have another", () => {
    const n = linesOf(start, dozens).length
    expect(refused("delete_item", { item: dozens })).toContain(`${count(n)} use`)
    expect(refused("delete_item", { item: dozens, reassignTo: dozens })).toContain("`reassignTo` is the item being deleted.")
    const { h, text } = does(start, "delete_item", { item: dozens, reassignTo: eggs })
    expect(text).toBe(`Deleted the catalogue item “${dozens}”. Its ${count(n)} now link to “${eggs}”.`)
    expect(named(h, dozens)).toBeUndefined()
    expect(linesOf(h, eggs)).toHaveLength(linesOf(start, eggs).length + n)
  })
  it("adds and takes off ways it's written", () => {
    const { did, h, text } = does(start, "add_written_as", { item: milk, text: "MLK 2PC" })
    expect([text, did]).toEqual([`“MLK 2PC” now links to “${milk}”.`, `added “MLK 2PC” to how “${milk}” is written.`])
    expect(does(h, "add_written_as", { item: milk, text: "mlk 2pc" })).toMatchObject({ did: undefined })
    const taken = does(h, "add_written_as", { item: eggs, text: "MLK 2PC" })
    expect(taken.text).toContain(`It was a way “${milk}” is written; it isn't any more.`)
    expect(named(taken.h, "MLK 2PC")).toMatchObject({ name: eggs })
    expect(refused("add_written_as", { item: eggs, text: "Bananas" })).toContain("“Bananas” is the name of the item “Bananas”.")
    const off = does(h, "remove_written_as", { item: milk, text: "MLK 2PC" })
    expect(off.text).toBe(`“MLK 2PC” no longer links to “${milk}”. Lines already linked stay so.`)
    expect(off.h).toEqual(start)
    expect(refused("remove_written_as", { item: milk, text: "MLK 2PC" })).toContain(`“${milk}” isn't written “MLK 2PC”. Its writtenAs: MILK 2% 4L, KS 2% MILK 4L.`)
    expect(refused("remove_written_as", { item: milk, text: milk })).toContain("is the item's name; rename it with rename_item.")
  })
})
