import { type CategoryId, type Cents, type LineId, Money } from "../../shared-kernel/index.ts"
import type { RowPart, Settles } from "./entry.ts"
import type { RegisterRow } from "./register.ts"
import type { BillSplit } from "./splitting.ts"
import type { TypedLine } from "./typed-in.ts"

/* What becomes of a payment that's here already when its bill comes, or of a deposit when its pay statement does: that charges less than nothing. Money that moved stays as it was: only an estimate is put right. */

/** What a bill charged, and what for. */
export interface Charged {
  readonly amount: Cents
  readonly lines: ReadonlyArray<TypedLine>
  /** What the bank keeps for tax on top of it, when it's paid from an account like an RRSP. Undefined where none is kept. */
  readonly tax?: KeptForTax | undefined
}

/** Tax a bank kept from a withdrawal: more left the account than the bill was paid with. */
export interface KeptForTax {
  readonly amount: Cents
  readonly category: CategoryId | undefined
  /** The line that says so. */
  readonly line: LineId
}

const taxLine = "Tax withheld"
/** The part of a payment that a bank kept for tax: a line of its own, so it stays what it is when someone changes the others. */
export const partKept = ({ amount, category, line }: KeptForTax): RowPart =>
  ({ amount: Money.negate(amount), ...(category === undefined ? {} : { category }), line: { id: line, name: taxLine, workedOut: true } })

export interface PaymentOfBill {
  /** The payment known as this bill's. */
  readonly known: RegisterRow | undefined
  /** Nobody said what it was: the app wrote it down on the day, from what was expected. */
  readonly isEstimate: boolean
  /** A row of a statement that is it too, going by what the bill comes to. */
  readonly found: RegisterRow | undefined
}

export type AfterBill =
  /** It says what the bill does. */
  | { readonly kind: "same" }
  /** Someone wrote its lines, and they stay. It's known now, if it wasn't. */
  | { readonly kind: "kept"; readonly row: RegisterRow; readonly split: BillSplit | undefined }
  /** Another amount was paid. */
  | { readonly kind: "other"; readonly row: RegisterRow }
  /** It takes the bill's lines, now it's known or already was. */
  | { readonly kind: "split"; readonly row: RegisterRow; readonly split: BillSplit }
  /** It's known now, and stays whole. */
  | { readonly kind: "matched"; readonly row: RegisterRow; readonly split: BillSplit }
  | { readonly kind: "corrected"; readonly row: RegisterRow; readonly split: BillSplit }
  /** The estimate goes, since the payment itself came from the bank. It takes the lines when it paid just what the bill charged. */
  | { readonly kind: "replaced"; readonly row: RegisterRow; readonly estimate: RegisterRow; readonly split: BillSplit }

/** Whether it paid just what the bill charged. Only then were its lines what the money went to. */
export const paysInFull = (paid: Cents, charged: Cents): boolean => Money.negate(paid) === charged

/** The tax kept from a payment that the app wrote down: its last part. In older files that isn't a line yet, and all the bill's parts are. */
const keptFrom = ({ parts }: RegisterRow, tax: KeptForTax | undefined): KeptForTax | undefined => {
  const last = parts.at(-1)
  if (!tax || !last || parts.length < 2 || !(last.line ? last.line.name === taxLine : last.category === tax.category)) return undefined
  return { amount: Money.negate(last.amount), category: last.category, line: last.line?.id ?? tax.line }
}

/** Whether what was paid has these lines already, whatever their ids. */
const hasLines = (paidFor: RegisterRow["parts"], lines: ReadonlyArray<TypedLine>): boolean => {
  const facts = (amount: Cents, category: unknown, line: TypedLine["line"]) => [amount, category ?? null, line.name, line.quantity ?? null, line.unit ?? null, line.billLine ?? null]
  return JSON.stringify(paidFor.map((p) => p.line && facts(Money.negate(p.amount), p.line.followsPayment ? undefined : p.category, p.line)))
    === JSON.stringify(lines.map((l) => facts(l.amount, l.category, l.line)))
}

export const afterBill = ({ amount, lines, tax }: Charged, { found, isEstimate, known }: PaymentOfBill, as: { readonly settles: Settles } & Pick<BillSplit, "category">): AfterBill | undefined => {
  if (known) {
    // A bill in the household's favour isn't what an estimate of money out was for, and the other way around. Credits can leave nothing to pay.
    const isPutRight = isEstimate && (amount === 0 || known.amount === 0 || amount > 0 !== known.amount > 0)
    if (isPutRight && found && amount !== 0) {
      return { kind: "replaced", row: found, estimate: known, split: { row: found.row, ...as, ...(paysInFull(found.amount, amount) && !found.posting.hasOwnLines ? { lines } : {}), replaces: known.row } }
    }
    const kept = keptFrom(known, tax), paid = Money.add(known.amount, kept?.amount ?? Money.zero)
    if (paysInFull(paid, amount)) {
      return hasLines(kept ? known.parts.slice(0, -1) : known.parts, lines) ? { kind: "same" } : known.posting.hasOwnLines ? { kind: "kept", row: known, split: undefined } : { kind: "split", row: known, split: { row: known.row, lines, ...(kept ? { amount, tax: kept, hadTax: true } : {}) } }
    }
    return isPutRight ? { kind: "corrected", row: known, split: { row: known.row, amount, lines, ...(tax ? { tax, hadTax: kept !== undefined } : {}) } } : { kind: "other", row: known }
  }
  if (!found) return undefined
  if (found.posting.hasOwnLines) return { kind: "kept", row: found, split: { row: found.row, ...as } }
  return paysInFull(found.amount, amount)
    ? { kind: "split", row: found, split: { row: found.row, ...as, lines } }
    : { kind: "matched", row: found, split: { row: found.row, ...as } }
}
