import { Match, Result, Schema } from "effect"
import type { CategoryId, PartId } from "../../shared-kernel/index.ts"
import { type BillTemplate, type BillTemplateLine, type Meter, mostUsed } from "./bill.ts"
import { isMetered } from "./estimate.ts"

/* Changing how a bill is worked out, by hand. */

/** What a line's prices and use come from the bills for. Someone's own figure isn't theirs to change again. */
type Price = "fixed" | "perDay" | "perUnit" | "rate"
/** What can be said of a line. `undefined` takes away what it had. */
export type LineDetails = {
  readonly [K in Price | "basis" | "isUsage" | "name"]?: BillTemplateLine[K]
} & {
  readonly [K in "categoryID" | "ends" | "meterID" | "untaxed"]?: BillTemplateLine[K] | undefined
}

export type TemplateChange =
  | { readonly kind: "addLine"; readonly line: BillTemplateLine }
  | { readonly kind: "editLine"; readonly line: PartId; readonly details: LineDetails }
  | { readonly kind: "removeLine"; readonly line: PartId }
  | { readonly kind: "addMeter"; readonly meter: Meter }
  | { readonly kind: "editMeter"; readonly meter: PartId; readonly details: Partial<Pick<Meter, "name" | "unit">> }
  | { readonly kind: "removeMeter"; readonly meter: PartId }
  /** What's used on the bill paid in a month, 1 to 12. */
  | { readonly kind: "setUse"; readonly meter: PartId; readonly month: number; readonly used: number }
  /** Whether prices and use are worked out from the bills. */
  | { readonly kind: "follow"; readonly follows: boolean }
  /** Its bills are kept. */
  | { readonly kind: "removeLines" }

export class BillingRefusal extends Schema.TaggedError<BillingRefusal>()("BillingRefusal", { message: Schema.String }) {}
type Decided = Result.Result<BillTemplate, BillingRefusal>
const refuse = (message: string): Decided => Result.fail(new BillingRefusal({ message }))

const prices: ReadonlyArray<Price> = ["fixed", "perDay", "perUnit", "rate"]
/** Prices are never below zero, only what's the same on each bill, as a credit is. */
const problemWith = (d: LineDetails, { lines, meters }: BillTemplate, hasCategory: (c: CategoryId) => boolean): string | undefined =>
  d.name !== undefined && d.name.trim() === "" ? "Give it a name."
    : prices.some((p) => d[p] !== undefined && !Number.isFinite(d[p])) || [d.perDay, d.perUnit, d.rate].some((p) => p !== undefined && p < 0) ? "A price can't be less than zero."
    : d.rate !== undefined && d.rate > 1 ? "A tax is 100% at most."
    : d.meterID !== undefined && !meters.some((m) => m.id === d.meterID) ? "That meter isn't there any more."
    : d.categoryID !== undefined && !hasCategory(d.categoryID) && !lines.some((l) => l.categoryID === d.categoryID) ? "That category isn't there any more." : undefined

/** Without what was taken away. */
const edited = (line: BillTemplateLine, { name, ...details }: LineDetails): BillTemplateLine =>
  Object.fromEntries(Object.entries({ ...line, ...details, ...(name === undefined ? {} : { name: name.trim() }) }).filter(([, value]) => value !== undefined)) as unknown as BillTemplateLine

/** The breakdown that was removed, as it was. Undefined when there was none. */
export const broughtBack = ({ setAside, ...t }: BillTemplate): BillTemplate | undefined => (setAside && setAside.length > 0 ? { ...t, lines: setAside } : undefined)

export const changedTemplate = (t: BillTemplate, change: TemplateChange, hasCategory: (c: CategoryId) => boolean): Decided => {
  const { lines, meters } = t, noLine = () => refuse("That line isn't there any more."), noMeter = () => refuse("That meter isn't there any more.")
  return Match.value(change).pipe(Match.discriminatorsExhaustive("kind")({
    addLine: ({ line }): Decided => {
      const wrong = problemWith(line, t, hasCategory)
      return wrong === undefined ? Result.succeed({ ...t, lines: [...lines, line] }) : refuse(wrong)
    },
    editLine: ({ details, line: id }): Decided => {
      const wrong = problemWith(details, t, hasCategory)
      if (!lines.some((l) => l.id === id)) return noLine()
      if (wrong !== undefined) return refuse(wrong)
      return Result.succeed({ ...t, lines: lines.map((l) => (l.id === id ? edited(l, details) : l)), followsBills: t.followsBills && !prices.some((p) => details[p] !== undefined) })
    },
    // Taking the breakdown away is something else: that one can come back as it was.
    removeLine: ({ line }): Decided =>
      !lines.some((l) => l.id === line) ? noLine()
        : lines.length === 1 ? refuse("It's the only line. Use “Remove breakdown” to take the whole breakdown away.")
        : Result.succeed({ ...t, lines: lines.filter((l) => l.id !== line) }),
    addMeter: ({ meter }): Decided => Result.succeed({ ...t, meters: [...meters, meter] }),
    editMeter: ({ details: { name, unit }, meter }): Decided =>
      !meters.some((m) => m.id === meter) ? noMeter()
        : name?.trim() === "" || unit?.trim() === "" ? refuse(name === undefined ? "Say what it counts, such as kWh." : "Give it a name.")
        : Result.succeed({ ...t, meters: meters.map((m) => (m.id === meter ? { ...m, ...(name === undefined ? {} : { name: name.trim() }), ...(unit === undefined ? {} : { unit: unit.trim() }) } : m)) }),
    removeMeter: ({ meter }): Decided => {
      const by = lines.find((l) => isMetered(l) && l.meterID === meter)
      return !meters.some((m) => m.id === meter) ? noMeter() : by ? refuse(`${by.name} is worked out from it. Change that line first.`)
        : Result.succeed({ ...t, meters: meters.filter((m) => m.id !== meter), lines: lines.map((l) => (l.meterID === meter ? edited(l, { meterID: undefined }) : l)) })
    },
    setUse: ({ meter, month, used }): Decided =>
      !meters.some((m) => m.id === meter) ? noMeter() : !Number.isFinite(used) ? refuse("Type a number.")
        : used > mostUsed ? refuse(`That's past ${mostUsed.toLocaleString("en-CA")}. Check it.`)
        : Result.succeed({
          ...t, followsBills: false,
          meters: meters.map((m) => (m.id === meter ? { ...m, usage: Array.from({ length: 12 }, (_, i) => (i === month - 1 ? Math.max(0, used) : m.usage[i] ?? 0)) } : m))
        }),
    follow: ({ follows }): Decided => Result.succeed({ ...t, followsBills: follows }),
    removeLines: (): Decided => Result.succeed(lines.length === 0 ? t : { ...t, lines: [], setAside: lines })
  }))
}
