import { useSelector } from "@xstate/react"
import { type ReactNode, useMemo, useState } from "react"
import { Button, Dialog, Heading, Modal, ToggleButton, ToggleButtonGroup } from "react-aria-components"
import { columnsOf, comingPays, type ComingPay, jobFigures, jobWords, listedOf } from "../application/pay/coming.ts"
import { money, pensionName } from "../application/pay/figures.ts"
import { canRemove, removalWords, removeJob, setYearEnd } from "../application/pay/job-changes.ts"
import { depositOf } from "../application/pay/job-pays.ts"
import { heldFigures, yearsTax } from "../application/pay/year-tax.ts"
import { countedWords, notAdvice, quebecNotice, outsideWords, roomLeftWords, taxRows, taxSubtitle, taxYears } from "../application/pay/year-tax-words.ts"
import { carriedWords } from "../application/pay/math-words.ts"
import { type Household, jobsOf } from "../contexts/household/index.ts"
import { findAccount } from "../contexts/ledger/index.ts"
import { employmentIn, type Job, type JobAt, type Pay, type PayLineKind, type PayStatement, type YearEndDetails } from "../contexts/payroll/index.ts"
import { occurrenceKey } from "../contexts/scheduling/index.ts"
import { type Day, Days, Money } from "../shared-kernel/index.ts"
import { AddJob } from "./add-job.tsx"
import { send } from "./dealing.tsx"
import { Payday } from "./icons.tsx"
import { AmountInPlace } from "./in-place.tsx"
import { JobControls } from "./job-controls.tsx"
import { MoneyText } from "./money.tsx"
import { OpenDocument } from "./open-document.tsx"
import { useOpenSettings } from "./open-settings.ts"
import { OpenedPay } from "./pay-opened.tsx"
import { Problem } from "./problem.tsx"
import type { Session } from "./services.ts"
import { useSheet } from "./use-sheet.ts"
import { useKept } from "./kept.ts"

/* Each job's coming pays, the year's tax across all of them, and the statements so far. */

interface Of {
  readonly household: Household
  readonly session: Session
  readonly today: Day
}
interface OfJob extends Of {
  readonly job: Job
}

// ── Pays, one a row ─────────────────────────────────────────────────────────────────────────────────────────────────

const Heads = ({ household, job }: { readonly household: Household; readonly job: Job }) => (
  <thead><tr>{["Pay date", "Gross", "Income tax", pensionName(employmentIn(job, household.daysOff.province)), "EI", "Other", "Net"].map((h) => <th key={h} scope="col">{h}</th>)}<td /></tr></thead>
)

const PayRow = ({ children, isOpen, note, onToggle, pay }: { readonly pay: Pay; readonly note?: string | undefined; readonly isOpen: boolean; readonly onToggle: () => void; readonly children: ReactNode }) => {
  const c = columnsOf(pay)
  return (
    <>
      <tr className={`pay${isOpen ? " open" : ""}${note === undefined ? "" : " noted"}`}>
        <th scope="row"><Button aria-expanded={isOpen} onPress={onToggle}>{Days.mediumDate(pay.payDate)}</Button></th>
        <td><MoneyText cents={c.gross} /></td>
        {[c.incomeTax, c.pension, c.insurance, c.other].map((cents, i) => <td key={i}><MoneyText cents={cents} quiet /></td>)}
        <td className="net"><MoneyText cents={c.net} /></td>
        <td className="tag">{note !== undefined && <span className="chip accent">{note}</span>}</td>
      </tr>
      {isOpen && <tr className="opened"><td colSpan={8}>{children}</td></tr>}
    </>
  )
}

