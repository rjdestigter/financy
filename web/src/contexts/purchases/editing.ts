import { Match, Result, Schema } from "effect"
import { type CatalogueItemId, type CategoryId, nameKey } from "../../shared-kernel/index.ts"
import { alsoWritten, type Catalogue, type CatalogueItem, itemCalled, mergedInto, notWritten, withItem, withoutItem } from "./catalogue.ts"

/* What a person can do with the catalogue. A name, or a way something is written, is one thing's only. */

export type CatalogueCommand =
  | { readonly kind: "addItem"; readonly item: CatalogueItem }
  | { readonly kind: "renameItem"; readonly item: CatalogueItemId; readonly name: string }
  /** Where its lines go when they don't say. */
  | { readonly kind: "fileItem"; readonly item: CatalogueItemId; readonly category: CategoryId | undefined }
  /** Counted by the piece without a unit. */
  | { readonly kind: "countItemIn"; readonly item: CatalogueItemId; readonly unit: string }
  | { readonly kind: "writeItemAs"; readonly item: CatalogueItemId; readonly text: string }
  | { readonly kind: "dontWriteItemAs"; readonly item: CatalogueItemId; readonly text: string }
  /** The same thing under two names: its lines, name and spellings go to the other one. */
  | { readonly kind: "mergeItem"; readonly item: CatalogueItemId; readonly into: CatalogueItemId }
  /** Its lines stay, as nothing known. */
  | { readonly kind: "removeItem"; readonly item: CatalogueItemId }

export class CatalogueRefusal extends Schema.TaggedError<CatalogueRefusal>()("CatalogueRefusal", {
  reason: Schema.Literals(["unknownItem", "noName", "taken"]), message: Schema.String
}) {}
type Decision = Result.Result<Catalogue, CatalogueRefusal>
const refuse = (reason: CatalogueRefusal["reason"], message: string): Decision => Result.fail(new CatalogueRefusal({ reason, message }))
const taken = ({ name }: CatalogueItem): Decision => refuse("taken", `${name} is already called that. Merge them if they're the same thing.`)

export const editCatalogue = (catalogue: Catalogue, command: CatalogueCommand): Decision => {
  if (command.kind === "addItem") {
    const { item } = command, other = [item.name, ...item.aliases].flatMap((text) => itemCalled(catalogue, text) ?? [])[0]
    return nameKey(item.name) === "" ? refuse("noName", "Give it a name.") : other ? taken(other) : Result.succeed([...catalogue, item])
  }
  const it = catalogue.find((i) => i.id === command.item)
  if (!it) return refuse("unknownItem", "That item isn't in the catalogue any more.")
  return Match.value(command).pipe(Match.discriminatorsExhaustive("kind")({
    renameItem: ({ name: typed }): Decision => {
      const name = typed.trim(), other = itemCalled(catalogue.filter((i) => i.id !== it.id), name)
      return nameKey(name) === "" ? refuse("noName", "Give it a name.") : other ? taken(other)
        // One of the ways it's written that's its name now is said once.
        : Result.succeed(withItem(catalogue, it.id, (i) => ({ ...i, name, aliases: i.aliases.filter((a) => nameKey(a) !== nameKey(name)) })))
    },
    fileItem: ({ category }) => Result.succeed(withItem(catalogue, it.id, ({ categoryID: _, ...i }) => (category === undefined ? i : { ...i, categoryID: category }))),
    countItemIn: ({ unit }) => Result.succeed(withItem(catalogue, it.id, ({ unit: _, ...i }) => (unit.trim() === "" ? i : { ...i, unit: unit.trim() }))),
    writeItemAs: ({ text }) => {
      const other = itemCalled(catalogue, text)
      return nameKey(text) === "" ? refuse("noName", "Type how it's written.") : !other ? Result.succeed(alsoWritten(catalogue, it.id, text.trim()))
        : other.id === it.id ? refuse("taken", "It's already written that way.") : refuse("taken", `That's ${other.name} already. Merge them if they're the same thing.`)
    },
    dontWriteItemAs: ({ text }) => Result.succeed(notWritten(catalogue, it.id, text)),
    mergeItem: ({ into }) => (into === it.id || !catalogue.some((i) => i.id === into) ? refuse("unknownItem", "That item isn't in the catalogue any more.") : Result.succeed(mergedInto(catalogue, it, into))),
    removeItem: () => Result.succeed(withoutItem(catalogue, it.id))
  }))
}
