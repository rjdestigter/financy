import type { DateValue } from "@internationalized/date"
import { useState } from "react"
import { Button, Form } from "react-aria-components"
import { forgetRaise, moreThan, newRaise, raiseRows, raisesHint, recordRaise, removeRaise, replacedWords } from "../application/pay/job-changes.ts"
import { money } from "../application/pay/figures.ts"
import type { Household } from "../contexts/household/index.ts"
import { grossOn, type Job, type JobAt, type SalaryStep, salaryKnownOn } from "../contexts/payroll/index.ts"
import { type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { AmountField, DayField, fromDateValue, readAmount, toDateValue } from "./amount-and-day.tsx"
import { dealNow, send } from "./dealing.tsx"
import { readNumber, showCents, showNumber } from "./field-number.ts"
import { Close } from "./icons.tsx"
import type { Session } from "./services.ts"

/* Raises someone knows of: the gross from the day each takes effect. */

interface Of {
  readonly household: Household
  readonly session: Session
  readonly today: Day
  readonly job: Job
  readonly at: JobAt
}

/** The gross and how much more that is say the same, so typing one writes the other. */
const Recording = ({ at, household, job, onClose, session, starts }: Of & { readonly starts: SalaryStep; readonly onClose: () => void }) => {
  const [day, setDay] = useState<DateValue | null>(() => toDateValue(starts.from)), [gross, setGross] = useState(() => showCents(starts.gross)), [problem, setProblem] = useState<string>()
  const beforeOn = (on: DateValue | null): Cents => (on === null ? Money.zero : grossOn(job, Days.addDays(fromDateValue(on), -1)))
  const before = beforeOn(day), read = readAmount(gross)
  const moreOf = (c: Cents, before: Cents): string => (before > 0 && c !== before ? showNumber((c / before - 1) * 100, [0, 2]) : "")
  const [more, setMore] = useState(() => moreOf(starts.gross, before))
  const typeMore = (typed: string) => {
    setMore(typed)
    const rate = readNumber(typed, { thousands: false }), now = rate === undefined ? undefined : Money.centsFromDollars(Math.max(0, Math.round(before * (1 + rate / 100))) / 100)
    if (now !== undefined) setGross(showCents(now))
  }
  const pickDay = (on: DateValue | null) => {
    setDay(on)
    if (on !== null && "amount" in read) setMore(moreOf(read.amount, beforeOn(on)))
  }
  const save = () => {
    if (day === null) return setProblem("Fill in the whole date.")
    if ("problem" in read) return setProblem(read.problem)
    // The gross only follows a percentage that can be read.
    if (more.trim() !== "" && readNumber(more, { thousands: false }) === undefined) return setProblem("Type a percentage, such as 2.5.")
    const why = send(session, recordRaise(household, at, { from: fromDateValue(day), gross: read.amount }))
    if (why === undefined) onClose()
    else setProblem(why)
  }
  return (
    <Form
      className="recording" validationBehavior="aria"
      onSubmit={(e) => {
        e.preventDefault()
        save()
      }}
    >
      <DayField label="From" value={day} onChange={pickDay} autoFocus />
      <AmountField
        label="Gross a pay" autoFocus={false} value={gross}
        onChange={(typed) => {
          setGross(typed)
          const now = readAmount(typed)
          if ("amount" in now) setMore(moreOf(now.amount, before))
        }}
      />
      <AmountField label="Or percent more" autoFocus={false} value={more} onChange={typeMore} />
      <div className="choices"><Button className="button prominent" type="submit">Record</Button><Button className="button" onPress={onClose}>Cancel</Button></div>
      {problem !== undefined && <p className="field-error" role="alert">{problem}</p>}
      {"amount" in read && <p className="hint">{moreThan(read.amount, before) !== "" && `${money(read.amount)} a pay is ${moreThan(read.amount, before)} on the ${money(before)} before it.`}</p>}
    </Form>
  )
}

export const Raises = (of: Of) => {
  const { at, household, job, session, today } = of, [starts, setStarts] = useState<SalaryStep>(), rows = raiseRows(job), replaced = replacedWords(job), canRecord = salaryKnownOn(job) !== undefined
  const start = (gross?: Cents) => setStarts(newRaise(job, today, gross))
  return (
    <div className="raises" role="group" aria-labelledby="raises">
      <span id="raises" className="label">Raises you know of</span>
      {replaced && !starts && (
        <div className="problem"><div><p>{replaced.text}</p><p className="links"><Button className="link" onPress={() => start(replaced.gross)}>Record it again</Button><Button className="link" onPress={() => dealNow(session, forgetRaise(household, at))}>Forget it</Button></p></div></div>
      )}
      {rows.length > 0 && (
        <ul>
          {rows.map((r) => (
            <li key={r.from}>
              <span className="when">{Days.mediumDate(r.from)}</span><span>{money(r.gross)} a pay</span><span className="detail">{r.more}</span>
              <Button className="button icon" aria-label={`Remove the raise from ${Days.mediumDate(r.from)}`} onPress={() => dealNow(session, removeRaise(household, at, r.from))}><Close /></Button>
            </li>
          ))}
        </ul>
      )}
      {starts ? <Recording {...of} starts={starts} onClose={() => setStarts(undefined)} /> : canRecord && <Button className="link" onPress={() => start()}>Record a raise</Button>}
      <p className="hint">{raisesHint(job)}</p>
    </div>
  )
}
