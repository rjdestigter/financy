import { Result } from "effect"
import type { Household, HouseholdCommand } from "../../../contexts/household/index.ts"
import { register } from "../../../contexts/ledger/index.ts"
import { type CatalogueItem, itemCalled } from "../../../contexts/purchases/index.ts"
import { type CatalogueItemId, type LineId, nameKey } from "../../../shared-kernel/index.ts"
import { doing, refuse, together } from "../../dealing.ts"
import { dontWriteItemAs, mergeItems, renameItem, writeItemAs } from "../../items.ts"
import { flag, type Given, needed, text } from "../arguments.ts"
import { itemNamed } from "../finding.ts"
import { answers, type Asked, did, tool } from "../tool.ts"
import { counted } from "../words.ts"

/* The things the household buys, tidied up: their names, how they're written, and two that are one. */

const which = needed(text("The item's name, or a way it's written, as list_items gives it."), "It needs `item`, an item's name.")
const catalogueOf = (h: Household) => h.purchases.catalogue ?? []
const purchases = (command: Extract<HouseholdCommand, { domain: "purchases" }>["command"]): HouseholdCommand => ({ domain: "purchases", command })
const ledger = (command: Extract<HouseholdCommand, { domain: "ledger" }>["command"]): HouseholdCommand => ({ domain: "ledger", command })
interface ItsLine { readonly id: LineId; readonly name: string }
const linesOf = (h: Household, item: CatalogueItemId): ReadonlyArray<ItsLine> => register(h.ledger).flatMap((r) => r.parts.flatMap(({ line }) => (line?.item === item ? [{ id: line.id, name: line.name }] : [])))
const calling = (lines: ReadonlyArray<ItsLine>, name: string): ReadonlyArray<HouseholdCommand> => (lines.length === 0 ? [] : [ledger({ kind: "renameLines", lines: lines.map((l) => l.id), name })])
const says = (item: CatalogueItem, text: string): boolean => item.aliases.some((a) => nameKey(a) === nameKey(text))

const renaming = { item: which, newName: needed(text(), "It needs `newName`."), renameLines: flag("Also rename the lines linked to it. Default false.") }
const rename = ({ item: named, newName: name, renameLines = false }: Given<typeof renaming>, { household: h }: Asked) => Result.gen(function*() {
  const it = yield* itemNamed(h, named), other = itemCalled(catalogueOf(h).filter((i) => i.id !== it.id), name), all = linesOf(h, it.id), others = renameLines ? all.filter((l) => l.name !== name) : []
  if (other) return yield* refuse(`“${other.name}” is another item already. To make them one, use merge_items.`)
  if (name === it.name) {
    // Already called that, it can still bring its lines' names in line.
    return yield* others.length === 0 ? answers(`It's already called “${name}”${renameLines ? " and its lines have that name" : ""}. Nothing changed.`)
      : did(together(calling(others, name)), `“${name}” already had that name; ${counted(others.length, "past line")} took it.`, `renamed lines to “${name}”.`)
  }
  const { command } = yield* renameItem(h, it.id, name)
  return yield* did(together([command, ...calling(others, name)]), `Renamed the catalogue item “${it.name}” to “${name}”. ${
    renameLines ? `${counted(others.length, "past line")} took the new name.` : `Its ${counted(all.length, "line")} keep their own names (renameLines renames them).`}`, `renamed the item “${it.name}” to “${name}”.`)
})

const merging = { item: needed(text("The item that goes."), "It needs `item`, an item's name."), into: needed(text("The item kept."), "It needs `into`, an item's name."), renameLines: flag("Give the moved lines the kept item's name. Default false.") }
const merge = ({ into, item, renameLines = false }: Given<typeof merging>, { household: h }: Asked) => Result.gen(function*() {
  const goes = yield* itemNamed(h, item), kept = yield* itemNamed(h, into), moving = linesOf(h, goes.id), others = renameLines ? moving.filter((l) => l.name !== kept.name) : []
  if (goes.id === kept.id) return yield* refuse("`item` and `into` are the same item.")
  const { command } = yield* mergeItems(h, goes.id, kept.id)
  return yield* did(together([command, ...calling(others, kept.name)]), `Merged “${goes.name}” into “${kept.name}”: ${counted(moving.length, "line")} now link to it, and “${goes.name}”${
    goes.aliases.length === 0 ? " is a way it's written" : " and its writtenAs are ways it's written"}.${renameLines ? ` ${counted(others.length, "line")} took the name “${kept.name}”.` : ""}`,
  `merged the item “${goes.name}” into “${kept.name}”.`)
})

