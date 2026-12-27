import type { DateValue } from "@internationalized/date"
import { Result } from "effect"
import { useRef, useState } from "react"
import { Button, FieldError, Input, Label, TextField } from "react-aria-components"
import { billToFill, isReadBy, saveBill } from "../application/bills/changing.ts"
import type { BillerHere } from "../application/bills/history.ts"
import type { Bill, BillLine } from "../contexts/billing/index.ts"
import type { Household } from "../contexts/household/index.ts"
import type { TypedLine } from "../contexts/ledger/index.ts"
import { type CatalogueItemId, type Day, Days, type LineId, Money, type PartId } from "../shared-kernel/index.ts"
import { DayField, fromDateValue, isEmptyDay, Sheet, toDateValue } from "./amount-and-day.tsx"
import { readNumber, readOpened, showNumber } from "./field-number.ts"
import { Close } from "./icons.tsx"
import { MoneyText } from "./money.tsx"
import { Problem } from "./problem.tsx"
import { type Session, useServices } from "./services.ts"
import { draftOf, emptyLine, isBlank, type LineDraft, readLines, Typed } from "./split-editor.tsx"

/* A bill typed in from paper, or changed. A new one starts as what it's likely to say. */

const asTyped = ({ amount, billLineID, categoryID, id, itemID, name, quantity, unit }: BillLine): TypedLine => ({
  amount, category: categoryID,
  line: {
    id, name, ...(quantity === undefined ? {} : { quantity }), ...(unit === undefined ? {} : { unit }), ...(billLineID === undefined ? {} : { billLine: billLineID }),
    ...(itemID === undefined ? {} : { item: itemID as string as CatalogueItemId })
  }
})
const asBilled = ({ amount, category, line: { billLine, id, item, name, quantity, unit } }: TypedLine): BillLine => ({
  id, name, amount, ...(category === undefined ? {} : { categoryID: category }), ...(quantity === undefined ? {} : { quantity }), ...(unit === undefined ? {} : { unit }),
  ...(billLine === undefined ? {} : { billLineID: billLine }), ...(item === undefined ? {} : { itemID: item as string as PartId })
})

const decimals = [0, 3] as const
type Period = Readonly<Record<"from" | "to", DateValue | null>>
const shown = (day: Day | undefined): DateValue | null => (day === undefined ? null : toDateValue(day))
const dayIn = (d: DateValue | null): Day | undefined => (d === null || d.year < 1900 ? undefined : fromDateValue(d))