const ComingPays = ({ coming, household, job, today }: Omit<OfJob, "session"> & { readonly coming: ReadonlyArray<ComingPay> }) => {
  const [open, setOpen] = useState<string>(), [all, setAll] = useState(false), { more, shown, year } = listedOf(coming, all), deposit = depositOf(household, job)
  const depositedTo = deposit?.flow.kind === "income" ? findAccount(household.ledger, deposit.flow.account)?.name : undefined
  return (
    <section aria-labelledby="coming-pays">
      <h2 id="coming-pays">Coming pays</h2>
      <p className="subtitle">Worked out the way payroll does it, with this year's rates (later years use the latest tables). Light rows change from the pay before. Click a pay to see how it's worked out.</p>
      {coming.length === 0
        ? <p className="none">{deposit ? "No pays ahead: the job has ended, or it has no gross pay yet." : "Choose the scheduled item this pay is deposited by, above."}</p>
        : (
          <table className="pays">
            <Heads household={household} job={job} />
            <tbody>
              {shown.map((p) => ({ ...p, key: occurrenceKey({ nominal: p.payday, turn: p.turn }) })).map((p) => (
                <PayRow key={p.key} pay={p.pay} note={p.note} isOpen={open === p.key} onToggle={() => setOpen(open === p.key ? undefined : p.key)}>
                  <OpenedPay household={household} job={job} payday={p.payday} turn={p.turn} today={today} depositedTo={depositedTo} />
                </PayRow>
              ))}
            </tbody>
          </table>
        )}
      {more > 0 && <Button className="link" onPress={() => setAll(!all)}>{all ? "Show fewer" : `Show the rest of ${year} (${more} more pay${more === 1 ? "" : "s"})`}</Button>}
    </section>
  )
}

// ── Tax for the year ────────────────────────────────────────────────────────────────────────────────────────────────

const YearsTax = ({ household, job, session, today }: OfJob) => {
  const years = taxYears(household, job, today), [picked, setPicked] = useState<number>(), year = picked !== undefined && years.includes(picked) ? picked : years[0]
  const e = useMemo(() => yearsTax(household, year), [household, year]), [main] = jobsOf(household), thisYear = Days.civil(today).year
  const set = (details: YearEndDetails) => send(session, setYearEnd(household, details)), room = e && roomLeftWords(household, e), late = carriedWords(year, e?.isCarriedForward === true)
  const held = heldFigures(household, year), says = outsideWords(year, held !== undefined)
  return (
    <section aria-labelledby="years-tax">
      <div className="section-title">
        <div><h2 id="years-tax">Tax for the year</h2><p className="subtitle">{taxSubtitle(household, job, today)}</p></div>
        <ToggleButtonGroup className="segments" aria-label="Year" selectionMode="single" disallowEmptySelection selectedKeys={[String(year)]} onSelectionChange={(keys) => setPicked(years.find((y) => keys.has(String(y))))}>
          {years.map((y) => <ToggleButton key={y} id={String(y)}>{y}</ToggleButton>)}
        </ToggleButtonGroup>
      </div>
      {!e || !main ? <p className="none">No pay from any job in {year}.</p> : (
        <>
          <table className="years-tax">
            <tbody>
              {taxRows(e, held).map((r) => <tr key={r.name} className={r.note === undefined ? "result" : ""}><th scope="row">{r.name}</th><td><MoneyText cents={r.amount} /></td><td className="hint">{r.note}</td></tr>)}
              <tr className={e.refund >= 0 ? "end in" : "end warn"}><th scope="row">{e.refund >= 0 ? "Refund, estimated" : "Owing, estimated"}</th><td>{money(Money.cents(Math.abs(e.refund)))}</td><td /></tr>
            </tbody>
          </table>
          {late !== undefined && <p className="hint warn">{late}</p>}
          <div className="fields three">
            <AmountInPlace {...says.income} value={main.otherIncome} onSave={(otherIncome) => set({ otherIncome })} />
            <AmountInPlace
              {...says.rrsp} value={main.extraRRSP} onSave={(extraRRSP) => set({ extraRRSP })}
            />
            {year === thisYear && (
              <AmountInPlace
                label={`RRSP deduction limit for ${year}`} value={main.rrspRoomYear === year ? main.rrspRoom ?? Money.zero : Money.zero} hint="On your notice of assessment for last year, and in CRA My Account."
                onSave={(rrspRoom) => set(rrspRoom > 0 ? { rrspRoom, rrspRoomYear: year } : { rrspRoom: undefined, rrspRoomYear: undefined })}
              />
            )}
          </div>
          {room && <p className={room.isOver ? "detail warn" : "detail"}>{room.text}</p>}
          <p className="hint">{countedWords(e)}</p>
          <p className="detail">{notAdvice}</p>
        </>
      )}
    </section>
  )
}

