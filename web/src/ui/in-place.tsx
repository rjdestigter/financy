import type { DateValue } from "@internationalized/date"
import { useRef, useState } from "react"
import { Checkbox, FieldError, Input, Label, Text, TextArea, TextField } from "react-aria-components"
import type { Cents, Day } from "../shared-kernel/index.ts"
import { DayField, fromDateValue, isEmptyDay, readAmount, toDateValue } from "./amount-and-day.tsx"
import { readNumber, showCents, showNumber } from "./field-number.ts"

/* Fields that change what's there at once: when they're left or Enter is pressed. Escape puts back what was there. */

/** What's typed, until it's left. It follows what's there when that changes in another way, such as Undo. */
const useTyped = <T,>(there: string, show: () => T) => {
  const [typed, setTyped] = useState<{ readonly there: string; readonly now: T; readonly problem?: string | undefined }>({ there, now: show() })
  if (typed.there !== there) setTyped({ there, now: show() })
  return {
    ...typed,
    set: (now: T) => setTyped({ there, now }),
    refuse: (problem: string) => setTyped({ ...typed, problem }),
    reset: () => setTyped({ there, now: show() })
  }
}

/** Keeps `save`'s reason beside the field when it's refused. */
type Save<T> = (value: T) => string | undefined

const Quick = ({ className = "input", hidesLabel = false, hint, isLong = false, label, onSave, placeholder, read, shown }: {
  readonly label: string; readonly shown: string
  /** Saves what was typed, or says why not. */
  readonly onSave: Save<string>
  readonly read?: "decimal" | undefined
  readonly className?: string; readonly hidesLabel?: boolean; readonly hint?: string | undefined; readonly isLong?: boolean; readonly placeholder?: string
}) => {
  const typed = useTyped(shown, () => shown)
  const save = () => {
    if (typed.now.trim() === shown.trim()) return typed.now === shown ? undefined : typed.reset()
    const why = onSave(typed.now)
    if (why !== undefined) typed.refuse(why)
  }
  const common = {
    className, placeholder: placeholder ?? "",
    onBlur: save,
    onKeyDown: (e: { readonly key: string; readonly shiftKey: boolean; readonly preventDefault: () => void }) => {
      if (e.key === "Escape") typed.reset()
      if (e.key !== "Enter" || (isLong && e.shiftKey)) return
      e.preventDefault()
      save()
    }
  }
  return (
    <TextField value={typed.now} onChange={typed.set} isInvalid={typed.problem !== undefined} {...(hidesLabel ? { "aria-label": label } : {})}>
      {!hidesLabel && <Label>{label}</Label>}
      {isLong ? <TextArea {...common} rows={2} /> : <Input {...common} {...(read ? { inputMode: read, onFocus: (e) => e.target.select() } : {})} />}
      {hint && <Text slot="description" className="hint">{hint}</Text>}
      <FieldError className="field-error">{typed.problem}</FieldError>
    </TextField>
  )
}

export const TextInPlace = ({ value, ...rest }: Omit<Parameters<typeof Quick>[0], "read" | "shown"> & { readonly value: string }) => <Quick shown={value} {...rest} />

export const AmountInPlace = ({ canBeCredit = false, hidesLabel = false, hint, label, onSave, value }: {
  readonly canBeCredit?: boolean; readonly label: string; readonly value: Cents; readonly onSave: Save<Cents>; readonly hidesLabel?: boolean; readonly hint?: string
}) => (
  <Quick
    label={label} hidesLabel={hidesLabel} hint={hint} className="input amount" read="decimal" shown={showCents(value)}
    onSave={(typed) => {
      const read = readAmount(typed)
      return "problem" in read ? read.problem : read.amount < 0 && !canBeCredit ? "The amount can't be less than zero." : read.amount === value ? undefined : onSave(read.amount)
    }}
  />
)

/** An amount that may not be known: left empty, it isn't zero. */
export const AmountOrNone = ({ hint, label, onSave, placeholder, showsLabel = false, value }: {
  readonly label: string; readonly showsLabel?: boolean; readonly value: Cents | undefined; readonly placeholder: string; readonly hint?: string
  /** Says why not, if it's refused. */
  readonly onSave: (value: Cents | undefined) => string | undefined | void
}) => (
  <Quick
    label={label} hidesLabel={!showsLabel} hint={hint} className="input amount" read="decimal" shown={value === undefined ? "" : showCents(value)} placeholder={placeholder}
    onSave={(typed) => {
      const read = typed.trim() === "" ? undefined : readAmount(typed)
      if (read && "problem" in read) return read.problem
      return onSave(read?.amount) ?? undefined
    }}
  />
)

