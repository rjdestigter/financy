import { type Cents, Money } from "../../shared-kernel/index.ts"
import type { Settles } from "./entry.ts"
import type { RegisterRow } from "./register.ts"
import type { BillSplit } from "./splitting.ts"
import type { TypedLine } from "./typed-in.ts"

/* What becomes of a payment that's here already when its bill comes, or of a deposit when its pay statement does: that charges less than nothing. Money that moved stays as it was: only an estimate is put right. */

/** What a bill charged, and what for. */
export interface Charged {
  readonly amount: Cents
  readonly lines: ReadonlyArray<TypedLine>
}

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

/** Whether a payment has these lines already, whatever their ids. */
const hasLines = (r: RegisterRow, lines: ReadonlyArray<TypedLine>): boolean => {
  const facts = (amount: Cents, category: unknown, line: TypedLine["line"]) => [amount, category ?? null, line.name, line.quantity ?? null, line.unit ?? null, line.billLine ?? null]
  return JSON.stringify(r.parts.map((p) => p.line && facts(Money.negate(p.amount), p.line.followsPayment ? undefined : p.category, p.line)))
    === JSON.stringify(lines.map((l) => facts(l.amount, l.category, l.line)))
}

export const afterBill = ({ amount, lines }: Charged, { found, isEstimate, known }: PaymentOfBill, as: { readonly settles: Settles } & Pick<BillSplit, "category">): AfterBill | undefined => {
  if (known) {
    // A bill in the household's favour isn't what an estimate of money out was for, and the other way around. Credits can leave nothing to pay.
    const isPutRight = isEstimate && (amount === 0 || amount > 0 !== known.amount > 0)
    if (isPutRight && found && amount !== 0) {
      return { kind: "replaced", row: found, estimate: known, split: { row: found.row, ...as, ...(paysInFull(found.amount, amount) && !found.posting.hasOwnLines ? { lines } : {}), replaces: known.row } }
    }
    if (paysInFull(known.amount, amount)) {
      return hasLines(known, lines) ? { kind: "same" } : known.posting.hasOwnLines ? { kind: "kept", row: known, split: undefined } : { kind: "split", row: known, split: { row: known.row, lines } }
    }
    return isPutRight ? { kind: "corrected", row: known, split: { row: known.row, amount, lines } } : { kind: "other", row: known }
  }
  if (!found) return undefined
  if (found.posting.hasOwnLines) return { kind: "kept", row: found, split: { row: found.row, ...as } }
  return paysInFull(found.amount, amount)
    ? { kind: "split", row: found, split: { row: found.row, ...as, lines } }
    : { kind: "matched", row: found, split: { row: found.row, ...as } }
}