export const BillSheet = ({ bill, household, of, onClose, session, today }: {
  /** The one to change. Without it, a new one. */
  readonly bill: Bill | undefined
  readonly household: Household; readonly of: BillerHere; readonly session: Session; readonly today: Day; readonly onClose: () => void
}) => {
  const { fresh } = useServices(), [start] = useState(() => bill ?? billToFill(household, of, today, fresh())), { item, biller: { template } } = of
  const [date, setDate] = useState<DateValue | null>(() => toDateValue(start.date)), [period, setPeriod] = useState<Period>(() => ({ from: shown(start.from), to: shown(start.to) }))
  const [readings, setReadings] = useState<ReadonlyMap<PartId, string>>(() => new Map(start.readings.map((r) => [r.meterID, showNumber(r.amount, decimals)])))
  const [lines, setLines] = useState<ReadonlyArray<LineDraft>>(() => start.lines.map((l) => draftOf(asTyped(l)))), [note, setNote] = useState(start.note)
  const [problem, setProblem] = useState<{ readonly field: string; readonly message: string }>(), add = useRef<HTMLButtonElement>(null), added = useRef<LineId>(undefined)
  const fromBox = useRef<HTMLDivElement>(null), toBox = useRef<HTMLDivElement>(null)
  const at = (field: string) => (problem?.field === field ? problem.message : undefined), read = readLines(lines), total = "lines" in read ? Money.sum((read.lines ?? []).map((l) => l.amount)) : undefined

  /** What a meter read is what the lines that charge by it are for, until they say something else. */
  const readMeter = (meter: PartId, typed: string) => {
    const was = readings.get(meter) ?? ""
    setReadings(new Map([...readings, [meter, typed]]))
    setLines(lines.map((l) => (isReadBy(of, l.was?.line.billLine, meter) && l.quantity === was ? { ...l, quantity: typed } : l)))
  }
  const save = () => {
    const day = dayIn(date), wrong = (field: string, message: string) => setProblem({ field, message })
    if (day === undefined) return wrong("date", "Fill in the whole date.")
    const from = dayIn(period.from), to = dayIn(period.to)
    if (from === undefined && !isEmptyDay(fromBox.current)) return wrong("from", "Fill in the whole date, or none of it.")
    if (to === undefined && !isEmptyDay(toBox.current)) return wrong("to", "Fill in the whole date, or none of it.")
    if ("field" in read) return setProblem(read)
    const used = template.meters.flatMap((m): ReadonlyArray<{ readonly meterID: PartId; readonly amount: number | undefined }> => {
      const typed = readings.get(m.id) ?? "", had = start.readings.find((r) => r.meterID === m.id)?.amount
      return typed.trim() === "" ? [] : [{ meterID: m.id, amount: had === undefined ? readNumber(typed) : readOpened(typed, had, decimals) }]
    })
    const unread = used.find((r) => r.amount === undefined || r.amount < 0)
    if (unread) return wrong(unread.meterID, unread.amount === undefined ? "Type a number." : "Use can't be less than zero.")
    const { from: _, to: __, ...rest } = start
    const kept = start.readings.filter((r) => !template.meters.some((m) => m.id === r.meterID))
    const dealt = saveBill(household, of, {
      ...rest, date: day, ...(from === undefined ? {} : { from }), ...(to === undefined ? {} : { to }), note: note.trim(),
      readings: [...kept, ...used.map((r) => ({ meterID: r.meterID, amount: r.amount! }))], lines: (read.lines ?? []).map(asBilled)
    }, today, fresh())
    if (Result.isFailure(dealt)) return wrong("all", dealt.failure.message)
    session.send({ type: "change", ...dealt.success })
    onClose()
  }
  return (
    <Sheet
      title={bill ? `Edit the ${Days.mediumDate(bill.date)} bill` : `Add ${/^[aeiou]/i.test(item.name) ? "an" : "a"} ${item.name} bill`} isWider action={bill ? "Save" : "Add bill"} canSave={lines.some((l) => !isBlank(l))} onClose={onClose} onSave={save}
      subtitle={bill ? "Changes update the forecast and the estimate." : "The lines start as the estimate. Type in what the bill says; the forecast and the estimate update from it."}
    >
      <div className="fields bill-fields">
        <DayField label="Statement date" value={date} onChange={setDate} problem={at("date")} autoFocus />
        <div ref={fromBox}><DayField label="Covers from" value={period.from} onChange={(from) => setPeriod({ ...period, from })} problem={at("from")} /></div>
        <div ref={toBox}><DayField label="To" value={period.to} onChange={(to) => setPeriod({ ...period, to })} problem={at("to")} /></div>
        {template.meters.map((m) => (
          <TextField key={m.id} value={readings.get(m.id) ?? ""} onChange={(typed) => readMeter(m.id, typed)} isInvalid={at(m.id) !== undefined}>
            <Label>{m.name} used ({m.unit})</Label>
            <Input className="input amount" inputMode="decimal" onFocus={(e) => e.target.select()} />
            <FieldError className="field-error">{at(m.id)}</FieldError>
          </TextField>
        ))}
      </div>
      <div className="split bill-lines" role="group" aria-label="Lines">
        <div className="bill-line heads" aria-hidden="true"><span>Line</span><span>Qty</span><span /><span>Amount</span></div>
        {lines.map((l, i) => {
          const set = (some: Partial<LineDraft>) => setLines(lines.with(i, { ...l, ...some })), name = `line ${i + 1}`
          return (
            <div key={l.id} className="bill-line" role="group" aria-label={`Line ${i + 1}`}>
              <Typed label={`Name of ${name}`} placeholder="Line" value={l.name} onChange={(name) => set({ name })} autoFocus={added.current === l.id} />
              <Typed label={`Quantity of ${name}`} className="input amount" placeholder="Qty" inputMode="decimal" value={l.quantity} onChange={(quantity) => set({ quantity })} problem={at(`quantity:${l.id}`)} />
              <Typed label={`Unit of ${name}`} placeholder="Unit" value={l.unit} onChange={(unit) => set({ unit })} />
              <Typed label={`Amount of ${name}`} className="input amount" placeholder="0.00" inputMode="decimal" value={l.amount} onChange={(amount) => set({ amount })} problem={at(`amount:${l.id}`)} />
              <Button
                className="button icon plain" aria-label={`Remove line ${i + 1}`} onPress={() => {
                  // Before it goes, since the sheet would send the keyboard back to its top.
                  add.current?.focus()
                  setLines(lines.toSpliced(i, 1))
                }}
              >
                <Close />
              </Button>
            </div>
          )
        })}
        <div className="bill-total">
          <Button
            ref={add} className="link" onPress={() => {
              const line = emptyLine(fresh().id() as LineId)
              added.current = line.id
              setLines([...lines, line])
            }}
          >
            Add a line
          </Button>
          <span role="status">Total {total === undefined ? "—" : <MoneyText cents={total} />}</span>
        </div>
      </div>
      <TextField value={note} onChange={setNote}><Label>Note</Label><Input className="input" placeholder="Optional" /></TextField>
      {at("all") !== undefined && <Problem text={at("all")!} />}
    </Sheet>
  )
}