/** A rate kept as a fraction, typed as a percentage. */
export const PercentInPlace = ({ hint, label, most = 50, onSave, value }: { readonly label: string; readonly value: number; readonly onSave: Save<number>; readonly hint?: string; readonly most?: number }) => (
  <Quick
    label={label} hint={hint} className="input amount" read="decimal" shown={showNumber(value * 100, [2, 3])}
    onSave={(typed) => {
      const rate = readNumber(typed, { thousands: false })
      return rate === undefined ? "Type a percentage, such as 2.5." : Math.abs(rate) > most ? `Type a percentage of ${most} or less.` : rate / 100 === value || showNumber(rate, [2, 3]) === showNumber(value * 100, [2, 3]) ? undefined : onSave(rate / 100)
    }}
  />
)

/** One that may be left to be worked out: empty, it's the figure in grey. */
export const PercentOrNone = ({ hint, label, most = 50, onSave, placeholder, value }: { readonly label: string; readonly most?: number; readonly hint?: string | undefined; readonly value: number | undefined; readonly placeholder: string; readonly onSave: Save<number | undefined> }) => (
  <Quick
    label={label} hint={hint} className="input amount" read="decimal" shown={value === undefined ? "" : showNumber(value * 100, [2, 3])} placeholder={placeholder}
    onSave={(typed) => {
      const rate = typed.trim() === "" ? undefined : readNumber(typed, { thousands: false })
      return typed.trim() !== "" && rate === undefined ? "Type a percentage, such as 2.5." : rate !== undefined && Math.abs(rate) > most ? `Type a percentage of ${most} or less.` : onSave(rate === undefined ? undefined : rate / 100)
    }}
  />
)

export const CountInPlace = ({ label, most, onSave, value }: { readonly label: string; readonly value: number; readonly most: number; readonly onSave: Save<number> }) => (
  <Quick
    label={label} className="input amount" read="decimal" shown={String(value)}
    onSave={(typed) => {
      const n = readNumber(typed)
      return n === undefined || !Number.isInteger(n) || n < 1 || n > most ? `Type a whole number from 1 to ${most}.` : n === value ? undefined : onSave(n)
    }}
  />
)

/** A number with decimals, shown with as many as `decimals` says. One that's shown the same hasn't changed. */
export const NumberInPlace = ({ decimals, hidesLabel = false, label, onSave, value }: {
  readonly label: string; readonly value: number; readonly decimals: number; readonly onSave: Save<number>; readonly hidesLabel?: boolean
}) => (
  <Quick
    label={label} hidesLabel={hidesLabel} className="input amount" read="decimal" shown={showNumber(value, [0, decimals])}
    onSave={(typed) => {
      const n = readNumber(typed)
      return n === undefined ? "Type a number." : showNumber(n, [0, decimals]) === showNumber(value, [0, decimals]) ? undefined : onSave(n)
    }}
  />
)

/** A date is only whole once it's left: 2 is a year too, on the way to 2027. With `onNone` it can be left empty, but not half there. */
export const DayInPlace = ({ label, onNone, onSave, value }: { readonly label: string; readonly value: Day | undefined; readonly onSave: Save<Day>; readonly onNone?: () => void }) => {
  const typed = useTyped<DateValue | null>(String(value), () => (value === undefined ? null : toDateValue(value))), box = useRef<HTMLDivElement>(null)
  const save = () => {
    const { now } = typed
    if (now === null && onNone && isEmptyDay(box.current)) return value === undefined ? undefined : onNone()
    if (now === null || now.year < 1900) return typed.refuse("Fill in the whole date.")
    const day = fromDateValue(now), why = day === value ? undefined : onSave(day)
    if (why !== undefined) typed.refuse(why)
  }
  return (
    <div
      ref={box} onBlur={(e) => !e.currentTarget.contains(e.relatedTarget) && save()}
      // On the way down: the parts of the date keep Enter to themselves.
      onKeyDownCapture={(e) => {
        if (e.key === "Enter") save()
        if (e.key === "Escape") typed.reset()
      }}
    >
      <DayField label={label} value={typed.now} onChange={typed.set} problem={typed.problem} />
    </div>
  )
}

export const Tick = ({ children, isOn, label, onChange }: {
  readonly label: string; readonly isOn: boolean; readonly onChange: (isOn: boolean) => void; readonly children: string
}) => (
  <div className="tick">
    <Checkbox className="checkbox" isSelected={isOn} onChange={onChange}><span className="box" aria-hidden="true" />{label}</Checkbox>
    <p className="hint">{children}</p>
  </div>
)