// ── Statements ──────────────────────────────────────────────────────────────────────────────────────────────────────

const kindNames: Readonly<Record<PayLineKind, string>> = {
  earning: "Pay", incomeTax: "Income tax", cpp: "CPP", cpp2: "CPP2", ei: "EI", qpip: "QPIP", rrsp: "RRSP", deduction: "Deduction", benefit: "Taxable benefit"
}
const StatementLines = ({ isQuebec, session, statement: { document, items, payDate } }: { readonly statement: PayStatement; readonly isQuebec: boolean; readonly session: Session }) => (
  <div className="statement-lines">
    <table>
      <tbody>
        {items.filter((i) => i.amount !== 0 || i.yearToDate !== undefined).map((i) => (
          <tr key={i.id}>
            <th scope="row">{i.name}</th><td className="detail">{isQuebec ? kindNames[i.kind].replace("CPP", "QPP") : kindNames[i.kind]}</td>
            <td><MoneyText cents={i.kind === "earning" || i.kind === "benefit" ? i.amount : Money.negate(i.amount)} quiet={i.kind === "benefit"} /></td>
            <td className="detail">{i.yearToDate !== undefined && `${money(i.yearToDate)} this year`}</td>
          </tr>
        ))}
      </tbody>
    </table>
    <div className="links">
      <p className="hint">Taxable benefits aren't paid to you; they're taxed as income.</p>
      <OpenDocument session={session} document={document} text="Open the statement" label={`Open the ${Days.mediumDate(payDate)} statement`} missing={(name) => `The copy of this statement is missing (${name}).`} />
    </div>
  </div>
)

const Statements = ({ household, job, session }: { readonly household: Household; readonly job: Job; readonly session: Session }) => {
  const [open, setOpen] = useState<string>(), statements = job.statements.toSorted((a, b) => b.payDate - a.payDate), isQuebec = employmentIn(job, household.daysOff.province) === "QC"
  return (
    <section aria-labelledby="pay-statements">
      <h2 id="pay-statements">Statements</h2>
      {statements.length === 0 ? <p className="none">None for this job: its pays are worked out from the gross pay above.</p> : (
        <>
          <p className="subtitle">Newest first. Each deposit is split into these lines.</p>
          <table className="pays">
            <Heads household={household} job={job} />
            <tbody>
              {statements.map((s) => <PayRow key={s.id} pay={s} isOpen={open === s.id} onToggle={() => setOpen(open === s.id ? undefined : s.id)}><StatementLines session={session} statement={s} isQuebec={isQuebec} /></PayRow>)}
            </tbody>
          </table>
        </>
      )}
    </section>
  )
}

// ── The job ─────────────────────────────────────────────────────────────────────────────────────────────────────────

const RemoveJob = ({ at, household, job, onClose, onRemoved, session }: Omit<OfJob, "today"> & { readonly at: JobAt; readonly onClose: () => void; readonly onRemoved: () => void }) => {
  const [refused, setRefused] = useState<string>()
  const remove = () => {
    const why = send(session, removeJob(household, at))
    if (why !== undefined) return setRefused(why)
    onClose()
    onRemoved()
  }
  return (
    <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog role="alertdialog">
        <Heading slot="title">Remove “{job.employer}”?</Heading>
        <p className="subtitle">{removalWords(household, job)}</p>
        {refused !== undefined && <Problem text={refused} />}
        <div className="buttons"><Button className="button" autoFocus onPress={onClose}>Cancel</Button><Button className="button danger" onPress={remove}>Remove</Button></div>
      </Dialog>
    </Modal>
  )
}

