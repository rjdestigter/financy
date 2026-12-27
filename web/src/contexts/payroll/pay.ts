import { Schema } from "effect"
import { Cents, Day, Days, Money, nameKey, PartId } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

/** What a line on a pay is. In Quebec, `cpp` and `cpp2` are QPP and its second contribution. */
export const PayLineKind = Schema.Literals(["earning", "incomeTax", "cpp", "cpp2", "ei", "qpip", "rrsp", "deduction", "benefit"])
export type PayLineKind = typeof PayLineKind.Type

/** One line of a pay, with its name as printed. Amounts are positive, except pay that's taken back. */
export const PayItem = Schema.Struct({
  id: PartId,
  name: Schema.String,
  kind: PayLineKind,
  amount: Cents,
  yearToDate: opt(Cents),
  hours: opt(Schema.Finite)
})
export type PayItem = typeof PayItem.Type
export type PayLine = Omit<PayItem, "id">

export const PayStatement = Schema.Struct({
  id: PartId,
  payDate: Day,
  items: Schema.Array(PayItem),
  net: Cents,
  note: Schema.String,
  from: opt(Day),
  to: opt(Day),
  document: opt(Schema.String)
})
export type PayStatement = typeof PayStatement.Type

/** One pay: from its statement, or worked out ahead. */
export interface Pay {
  readonly payDate: Day
  readonly items: ReadonlyArray<PayLine>
  readonly net: Cents
}

// ── Lines ───────────────────────────────────────────────────────────────────────────────────────────────────────────

/** The order lines are shown in: pay, what's taken off it, and what's only taxed. */
export const lineOrder: ReadonlyArray<PayLineKind> = ["earning", "incomeTax", "cpp", "cpp2", "ei", "qpip", "rrsp", "deduction", "benefit"]

/** Taken off the pay. A benefit is taxed, but never was in it. */
export const isDeduction = (kind: PayLineKind): boolean => kind !== "earning" && kind !== "benefit"

/** A name to compare: no accents, no capitals, and spaces for punctuation. */
const plain = (name: string): string => nameKey(name.normalize("NFD").replaceAll(/\p{M}+/gu, "")).replaceAll(/[.%]+/g, " ").trim()
const wordsOf = (name: string): ReadonlyArray<string> => plain(name).split(/ +/)
const says = (name: string, phrase: string): boolean => ` ${plain(name)} `.includes(` ${phrase} `)

const oneTimeWords: ReadonlySet<string> = new Set(["backpay", "retro", "boni", "bonis", "bonification", "bonifications"])
const oneTimePhrases: ReadonlyArray<string> = [
  "back pay", "prime annuelle", "prime de rendement", "prime au rendement", "prime de performance", "prime de fin d annee",
  "prime de signature", "prime d embauche", "prime exceptionnelle",
  "rappel de salaire", "rappel de paie", "rappel de paye", "rappel de traitement",
  "arrieres de salaire", "arriere de salaire", "arrieres de paie", "arrieres de paye"
]
const namesBonus = (name: string): boolean => plain(name).includes("bonus")
/** RRSP, or REER as a word of its own: "Career" has it inside. */
const namesRRSP = (name: string): boolean => plain(name).includes("rrsp") || wordsOf(name).includes("reer")

/**
 * Pay that isn't expected again: a bonus or back pay by its name, in English or French, or pay taken back. Vacation takes
 * the place of regular pay, and overtime, commission and a shift premium ("prime de quart") come again.
 */
export const isOneTime = (line: PayLine): boolean => {
  if (line.kind !== "earning") return false
  if (line.amount < 0 || namesBonus(line.name)) return true
  const words = wordsOf(line.name), whole = words.join(" ")
  return words.some((w) => oneTimeWords.has(w) || w.startsWith("retroacti"))
    || whole === "prime" || whole === "primes"
    // Being called back to work is paid each time.
    || (!says(line.name, "call back pay") && oneTimePhrases.some((phrase) => says(line.name, phrase)))
}

/** The employer's RRSP contribution: a taxable benefit that's also an RRSP contribution of yours. */
export const isEmployerRRSP = (line: PayLine): boolean => line.kind === "benefit" && namesRRSP(line.name)

/** Counted for EI: pay, the employer's RRSP contribution, and rewards as good as cash. Insurance and allowances aren't. */
export const isInsurable = (line: PayLine): boolean =>
  line.kind === "earning" || (line.kind === "benefit" && (namesRRSP(line.name) || namesBonus(line.name)))

// ── Pays ────────────────────────────────────────────────────────────────────────────────────────────────────────────

type Lines = Pick<Pay, "items">
const totalWhere = ({ items }: Lines, keep: (line: PayLine) => boolean): Cents => Money.sum(items.filter(keep).map((i) => i.amount))

export const totalOf = (pay: Lines, ...kinds: ReadonlyArray<PayLineKind>): Cents => totalWhere(pay, (i) => kinds.includes(i.kind))
export const grossOf = (pay: Lines): Cents => totalOf(pay, "earning")
export const benefitsOf = (pay: Lines): Cents => totalOf(pay, "benefit")
export const deductionsOf = (pay: Lines): Cents => totalWhere(pay, (i) => isDeduction(i.kind))
export const insurableBenefitsOf = (pay: Lines): Cents => totalWhere(pay, (i) => i.kind === "benefit" && isInsurable(i))
export const employerRRSPOf = (pay: Lines): Cents => totalWhere(pay, isEmployerRRSP)
/** What its lines leave to deposit. */
export const netOf = (pay: Lines): Cents => Money.subtract(grossOf(pay), deductionsOf(pay))
/** Gross without what isn't expected again. */
export const regularGross = (pay: Lines): Cents => totalWhere(pay, (i) => i.kind === "earning" && !isOneTime(i))
/** Regular pay, less any taken back: what the RRSP taken off this pay is a share of. */
export const contributionBase = (pay: Lines): Cents => totalWhere(pay, (i) => i.kind === "earning" && (!isOneTime(i) || i.amount < 0))
export const hasOneTimePay = (pay: Lines): boolean => pay.items.some((i) => i.amount !== 0 && isOneTime(i))
/** Has only a bonus or back pay, so it's no payday's: that day's regular pay is still to come. */
export const isOnlyOneTime = (pay: Lines): boolean => grossOf(pay) > 0 && regularGross(pay) === 0
/** From an employer in Quebec, wherever the household is. */
export const hasQPIP = (pay: Lines): boolean => pay.items.some((i) => i.kind === "qpip")
/** The second pay of a month. Premiums often come off only that one. */
export const isMonthEnd = (payDate: Day): boolean => Days.civil(payDate).day > 20
