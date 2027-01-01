import { useId, useRef } from "react"
import { Button, FieldError, Input, TextField } from "react-aria-components"
import type { Household } from "../contexts/household/index.ts"
import { categoryPath, leftOver, lineCalled, type TypedLine } from "../contexts/ledger/index.ts"
import { type CategoryId, type Cents, type LineId, Money } from "../shared-kernel/index.ts"
import { readAmount } from "./amount-and-day.tsx"
import { categoryOptions, nowhere } from "./category-options.ts"
import { readCents, readNumber, readOpened, showCents, showNumber } from "./field-number.ts"
import { Close } from "./icons.tsx"
import { Picker } from "./picker.tsx"
import { useServices } from "./services.ts"

/* What a payment is split into: the items on a receipt or the charges on a bill, each with its own category. */

/** A line as it's typed. */
export interface LineDraft {
  readonly id: LineId
  readonly name: string
  readonly category: CategoryId | undefined
  readonly quantity: string
  readonly unit: string
  readonly amount: string
  /** What it was when the sheet opened. */
  readonly was?: TypedLine
}

const decimals = [0, 3] as const
export const draftOf = (was: TypedLine): LineDraft => {
  const { amount, category, line } = was
  return {
    id: line.id, name: line.name, category, unit: line.unit ?? "", amount: showCents(amount), was,
    quantity: line.quantity === undefined ? "" : showNumber(line.quantity, decimals)
  }
}
export const emptyLine = (id: LineId): LineDraft => ({ id, name: "", category: undefined, quantity: "", unit: "", amount: "" })

export interface LineProblem {
  readonly field: `${"amount" | "quantity"}:${LineId}`
  readonly message: string
}

/** Nothing typed since the sheet opened: what's kept is what was there, not what the fields make of it. */
const isAsItWas = (l: LineDraft): boolean => {
  if (!l.was) return false
  const then = draftOf(l.was)
  return l.name === then.name && l.category === then.category && l.quantity === then.quantity && l.unit === then.unit && l.amount === then.amount
}

const readLine = ({ amount, category, id, name, quantity, unit, was }: LineDraft): TypedLine | LineProblem => {
  const read = readAmount(amount), had = was?.line.quantity
  if ("problem" in read) return { field: `amount:${id}`, message: read.problem }
  const many = quantity.trim() === "" ? undefined : had === undefined ? readNumber(quantity) : readOpened(quantity, had, decimals)
  if (quantity.trim() !== "" && !Number.isFinite(many)) return { field: `quantity:${id}`, message: "Type a number." }
  const { quantity: _, unit: __, ...line } = was?.line ?? { id, name: "" }
  return {
    amount: read.amount, category,
    line: { ...lineCalled(line, name), ...(many === undefined ? {} : { quantity: many }), ...(unit.trim() === "" ? {} : { unit: unit.trim() }) }
  }
}

/** Nothing says what it is or how much. What's typed as its quantity or unit is never dropped without a word. */
export const isBlank = ({ amount, name, quantity, unit }: LineDraft): boolean => (name + quantity + unit).trim() === "" && (amount.trim() === "" || readCents(amount) === 0)

/** What was typed, without the blank lines, or what's wrong with the first one that can't be read. */
export const readLines = (drafts: ReadonlyArray<LineDraft>): { readonly lines: ReadonlyArray<TypedLine> | undefined } | LineProblem => {
  const read = drafts.filter((l) => isAsItWas(l) || !isBlank(l)).map((l) => (l.was && isAsItWas(l) ? l.was : readLine(l))), wrong = read.find((l) => "field" in l)
  if (wrong) return wrong
  const lines = read.filter((l) => "line" in l)
  return { lines: lines.length > 0 ? lines : undefined }
}

export const Typed = ({ className = "input", label, onChange, placeholder, problem, value, ...more }: {
  readonly label: string; readonly value: string; readonly placeholder: string; readonly onChange: (typed: string) => void
  readonly className?: string; readonly problem?: string | undefined; readonly inputMode?: "decimal"; readonly autoFocus?: boolean
}) => (
  <TextField aria-label={label} value={value} onChange={onChange} isInvalid={problem !== undefined}>
    <Input className={className} placeholder={placeholder} {...more} {...(more.inputMode ? { onFocus: (e) => e.target.select() } : {})} />
    <FieldError className="field-error">{problem}</FieldError>
  </TextField>
)

