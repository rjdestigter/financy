import { Button } from "react-aria-components"
import { money } from "../application/pay/figures.ts"
import {
  depositsFor, editJob, grossHint, lastDayHint, lastDayOf, periodsHint, raiseHint, rrspAccounts, rrspHint, setGross, setLastDay, usualLastDay
} from "../application/pay/job-changes.ts"
import { inflationOf } from "../application/looking-ahead.ts"
import type { Household } from "../contexts/household/index.ts"
import { grossOn, type Job, type JobAt, type JobDetails, raiseMonthOf } from "../contexts/payroll/index.ts"
import { type Day, Days } from "../shared-kernel/index.ts"
import { dealNow, send } from "./dealing.tsx"
import { AmountInPlace, DayInPlace, PercentInPlace, TextInPlace, Tick } from "./in-place.tsx"
import { type Option, Picker } from "./picker.tsx"
import { Raises } from "./raises.tsx"
import type { Session } from "./services.ts"

/* What the forecast expects from a job. */

export const paysAYear: ReadonlyArray<Option<string>> = [
  { id: "12", name: "12: monthly" }, { id: "24", name: "24: twice a month" }, { id: "26", name: "26: every two weeks" }, { id: "52", name: "52: weekly" }
]
/** One that isn't among the usual ones is there too, for a job that has it. */
export const paysAYearWith = (n: number): ReadonlyArray<Option<string>> => (paysAYear.some((o) => o.id === String(n)) ? paysAYear : [...paysAYear, { id: String(n), name: String(n) }])

const months: ReadonlyArray<Option<string>> = Array.from({ length: 12 }, (_, i) => ({ id: String(i + 1), name: Days.monthName(Days.day(2000, i + 1, 1)) }))
const notCounted = "none"

export const JobControls = ({ at, household, job, session, today }: { readonly household: Household; readonly session: Session; readonly today: Day; readonly job: Job; readonly at: JobAt }) => {
  const edit = (details: JobDetails) => send(session, editJob(household, at, details)), editNow = (details: JobDetails) => dealNow(session, editJob(household, at, details))
  const isByHand = job.statements.length === 0, lastDay = lastDayOf(household, job), inflation = inflationOf(household), raise = job.yearlyRaise ?? 0
  return (
    <>
      <div className="fields three">
        <TextInPlace label="Employer" value={job.employer} placeholder="Who pays you" onSave={(employer) => edit({ employer })} />
        <Picker
          label="Deposited by" value={job.ruleID} options={depositsFor(household, job)} onPick={(ruleID) => editNow({ ruleID })}
          hint="The scheduled income item it comes in by: its dates are pay days, its end date your last day."
        />
        {isByHand
          ? <AmountInPlace label="Gross a pay" value={grossOn(job, today)} hint={grossHint(household, job, today)} onSave={(gross) => send(session, setGross(household, at, gross, today))} />
          : <div><span>Gross a pay</span><span className="fixed">{money(grossOn(job, today))}</span><span className="hint">{grossHint(household, job, today)}</span></div>}
        {isByHand && (
          <>
            <Picker label="Pays a year" value={String(job.periodsPerYear)} options={paysAYearWith(job.periodsPerYear)} hint={periodsHint(household, job)} onPick={(n) => editNow({ periodsPerYear: Number(n) })} />
            <PercentInPlace label="Your RRSP from each pay (%)" most={100} value={job.rrspRate} hint="A share of gross pay, if the employer runs a group RRSP." onSave={(rrspRate) => edit({ rrspRate })} />
            <PercentInPlace label="Employer's match (%)" most={100} value={job.employerRRSPRate} onSave={(employerRRSPRate) => edit({ employerRRSPRate })} />
          </>
        )}
        <div>
          <Tick label="Last day at this job" isOn={lastDay !== undefined} onChange={(isOn) => dealNow(session, setLastDay(household, at, isOn ? usualLastDay(household, job, at, today) : undefined, today))}>
            {lastDayHint(household, job, today)}
          </Tick>
          {lastDay !== undefined && <DayInPlace label="Last day" value={lastDay} onSave={(day) => send(session, setLastDay(household, at, day, today))} />}
        </div>
        <div>
          <div className="together">
            <PercentInPlace label="Raise each year (%)" most={100} value={raise} onSave={(yearlyRaise) => edit({ yearlyRaise: yearlyRaise === 0 ? undefined : yearlyRaise })} />
            <Picker label="In" value={String(raiseMonthOf(job))} options={months} onPick={(m) => editNow({ raiseMonth: m === "1" ? undefined : Number(m) })} />
          </div>
          {raise < inflation && <Button className="link" onPress={() => editNow({ yearlyRaise: inflation })}>Match inflation</Button>}
          <p className="hint">{raiseHint(household, job, today)}</p>
        </div>
        <Picker
          label="RRSP from each pay goes to" value={job.rrspAccountID ?? notCounted} hint={rrspHint(job)}
          options={[{ id: notCounted, name: "Not counted" }, ...rrspAccounts(household)]} onPick={(id) => editNow({ rrspAccountID: rrspAccounts(household).find((a) => a.id === id)?.id })}
        />
      </div>
      <Raises household={household} session={session} today={today} job={job} at={at} />
    </>
  )
}
