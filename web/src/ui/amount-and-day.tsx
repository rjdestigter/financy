import { CalendarDate, type DateValue } from "@internationalized/date"
import type { ReactNode } from "react"
import {
  Button, DateField, DateInput, DateSegment, Dialog, FieldError, Form, Heading, Input, Label, Modal, Text, TextField
} from "react-aria-components"
import { Days, Money, type Cents } from "../shared-kernel/index.ts"
import { readNumber, showCents } from "./field-number.ts"

/* The fields and the frame the small sheets share. */

export const toDateValue = (d: Days.Day): DateValue => {
  const { day, month, year } = Days.civil(d)
  return new CalendarDate(year, month, day)
}
export const fromDateValue = (d: DateValue): Days.Day => Days.day(d.year, d.month, d.day)

/** Whether nothing of a date in here is filled in. One that's half typed has no value either, but isn't empty. */
export const isEmptyDay = (box: Element | null): boolean => [...(box?.querySelectorAll("[role=spinbutton]") ?? [])].every((part) => part.hasAttribute("data-placeholder"))

/** The amount typed, or why it isn't one. */
export const readAmount = (typed: string): { readonly amount: Cents } | { readonly problem: string } => {
  const dollars = readNumber(typed)
  if (dollars === undefined) return { problem: `Type an amount, such as ${showCents(125_000)}.` }
  const amount = Money.centsFromDollars(dollars)
  return amount === undefined ? { problem: "That's more than Financy can keep: a billion dollars at most." } : { amount }
}

export const AmountField = ({ autoFocus = true, hidesLabel = false, hint, label, onChange, problem, value }: {
  readonly autoFocus?: boolean; readonly hidesLabel?: boolean
  readonly label: string; readonly value: string; readonly onChange: (typed: string) => void
  readonly problem?: string | undefined; readonly hint?: string | undefined
}) => (
  <TextField value={value} onChange={onChange} isInvalid={problem !== undefined} autoFocus={autoFocus} {...(hidesLabel ? { "aria-label": label } : {})}>
    {!hidesLabel && <Label>{label}</Label>}
    <Input className="input amount" inputMode="decimal" placeholder="0.00" onFocus={(e) => e.target.select()} />
    {hint && <Text slot="description" className="hint">{hint}</Text>}
    <FieldError className="field-error">{problem}</FieldError>
  </TextField>
)

export const DayField = ({ autoFocus = false, label, max, min, onChange, problem, value }: {
  readonly label: string; readonly value: DateValue | null; readonly onChange: (day: DateValue | null) => void
  readonly min?: Days.Day; readonly max?: Days.Day; readonly problem?: string | undefined; readonly autoFocus?: boolean
}) => (
  <DateField
    value={value} onChange={onChange} isInvalid={problem !== undefined} autoFocus={autoFocus}
    {...(min === undefined ? {} : { minValue: toDateValue(min) })} {...(max === undefined ? {} : { maxValue: toDateValue(max) })}
  >
    <Label>{label}</Label>
    <DateInput className="input">{(segment) => <DateSegment segment={segment} />}</DateInput>
    <FieldError className="field-error">{problem}</FieldError>
  </DateField>
)

export const Sheet = ({ action, aside, canSave = true, children, isWide = false, isWider = false, onClose, onSave, subtitle, title }: {
  readonly title: string; readonly subtitle?: string; readonly action: string; readonly children: ReactNode
  readonly onSave: () => void; readonly onClose: () => void
  /** What else can be done, away from the buttons. */
  readonly aside?: ReactNode; readonly isWide?: boolean; readonly isWider?: boolean; readonly canSave?: boolean
}) => (
  <Modal className={isWider ? "sheet wider" : isWide ? "sheet wide" : "sheet"} isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
    <Dialog>
      <Form onSubmit={(e) => { e.preventDefault(); onSave() }} validationBehavior="aria">
        <Heading slot="title">{title}</Heading>
        {subtitle && <p className="subtitle">{subtitle}</p>}
        {children}
        <div className="buttons">
          {aside && <span className="aside">{aside}</span>}
          <Button className="button" onPress={onClose}>Cancel</Button>
          <Button className="button prominent" type="submit" isDisabled={!canSave}>{action}</Button>
        </div>
      </Form>
    </Dialog>
  </Modal>
)
