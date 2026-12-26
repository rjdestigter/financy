import { Button } from "react-aria-components"
import type { ComingDate } from "../application/scheduled.ts"
import {
  isOneTime, monthDayLabel, type MonthDay, onceOn, placedOn, type Recurrence, repeatingFrom, type Schedule
} from "../contexts/scheduling/index.ts"
import { type Day, Days, Money } from "../shared-kernel/index.ts"
import { CountInPlace, DayInPlace } from "./in-place.tsx"
import { Close } from "./icons.tsx"
import { Picker } from "./picker.tsx"

/* When something is due: how it repeats, from when, until when, and what a weekend does to it. */

type Repeats = "once" | "weekly" | "biweekly" | "everyWeeks" | "monthly" | "twiceMonthly" | "everyMonths" | "yearly" | "dates"
const repeats: ReadonlyArray<{ readonly id: Repeats; readonly name: string }> = [
  { id: "once", name: "Once" }, { id: "weekly", name: "Every week" }, { id: "biweekly", name: "Every 2 weeks" }, { id: "monthly", name: "Monthly" },
  { id: "twiceMonthly", name: "Twice a month" }, { id: "everyMonths", name: "Every few months" }, { id: "yearly", name: "Yearly" }, { id: "dates", name: "On specific dates" }
]
const repeatsOf = (r: Recurrence): Repeats => (r.kind !== "weekly" ? r.kind : r.weeks === 1 ? "weekly" : r.weeks === 2 ? "biweekly" : "everyWeeks")
/** The ways to pick from. Three weeks or more apart is only there while it's what an item has. */
const waysFor = (r: Recurrence): typeof repeats =>
  (r.kind === "weekly" && r.weeks > 2 ? repeats.toSpliced(3, 0, { id: "everyWeeks", name: `Every ${r.weeks} weeks` }) : repeats)

const on = (day: number): MonthDay => ({ kind: "day", day })
/** The way to repeat, from a date it happened on. */
const from: { readonly [K in Exclude<Repeats, "once" | "everyWeeks">]: (day: Day) => Recurrence } = {
  weekly: (anchor) => ({ kind: "weekly", weeks: 1, anchor }),
  biweekly: (anchor) => ({ kind: "weekly", weeks: 2, anchor }),
  monthly: (day) => ({ kind: "monthly", on: on(Days.civil(day).day) }),
  twiceMonthly: () => ({ kind: "twiceMonthly", first: on(15), second: { kind: "lastBusinessDay" } }),
  everyMonths: (anchor) => ({ kind: "everyMonths", months: 3, anchor }),
  yearly: (day) => ({ kind: "yearly", month: Days.civil(day).month, on: on(Days.civil(day).day) }),
  dates: (day) => ({ kind: "dates", on: [day] })
}

const monthDays: ReadonlyArray<MonthDay> = [...Array.from({ length: 31 }, (_, i) => on(i + 1)), { kind: "last" }, { kind: "lastBusinessDay" }]
const keyOf = (d: MonthDay): string => (d.kind === "day" ? String(d.day) : d.kind)
const capital = (s: string): string => s.charAt(0).toUpperCase() + s.slice(1)
const monthDayOptions = monthDays.map((d) => ({ id: keyOf(d), name: capital(monthDayLabel(d)) }))
export const monthOptions = Array.from({ length: 12 }, (_, i) => ({ id: String(i + 1), name: Days.monthName(Days.day(2000, i + 1, 1)) }))

const MonthDayPicker = ({ label, onPick, value }: { readonly label: string; readonly value: MonthDay; readonly onPick: (d: MonthDay) => void }) => (
  <Picker label={label} options={monthDayOptions} value={keyOf(value)} onPick={(id) => onPick(monthDays.find((d) => keyOf(d) === id)!)} />
)

/** The fields only this way of repeating has. */
const Repeating = ({ onSave, recurrence: r }: { readonly recurrence: Recurrence; readonly onSave: (r: Recurrence) => string | undefined }) => {
  switch (r.kind) {
    case "monthly": return <MonthDayPicker label="On the" value={r.on} onPick={(d) => onSave({ ...r, on: d })} />
    case "twiceMonthly":
      return (
        <>
          <MonthDayPicker label="First payment" value={r.first} onPick={(first) => onSave({ ...r, first })} />
          <MonthDayPicker label="Second payment" value={r.second} onPick={(second) => onSave({ ...r, second })} />
        </>
      )
    case "weekly": return <DayInPlace label="Counting from" value={r.anchor} onSave={(anchor) => onSave({ ...r, anchor })} />
    case "yearly":
      return (
        <>
          <Picker label="Month" options={monthOptions} value={String(r.month)} onPick={(m) => onSave({ ...r, month: Number(m) })} />
          <MonthDayPicker label="Day" value={r.on} onPick={(d) => onSave({ ...r, on: d })} />
        </>
      )
    case "everyMonths":
      return (
        <>
          {/* Only what divides a year, so it's paid a whole number of times in one. */}
          <Picker label="Every" options={[2, 3, 4, 6].map((n) => ({ id: String(n), name: `${n} months` }))} value={String(r.months)} onPick={(n) => onSave({ ...r, months: Number(n) })} />
          <DayInPlace label="Counting from" value={r.anchor} onSave={(anchor) => onSave({ ...r, anchor })} />
        </>
      )
    default: return null
  }
}

