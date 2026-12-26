import { Result } from "effect"
import { type LineId, nameKey, type PartId, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { type BillFile, type BillRefusal, inCents, refuseBill } from "./bill-file.ts"
import { type Bill, type Biller, type BillLine, type BillTemplate, type BillTemplateLine, hasTemplate, type Meter } from "./bill.ts"
import { isMetered } from "./estimate.ts"

/* Whose bill a file is, and which of the template's lines each of its lines is. */

/** A scheduled item, and its bills if it has any. */
export interface Named {
  readonly item: ScheduledItemId
  readonly name: string
  readonly biller: Biller | undefined
}

const quoted = (name: string): string => `“${name}”`

/**
 * The one a bill is from: called the same, or else the only one with bills whose name has the bill's in it, or the other way round.
 * All of them when several are called the same.
 */
const billersCalled = (called: string, among: ReadonlyArray<Named>): ReadonlyArray<Named> => {
  const key = nameKey(called)
  if (key === "") return []
  const same = among.filter((n) => nameKey(n.name) === key), withBills = same.filter((n) => hasTemplate(n.biller))
  if (same.length > 0) return withBills.length > 0 ? withBills : same.slice(0, 1)
  const near = among.filter((n) => hasTemplate(n.biller) && nameKey(n.name) !== "" && (nameKey(n.name).includes(key) || key.includes(nameKey(n.name))))
  return near.length === 1 ? near : []
}

type Reading = NonNullable<BillFile["readings"]>[number]
/** By its name or its unit. It can be left out when there's one. */
const metersFor = ({ meter }: Reading, { meters }: BillTemplate): ReadonlyArray<Meter> => {
  if (!meter) return meters.length === 1 ? meters : []
  const key = nameKey(meter), called = meters.filter((m) => nameKey(m.name) === key)
  return called.length > 0 ? called : meters.filter((m) => nameKey(m.unit) === key)
}

/** The meter a reading is of, or why it can't be told. A use in another unit would spoil the prices worked out from it. */
const meterRead = (r: Reading, of: string, template: BillTemplate): Result.Result<{ readonly meterID: PartId; readonly amount: number }, string> => {
  const [meter, another] = metersFor(r, template), names = (meters: ReadonlyArray<Meter>) => meters.map((m) => m.name).join(", ") || "none"
  if (!meter) return Result.fail(`${of} has no meter called ${quoted(r.meter ?? "")} (it has ${names(template.meters)}).`)
  if (another) return Result.fail(`${of} has more than one meter that ${quoted(r.meter ?? "")} could be (${names(metersFor(r, template))}). Say which by its name.`)
  if (r.unit !== undefined && nameKey(r.unit) !== "" && nameKey(meter.unit) !== "" && nameKey(r.unit) !== nameKey(meter.unit)) {
    return Result.fail(`${of}'s ${meter.name} is in ${meter.unit}, and the bill's reading is in ${r.unit}. Give it in ${meter.unit}.`)
  }
  return Result.succeed({ meterID: meter.id, amount: r.amount })
}

/** By what it says it is, then by its own name. Undefined when two are called that. */
const templateLineFor = ({ line, name }: BillFile["lines"][number], { lines, meters }: BillTemplate): BillTemplateLine | undefined =>
  [line, name].flatMap((text) => {
    const path = (text ?? "").split(/[›>]/).map(nameKey).filter((p) => p !== ""), last = path.at(-1), of = path.at(-2)
    const called = lines.filter((l) => last !== undefined && nameKey(l.name) === last && (of === undefined || meters.some((m) => m.id === l.meterID && nameKey(m.name) === of)))
    return called.length === 1 ? called : []
  })[0]

/** Printed quantities closer than this are the same. */
const sameWithin = 0.005
const isSame = (a: number, b: number): boolean => Math.abs(a - b) < sameWithin

/**
 * What a meter used, by the quantities on the lines that charge by it. All the same: that. Otherwise the ones for what's used are prices in
 * tiers, which add up, and the others charge on all of it. Undefined when those don't agree.
 */
const usedByLines = (m: Meter, filed: ReadonlyArray<BillLine>, { lines }: BillTemplate): number | undefined => {
  const metered = filed.flatMap(({ billLineID, quantity, unit }) => {
    const l = lines.find((x) => x.id === billLineID)
    return !l || quantity === undefined || quantity < 0 || !isMetered(l) || l.meterID !== m.id || (unit !== undefined && nameKey(unit) !== nameKey(m.unit)) ? [] : [{ quantity, isTier: l.isUsage }]
  })
  const [first] = metered
  if (!first || metered.every((x) => isSame(x.quantity, first.quantity))) return first?.quantity
  const tiers = metered.filter((x) => x.isTier), whole = metered.filter((x) => !x.isTier).map((x) => x.quantity)
  const added = tiers.length === 0 ? undefined : tiers.reduce((sum, x) => sum + x.quantity, 0)
  const [all] = whole
  if (all === undefined) return added
  return whole.every((w) => isSame(w, all)) && (added === undefined || isSame(added, all)) ? all : undefined
}

export interface FiledBill {
  readonly of: Named
  readonly bill: Bill
  /** It takes the place of one with the same day on it. */
  readonly isReplaced: boolean
  /** What the template doesn't have. It stays on the bill, and later estimates leave it out. */
  readonly unlinked: ReadonlyArray<string>
}

/** The bill a file is, or why it can't be filed. */
export const billFrom = (file: BillFile, among: ReadonlyArray<Named>, newId: () => string): Result.Result<FiledBill, BillRefusal> => {
  const [of, another] = billersCalled(file.biller, among)
  if (!of) {
    const billers = among.filter((n) => hasTemplate(n.biller)).map((n) => n.name)
    return refuseBill(`No scheduled item is called ${quoted(file.biller)}.${billers.length === 0 ? "" : ` Items with a bill template: ${billers.join(", ")}.`}`)
  }
  if (another) return refuseBill(`More than one scheduled item with a bill template is called ${quoted(file.biller)}. Give them different names first.`)
  if (!hasTemplate(of.biller)) return refuseBill(`${of.name} has no bill template yet; set one up on the Bills screen first.`)
  const { template } = of.biller, had = of.biller.received?.find((b) => b.date === file.date)
  const read = (file.readings ?? []).map((r) => meterRead(r, of.name, template)), unread = read.filter(Result.isFailure)
  if (unread.length > 0) return refuseBill(unread.map((r) => r.failure).join(" "))
  const matched = file.lines.map((l) => ({ l, to: templateLineFor(l, template) }))
  const lines = matched.map(({ l, to }): BillLine => {
    const unit = l.unit ?? (l.quantity === undefined ? undefined : template.meters.find((m) => m.id === to?.meterID)?.unit)
    return {
      id: newId() as LineId, name: to?.name ?? l.name, amount: inCents(l.amount),
      ...(l.quantity === undefined ? {} : { quantity: l.quantity }), ...(unit === undefined ? {} : { unit }), ...(to ? { billLineID: to.id } : {})
    }
  })
  const readings = read.filter(Result.isSuccess).map((r) => r.success)
  const byLines = template.meters.flatMap((m) => {
    const used = readings.some((r) => r.meterID === m.id) ? undefined : usedByLines(m, lines, template)
    return used === undefined ? [] : [{ meterID: m.id, amount: used }]
  })
  return Result.succeed({
    of, isReplaced: had !== undefined, unlinked: matched.filter((x) => !x.to).map((x) => x.l.name),
    bill: {
      id: had?.id ?? newId() as PartId, date: file.date, readings: [...readings, ...byLines], lines,
      note: [file.note, file.source && `From ${file.source}`].filter((n) => n).join(" · ") || (had?.note ?? ""),
      ...(file.from === undefined ? {} : { from: file.from }), ...(file.to === undefined ? {} : { to: file.to }),
      ...(had?.document === undefined ? {} : { document: had.document })
    }
  })
}
