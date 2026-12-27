import { useState } from "react"
import { Button, Form, Input, Label, TextField } from "react-aria-components"
import { addJob, paysIn, unusedDeposits } from "../application/pay/jobs.ts"
import { money, percent } from "../application/pay/figures.ts"
import { inflationOf } from "../application/looking-ahead.ts"
import { typicalAmount } from "../contexts/scheduling/index.ts"
import type { Household } from "../contexts/household/index.ts"
import type { Day, ScheduledItemId } from "../shared-kernel/index.ts"
import { AmountField, readAmount } from "./amount-and-day.tsx"
import { send } from "./dealing.tsx"
import { showCents } from "./field-number.ts"
import { paysAYearWith } from "./job-controls.tsx"
import { Picker } from "./picker.tsx"
import { type Session, useServices } from "./services.ts"

/** A job set up by hand: who pays, what it's deposited by, and the gross. */
export const AddJob = ({ household, onAdded, onClose, session, today }: {
  readonly household: Household; readonly session: Session; readonly today: Day; readonly onAdded: () => void; readonly onClose: () => void
}) => {
  const { fresh } = useServices(), choices = unusedDeposits(household)
  const [deposit, setDeposit] = useState<ScheduledItemId>(), [employer, setEmployer] = useState(""), [gross, setGross] = useState(""), [periods, setPeriods] = useState(24), [problem, setProblem] = useState<string>()
  const chosen = choices.find((i) => i.id === deposit), usual = chosen && typicalAmount(chosen.amount)
  const choose = (id: ScheduledItemId) => {
    const item = choices.find((i) => i.id === id)
    if (!item) return
    setDeposit(id)
    if (employer.trim() === "") setEmployer(item.name)
    if (gross.trim() === "") setGross(showCents(typicalAmount(item.amount)))
    setPeriods(paysIn(item))
  }
  const save = () => {
    const read = readAmount(gross)
    if (!deposit || !chosen) return setProblem("Choose what this pay is deposited by.")
    if ("problem" in read) return setProblem(read.problem)
    const why = send(session, addJob(household, { deposit, employer, gross: read.amount, periodsPerYear: periods }, today, fresh()))
    if (why === undefined) onAdded()
    else setProblem(why)
  }
  return (
    <section aria-labelledby="add-job">
      <h2 id="add-job">Add a job</h2>
      <p className="subtitle">Its pays are worked out from the gross: income tax, CPP and EI the way payroll does them, and raises each year. Pay statements, if you add them later, take over.</p>
      <Form
        validationBehavior="aria"
        onSubmit={(e) => {
          e.preventDefault()
          save()
        }}
      >
        <div className="fields">
          <Picker
            label="Deposited by" value={deposit} options={choices} isDisabled={choices.length === 0} onPick={choose}
            hint={choices.length === 0 ? "Add the pay as a scheduled income item first, with its pay days and its first and last dates."
              : "The scheduled income item it comes in by: its dates are the pay days, its end date your last day."}
          />
          <TextField value={employer} onChange={setEmployer}><Label>Employer</Label><Input className="input" placeholder="Who pays you" /></TextField>
          <AmountField
            label="Gross a pay" autoFocus={false} value={gross} onChange={setGross}
            hint={`Before tax, in today's dollars.${usual === undefined ? "" : ` Its deposit item has ${money(usual)}: that's after deductions, so gross is a little more.`}`}
          />
          <Picker label="Pays a year" value={String(periods)} options={paysAYearWith(periods)} onPick={(n) => setPeriods(Number(n))} />
        </div>
        <p className="hint">Raises start at inflation ({percent(inflationOf(household))} a year); change them once it's added.</p>
        {problem !== undefined && <p className="field-error" role="alert">{problem}</p>}
        <div className="choices"><Button className="button prominent" type="submit">Add Job</Button><Button className="button" onPress={onClose}>Cancel</Button></div>
      </Form>
    </section>
  )
}
