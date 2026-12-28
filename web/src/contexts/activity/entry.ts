import { Schema } from "effect"
import { Moment, PartId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

/** Who made a change. */
export const Doer = Schema.Union([
  Schema.Struct({ kind: Schema.Literal("you") }),
  Schema.Struct({ kind: Schema.Literal("assistant"), name: opt(Schema.String) }),
  /** What Wealthsimple brought. */
  Schema.Struct({ kind: Schema.Literal("sync") }),
  /** What a bank's file brought. */
  Schema.Struct({ kind: Schema.Literal("import") }),
  /** The app by itself, such as a payment that records itself on its day. */
  Schema.Struct({ kind: Schema.Literal("app") }),
  /** It was there when the file was opened again: another window, or another computer. */
  Schema.Struct({ kind: Schema.Literal("elsewhere") })
])
export type Doer = typeof Doer.Type

/** One thing about a record in words, as they were on that day: an amount, a category's name. Without a side, it wasn't there. */
export const Fact = Schema.Struct({ label: Schema.String, before: opt(Schema.String), after: opt(Schema.String) })
export type Fact = typeof Fact.Type

/**
 * What became of one record. `was` and `is` are the record itself on both sides, so a change can be turned round or
 * played again. The name and the facts are for reading.
 */
export const RecordChange = Schema.Struct({
  /** What kind of thing it is, such as "transaction". */
  what: Schema.String,
  id: Schema.String,
  name: Schema.String,
  facts: Schema.Array(Fact),
  was: opt(Schema.Unknown),
  is: opt(Schema.Unknown),
  /** The app keeping count for itself: kept for going back, not told. */
  isAside: opt(Schema.Literal(true))
})
export type RecordChange = typeof RecordChange.Type

/** One change: the actions that were asked for by name, by whom and when, and what they did. Never changed once it's written. */
export const ActivityEntry = Schema.Struct({
  id: PartId,
  at: Moment,
  /** Such as "ledger/recordEntry". */
  actions: Schema.Array(Schema.String),
  by: Doer,
  says: Schema.String,
  /** The version of the household's file its records are of. */
  version: Schema.Int,
  changes: Schema.Array(RecordChange)
})
export type ActivityEntry = typeof ActivityEntry.Type

/** The id of what a household has one of, such as its retirement plan. Its name says what it is. */
export const theOnlyOne = "it"
export const didWhat = ({ is, was }: Pick<RecordChange, "is" | "was">): "added" | "changed" | "removed" => (was === undefined ? "added" : is === undefined ? "removed" : "changed")
/** What there is to tell of an entry. */
export const toldIn = ({ changes }: Pick<ActivityEntry, "changes">): ReadonlyArray<RecordChange> => changes.filter((c) => !c.isAside)