const shifts = [
  { id: "keep", name: "Keep the date" }, { id: "before", name: "Move to the business day before" }, { id: "after", name: "Move to the business day after" }
] as const
const holidays = [{ id: "bank", name: "Bank holidays" }, { id: "payroll", name: "Payroll holidays" }] as const
const endings = [{ id: "never", name: "Never" }, { id: "on", name: "On a date" }, { id: "after", name: "After a number of times" }] as const

export const ScheduleEditor = ({ dates, onSave, schedule }: {
  readonly schedule: Schedule; readonly dates: ReadonlyArray<ComingDate>; readonly onSave: (s: Schedule) => string | undefined
}) => {
  const { calendar, end, recurrence, shift, start } = schedule
  const set = (some: Partial<Schedule>) => onSave({ ...schedule, ...some })
  return (
    <>
      <div className="fields">
        <Picker
          label="Repeats" options={waysFor(recurrence)} value={repeatsOf(recurrence)}
          onPick={(way) => way !== repeatsOf(recurrence) && way !== "everyWeeks" && onSave(way === "once" ? onceOn(schedule, placedOn(schedule)) : repeatingFrom(schedule, from[way]))}
        />
        {recurrence.kind === "once" && <DayInPlace label="Date" value={recurrence.on} onSave={(day) => onSave(onceOn(schedule, day))} />}
        <Repeating recurrence={recurrence} onSave={(r) => set({ recurrence: r })} />
        {!isOneTime(schedule) && (
          <>
            <Picker label="On a weekend or holiday" options={shifts} value={shift} onPick={(to) => set({ shift: to })} />
            {shift !== "keep" && <Picker label="Which holidays" options={holidays} value={calendar} onPick={(to) => set({ calendar: to })} />}
            <DayInPlace label="Starts" value={start} onSave={(day) => set({ start: day })} />
            <Picker
              label="Ends" options={endings} value={end.kind}
              onPick={(kind) => kind !== end.kind && set({
                end: kind === "never" ? { kind } : kind === "on" ? { kind, day: Days.addMonths(start, 12) } : { kind, count: 12 }
              })}
            />
            {end.kind === "on" && <DayInPlace label="Last day" value={end.day} onSave={(day) => set({ end: { kind: "on", day } })} />}
            {end.kind === "after" && <CountInPlace label="How many times" value={end.count} most={600} onSave={(count) => set({ end: { kind: "after", count } })} />}
          </>
        )}
      </div>
      {recurrence.kind === "dates" && (
        <div className="lines" role="group" aria-label="Dates">
          {recurrence.on.map((day, i) => (
            <div key={i} className="line">
              <DayInPlace label={`Date ${i + 1}`} value={day} onSave={(to) => set({ recurrence: { kind: "dates", on: recurrence.on.with(i, to) } })} />
              <Button
                className="button icon plain" aria-label={`Remove date ${i + 1}`} isDisabled={recurrence.on.length === 1}
                onPress={() => set({ recurrence: { kind: "dates", on: recurrence.on.toSpliced(i, 1) } })}
              >
                <Close />
              </Button>
            </div>
          ))}
          <Button className="link" onPress={() => set({ recurrence: { kind: "dates", on: [...recurrence.on, Days.addMonths(recurrence.on.at(-1) ?? start, 1)] } })}>Add a date</Button>
        </div>
      )}
      {!isOneTime(schedule) && <NextDates dates={dates} />}
    </>
  )
}

const NextDates = ({ dates }: { readonly dates: ReadonlyArray<ComingDate> }) => (
  <div className="next-dates">
    <h3>Next dates</h3>
    {dates.length === 0 ? <p className="none">None coming up.</p> : (
      <ul>
        {dates.map((o) => (
          <li key={`${o.nominal}|${o.turn}`} className={o.movedReason ? "chip accent" : "chip"} title={o.movedReason}>
            <strong>{Days.shortDate(o.actual)}</strong> {Money.formatMoney(o.amount, { decimals: false })}
          </li>
        ))}
      </ul>
    )}
    {dates.filter((o) => o.movedReason).slice(0, 2).map((o) => <p key={o.nominal} className="hint">{Days.shortDate(o.actual)}: {o.movedReason?.replace(/^M/, "m")}.</p>)}
  </div>
)