const deleting = { item: which, reassignTo: text("Another item its lines link to before it goes.") }
const remove = ({ item, reassignTo }: Given<typeof deleting>, { household: h }: Asked) => Result.gen(function*() {
  const it = yield* itemNamed(h, item), uses = linesOf(h, it.id).length, to = reassignTo === undefined ? undefined : yield* itemNamed(h, reassignTo)
  if (to?.id === it.id) return yield* refuse("`reassignTo` is the item being deleted.")
  if (!to && uses > 0) return yield* refuse(`${counted(uses, "line")} ${uses === 1 ? "uses" : "use"} “${it.name}”. Give \`reassignTo\`, another item for ${uses === 1 ? "it" : "them"}, or merge it with merge_items.`)
  const { command } = yield* doing(h, together([...(to ? [ledger({ kind: "relinkLines", from: it.id, to: to.id })] : []), purchases({ kind: "removeItem", item: it.id })]), "")
  return yield* did(command, `Deleted the catalogue item “${it.name}”.${to ? ` Its ${counted(uses, "line")} now link to “${to.name}”.` : ""}`, `deleted the item “${it.name}”.`)
})

const writing = { item: which, text: needed(text("As printed."), "It needs `text`, as printed.") }
const write = ({ item, text: as }: Given<typeof writing>, { household: h }: Asked) => Result.gen(function*() {
  const it = yield* itemNamed(h, item), other = itemCalled(catalogueOf(h), as)
  if (nameKey(as) === nameKey(it.name) || says(it, as)) return yield* answers(`“${it.name}” already matches “${as}”. Nothing changed.`)
  if (!other) return yield* did((yield* writeItemAs(h, it.id, as)).command, `“${as}” now links to “${it.name}”.`, `added “${as}” to how “${it.name}” is written.`)
  if (nameKey(other.name) === nameKey(as)) return yield* refuse(`“${as}” is the name of the item “${other.name}”. To make them one, use merge_items.`)
  const { command } = yield* doing(h, together([purchases({ kind: "dontWriteItemAs", item: other.id, text: as }), purchases({ kind: "writeItemAs", item: it.id, text: as })]), "")
  return yield* did(command, `“${as}” now links to “${it.name}”. It was a way “${other.name}” is written; it isn't any more. Lines already linked to “${other.name}” stay so.`, `added “${as}” to how “${it.name}” is written.`)
})

const unwriting = { item: which, text: needed(text(), "It needs `text`.") }
const unwrite = ({ item, text: as }: Given<typeof unwriting>, { household: h }: Asked) => Result.gen(function*() {
  const it = yield* itemNamed(h, item)
  if (nameKey(as) === nameKey(it.name)) return yield* refuse(`“${as}” is the item's name; rename it with rename_item.`)
  if (!says(it, as)) return yield* refuse(`“${it.name}” isn't written “${as}”. Its writtenAs: ${it.aliases.length === 0 ? "none" : it.aliases.join(", ")}.`)
  return yield* did((yield* dontWriteItemAs(h, it.id, as)).command, `“${as}” no longer links to “${it.name}”. Lines already linked stay so.`, `took “${as}” off how “${it.name}” is written.`)
})

export const tidyingTheCatalogue = {
  rename_item: tool("Renames a catalogue item. With renameLines, past transaction lines linked to it take the new name too; without, they keep their own names. A name another item has is refused: use merge_items.", renaming, rename),
  merge_items: tool("Merges one catalogue item into another: its lines link to the one kept, and its name and writtenAs become ways the kept one is written. With renameLines, those lines take the kept item's name.", merging, merge),
  delete_item: tool("Deletes a catalogue item. Only one no line uses, unless reassignTo names another item for its lines first; otherwise it's refused, saying how many lines use it.", deleting, remove),
  add_written_as: tool("Adds a way an item is written on receipts, e.g. \"KS MLK 2% 4L\", so receipt lines printed that way link to it; lines already written that way and not linked link now. If another item has that writing, it moves, and the answer says so.", writing, write),
  remove_written_as: tool("Takes a way of writing off an item, so receipt lines printed that way no longer link to it. Lines already linked stay linked. The item's own name can't be taken off (rename_item).", unwriting, unwrite)
}