export const SplitEditor = ({ category, household, lines, onChange, over, problem, total }: {
  readonly household: Household; readonly lines: ReadonlyArray<LineDraft>; readonly onChange: (lines: ReadonlyArray<LineDraft>) => void
  /** Of the whole payment, once it can be read. */
  readonly total: Cents | undefined
  /** The payment's own. */
  readonly category: CategoryId | undefined
  readonly problem?: { readonly field: string; readonly message: string } | undefined
  /** Said when the lines come to more than the payment. */
  readonly over: string | undefined
}) => {
  const { fresh } = useServices(), id = useId(), add = useRef<HTMLButtonElement>(null)
  // The one just added gets the keyboard.
  const added = useRef<LineId>(undefined)
  const another = () => {
    const line = emptyLine(fresh().id() as LineId)
    added.current ??= line.id
    return line
  }
  const append = (more: () => ReadonlyArray<LineDraft>) => {
    added.current = undefined
    onChange([...lines, ...more()])
  }
  // A line that waits for its amount can take the rest.
  const read = total === undefined ? undefined : readLines(lines.filter((l) => l.amount.trim() !== ""))
  const rest = read && total !== undefined && "lines" in read ? leftOver({ amount: total, lines: read.lines }) : undefined
  const home = category === undefined ? "without a category" : `under ${categoryPath(household.ledger.categories)(category)}`
  const isWhole = lines.length === 0
  return (
    <div className="split" role="group" aria-labelledby={id}>
      <h3 id={id}>Lines</h3>
      {isWhole
        ? <p className="hint">Break it into parts, like the items on a receipt or the charges on a bill, each with its own category.</p>
        : <div className="split-line heads" aria-hidden="true"><span>Description</span><span>Category</span><span>Quantity</span><span /><span>Amount</span></div>}
      {lines.map((l, i) => {
        const set = (some: Partial<LineDraft>) => onChange(lines.with(i, { ...l, ...some })), of = `of line ${i + 1}`
        const at = (field: string) => (problem?.field === `${field}:${l.id}` ? problem.message : undefined)
        return (
          <div key={l.id} className="split-line" role="group" aria-label={`Line ${i + 1}`}>
            <Typed label={`Description ${of}`} placeholder="e.g. Milk 2% 4L" value={l.name} onChange={(name) => set({ name })} autoFocus={added.current === l.id} />
            <Picker
              label={`Category ${of}`} hidesLabel searches options={categoryOptions(household, l.was?.category, "As above")} value={l.category ?? nowhere}
              onPick={(to) => set({ category: to === nowhere ? undefined : to as CategoryId })}
            />
            <Typed label={`Quantity ${of}`} placeholder="Qty" inputMode="decimal" value={l.quantity} onChange={(quantity) => set({ quantity })} problem={at("quantity")} />
            <Typed label={`Unit ${of}`} placeholder="Unit" value={l.unit} onChange={(unit) => set({ unit })} />
            <Typed label={`Amount ${of}`} className="input amount" placeholder="0.00" inputMode="decimal" value={l.amount} onChange={(amount) => set({ amount })} problem={at("amount")} />
            <Button
              className="button icon plain" aria-label={`Remove line ${i + 1}`}
              onPress={() => {
                // Before it goes, since the sheet would send the keyboard back to its top.
                add.current?.focus()
                onChange(lines.toSpliced(i, 1))
              }}
            >
              <Close />
            </Button>
          </div>
        )
      })}
      <div className="split-more">
        <Button ref={add} className="link" onPress={() => append(() => (isWhole ? [another(), another()] : [another()]))}>{isWhole ? "Split into lines" : "Add a line"}</Button>
        {!isWhole && rest !== undefined && rest > 0 && (
          <Button
            className="link"
            onPress={() => {
              add.current?.focus()
              const at = lines.findIndex((l) => l.amount.trim() === "" || (isBlank(l) && !isAsItWas(l))), amount = showCents(rest)
              if (at < 0) append(() => [{ ...another(), amount }])
              else onChange(lines.with(at, { ...lines[at]!, amount }))
            }}
          >
            Add the rest as a line
          </Button>
        )}
      </div>
      <p className={over === undefined ? "hint" : "hint warn"} role="status">
        {over ?? (isWhole || rest === undefined || total === undefined ? ""
          : rest === 0 ? `The lines add up to the full ${Money.formatMoney(total)}. Lines set to As above are filed ${home}.`
          : `The lines add up to ${Money.formatMoney(Money.subtract(total, rest))} of ${Money.formatMoney(total)}. The other ${Money.formatMoney(rest)} is filed ${home}.`)}
      </p>
    </div>
  )
}