const JobPage = ({ at, household, job, onRemoved, session, today }: OfJob & { readonly at: JobAt; readonly onRemoved: () => void }) => {
  const coming = useMemo(() => comingPays(household, job, today), [household, job, today]), figures = useMemo(() => jobFigures(household, job, coming, today), [household, job, coming, today])
  const [removing, setRemoving] = useSheet<true>(session), of = { household, session, today, job }
  return (
    <>
      <h2 className="employer">{job.employer}</h2>
      <p className="subtitle">{jobWords(household, job)}</p>
      <dl className="stats">
        {figures.map((f) => <div key={f.label} className={f.tone === "warn" ? "low" : f.tone ?? ""}><dt className="label">{f.label}</dt><dd className="figure">{f.value}</dd><dd className="label">{f.note}</dd></div>)}
      </dl>
      <section aria-labelledby="your-job">
        <h2 id="your-job">Your job</h2>
        <p className="subtitle">What the forecast expects from it: its pay, until when, raises, and where its RRSP contributions go</p>
        <JobControls {...of} at={at} />
      </section>
      <ComingPays household={household} job={job} today={today} coming={coming} />
      <YearsTax {...of} />
      <Statements household={household} job={job} session={session} />
      {canRemove(job, at) && <Button className="link warn remove-job" onPress={() => setRemoving(true)}>Remove this job</Button>}
      {removing && <RemoveJob household={household} session={session} job={job} at={at} onClose={() => setRemoving(undefined)} onRemoved={onRemoved} />}
    </>
  )
}

const Jobs = ({ household, session, today }: Of) => {
  const jobs = jobsOf(household), [picked, setPicked] = useKept<JobAt>("pay.job", 0), [isAdding, setAdding] = useState(false), at = Math.min(picked, jobs.length - 1), job = jobs[at], notice = quebecNotice(household), openSettings = useOpenSettings()
  const show = (to: JobAt) => {
    setPicked(to)
    setAdding(false)
  }
  return (
    <div className="pay-screen">
      <header className="page-header">
        <h1>Pay</h1>
        <div className="buttons-row">
          {jobs.length > 1 && (
            <ToggleButtonGroup className="segments" aria-label="Job" selectionMode="single" selectedKeys={isAdding ? [] : [String(at)]} onSelectionChange={(keys) => show(Number([...keys][0] ?? at))}>
              {jobs.map((j, i) => <ToggleButton key={i} id={String(i)}>{j.employer}</ToggleButton>)}
            </ToggleButtonGroup>
          )}
          {!isAdding && jobs.length > 0 && <Button className="button" onPress={() => setAdding(true)}>Add a job</Button>}
        </div>
      </header>
      {notice !== undefined && <Problem text={notice}><Button className="link" onPress={() => openSettings("provinceRules")}>Change it in Settings</Button></Problem>}
      {isAdding ? <AddJob household={household} session={session} today={today} onClose={() => setAdding(false)} onAdded={() => show(jobs.length)} />
        // What's half typed for one job is never for another, and one taken away moves the next into its place.
        : job ? <JobPage key={`${at} of ${jobs.length}`} household={household} session={session} today={today} job={job} at={at} onRemoved={() => setPicked(0)} />
        : (
          <div className="card no-job">
            <Payday />
            <h2>No job set up yet</h2>
            <p>Add your job to see each pay ahead: income tax, CPP and EI the way payroll works them out, with raises. Or ask your AI assistant to add your pay statements (PDFs from your payroll portal) and it's set up from them.</p>
            <Button className="button prominent" onPress={() => setAdding(true)}>Add a Job</Button>
          </div>
        )}
    </div>
  )
}

/** What's picked and half typed is for the household that's open: another one starts afresh. */
export const PayScreen = (of: Of) => <Jobs key={useSelector(of.session, (s) => s.context.opened)} {...of} />
