import type { DateValue } from "@internationalized/date"
import { useSelector } from "@xstate/react"
import { useMemo, useState } from "react"
import { Button } from "react-aria-components"
import { foundRoom, foundStop, type Found } from "../application/retirement/helpers.ts"
import { planAhead, planOf } from "../application/retirement/plan-ahead.ts"
import type { PlanView } from "../application/retirement/plan-view.ts"
import { jobsEnd } from "../application/retirement/trying.ts"
import { answerLine, answerNote, assumedWords, dayAt, scenarios, trialTitle, trialWords } from "../application/retirement/words.ts"
import type { Trial } from "../application/session.ts"
import { jobsOf } from "../contexts/household/index.ts"
import { ageOn, type RetirementPlan } from "../contexts/retirement/index.ts"
import type { RateScenario } from "../contexts/ledger/index.ts"
import { Days } from "../shared-kernel/index.ts"
import { DayField, fromDateValue, toDateValue } from "./amount-and-day.tsx"
import { Fold, goToPart } from "./fold.tsx"
import { BasedOn, Estimates, GovernmentPensions, SellingYourHome, ToCheck, YourPartner, YourPlan } from "./plan-details.tsx"
import { AllYourMoney } from "./plan-money.tsx"
import { PlanNotices } from "./plan-notices.tsx"
import { type OfPlan, Segments, tryOut } from "./plan-parts.tsx"
import { PlayPlan } from "./plan-play.tsx"
import { PlanRail, YearByYear, YourSavings } from "./plan-rail.tsx"
import { PlanTimeline } from "./plan-timeline.tsx"
import { Problem } from "./problem.tsx"
import { useServices } from "./services.ts"
import { Stepper } from "./stepper.tsx"
import { useAskedFor, useWorkedOut } from "./use-planner.ts"
import { useKept } from "./kept.ts"

/* Plan: whether the money lasts, from what's really scheduled, and changes tried before they're kept. */

type OfHousehold = Omit<OfPlan, "plan">

// ── Before there's a plan ───────────────────────────────────────────────────────────────────────────────────────────

const usualBirth = Days.day(1990, 1, 1)
const SetUp = ({ household, session, today }: OfHousehold) => {
  const { planner } = useServices(), { askFor, busyWith } = useAskedFor([household])
  const [birth, setBirth] = useState<DateValue | null>(() => toDateValue(usualBirth)), [stopAt, setStopAt] = useState(65), [problem, setProblem] = useState<string>()
  const start = () => {
    const why = birth === null || birth.year < 1900 ? "Fill in the whole date." : fromDateValue(birth) >= today ? "It has to be before today." : undefined
    setProblem(why)
    if (birth === null || why !== undefined) return
    const refuse = (text: string) => session.send({ type: "tell", notice: { kind: "problem", text } })
    askFor("start", (signal) => planner.ask({ kind: "start", household, today, start: { birth: fromDateValue(birth), stopAt } }, signal), (started) => {
      if ("refused" in started) refuse(started.refused)
      else session.send({ type: "change", ...started })
    }, (text) => refuse(`The plan couldn't be started. ${text}`))
  }
  return (
    <form className="plan-setup" onSubmit={(e) => { e.preventDefault(); start() }}>
      <h1>Plan your retirement</h1>
      <p className="mute">
        Say what you want to live on, and see whether your money lasts, counting every account. It starts from your accounts, your scheduled items and your pay. Every item runs by its own dates.
        Money moves between accounts only by scheduled transfers. Your plan starts with a few, and flags where one is missing.
      </p>
      <div className="fields">
        <DayField label="Date of birth" value={birth} onChange={setBirth} problem={problem} />
        <Stepper label="Stop working at" hint="You can drag this on the timeline afterwards" value={stopAt} least={50} most={75} onChange={setStopAt} />
      </div>
      <div className="buttons-row start">
        <Button className="button prominent" type="submit" isDisabled={busyWith !== undefined}>{busyWith === undefined ? "Start My Plan" : "Working It Out…"}</Button>
        <span className="hint">You can change everything afterwards.</span>
      </div>
    </form>
  )
}

// ── The helpers ─────────────────────────────────────────────────────────────────────────────────────────────────────

const Helpers = ({ household, scenario, session, today, trial }: OfHousehold & { readonly scenario: RateScenario; readonly trial: Trial | undefined }) => {
  const { fresh, planner } = useServices(), { askFor, busyWith } = useAskedFor([household, scenario, today]), changes = trial?.changes ?? [], now = changes.join("|")
  /** It goes once anything else is tried, or this is kept or put back. */
  const [note, setNote] = useState<{ readonly text: string; readonly under: string }>()
  const tell = (found: Found | undefined) => {
    if (!found) return
    const { note: text, tried } = found
    setNote({ text, under: tried && changes.at(-1) !== tried.what ? [...changes, tried.what].join("|") : now })
    tryOut(session, tried)
  }
  const ask = <K extends "room" | "stop">(kind: K, found: (answer: number | undefined) => Found | undefined) => {
    setNote(undefined)
    askFor(kind, (signal) => planner.ask({ kind, household, today, scenario }, signal), (answer) => tell(found(answer)), (text) => session.send({ type: "tell", notice: { kind: "problem", text: `That couldn't be worked out. ${text}` } }))
  }
  return (
    <div className="helpers">
      <div className="buttons-row start">
        <Button className="button" isDisabled={busyWith !== undefined} onPress={() => ask("room", (room) => foundRoom(household, room as Parameters<typeof foundRoom>[1], today, scenario, fresh().id))}>Find the Most I Can Spend</Button>
        {jobsOf(household).length > 0 && <Button className="button" isDisabled={busyWith !== undefined} onPress={() => ask("stop", (age) => foundStop(household, age, today, scenario))}>Find the Earliest My Jobs Can End</Button>}
        <span className="mute" role="status">{busyWith !== undefined && "Working it out…"}</span>
      </div>
      {note?.under === now && <p role="status">{note.text}</p>}
    </div>
  )
}

const TrialBar = ({ before, now, plan, session, trial }: Pick<OfPlan, "plan" | "session"> & { readonly trial: Trial; readonly before: PlanView | undefined; readonly now: PlanView | undefined }) => (
  <div className="trial" role="region" aria-label="What you're trying">
    <div><strong>{trialTitle(trial)}</strong><p role="status">{trialWords(trial, before, now, { before: planOf(trial.before), now: plan })}</p></div>
    <Button className="button" onPress={() => session.send({ type: "putBack" })}>Put It Back</Button>
    <Button className="button prominent" onPress={() => session.send({ type: "keepTrial" })}>Keep It</Button>
  </div>
)

// ── The screen ──────────────────────────────────────────────────────────────────────────────────────────────────────

const assumptions = "assumptions"
/** What the screen has, to go to without scrolling for it. */
const parts = [
  { id: "play-your-plan", name: "Play your plan" }, { id: "all-your-money", name: "All your money" }, { id: "your-timeline", name: "Timeline" }, { id: "year-by-year", name: "Year by year" },
  { id: "your-savings", name: "Your savings" }, { id: "selling-your-home", name: "Selling your home" }, { id: assumptions, name: "Assumptions" }
]

const Planned = ({ plan, ...rest }: OfHousehold & { readonly plan: RetirementPlan }) => {
  const of = { ...rest, plan }, { household, session, today } = of, trial = useSelector(session, (s) => s.context.trial), scenario = household.preferences.rateScenario ?? "expected"
  // The one that's looked at first, then the others.
  const its = useWorkedOut("view", household, today, scenario), unless = (other: RateScenario) => (other === scenario ? undefined : household)
  const inOthers = {
    conservative: useWorkedOut("view", unless("conservative"), today, "conservative"), expected: useWorkedOut("view", unless("expected"), today, "expected"), optimistic: useWorkedOut("view", unless("optimistic"), today, "optimistic")
  }
  const was = useWorkedOut("view", trial?.before, today, scenario), ends = jobsEnd(household, today), now = ageOn(plan.birth, today)
  const [picked, setPicked] = useKept<number | undefined>("plan.age", undefined), age = Math.min(Math.max(picked ?? (ends === undefined ? now + 1 : ageOn(plan.birth, ends)), now), Math.max(plan.lifeExpectancy, now))
  const [isOpen, setIsOpen] = useKept("plan.assumptions", false)
  const showAssumptions = () => {
    setIsOpen(true)
    goToPart(assumptions)
  }
  const cpp = useMemo(() => planAhead(household, today)?.benefits[0]?.cpp(dayAt(plan, plan.cppStartAge, today)) ?? 0, [household, plan, today]), assumed = assumedWords(plan, cpp > 0)
  const view = its.latest, isStale = its.now === undefined, before = trial && was.now
  const others = scenarios.flatMap(({ id }) => (id === scenario ? [] : inOthers[id].now ?? [])), beside = (id: RateScenario) => (id === scenario ? its : inOthers[id]).latest
  return (
    <div className="plan" aria-busy={isStale}>
      <header className="page-header">
        <div><h1>Plan</h1>{ends !== undefined && <p className="subtitle">Your last job ends {Days.mediumDate(Days.addDays(ends, -1))}, at {ageOn(plan.birth, ends)}</p>}</div>
        <div title="Which returns the forecast uses. They're set for each account.">
          <Segments label="Returns" options={scenarios} value={scenario} onPick={(scenario) => session.send({ type: "keepUp", command: { domain: "preferences", command: { kind: "chooseReturns", scenario } }, asked: `Chose the ${scenarios.find((s) => s.id === scenario)?.name.toLowerCase() ?? scenario} returns for every forecast.` })} />
        </div>
      </header>
      {its.problem !== undefined && <Problem text={`The plan couldn't be worked out. ${its.problem}`} />}
      {view ? (
        <>
          <div className={isStale ? "answer-line stale" : "answer-line"} role="status">
            <p className={view.runsOutAt === undefined ? "hero" : "hero warn"}>{answerLine(view, plan)}</p>
            <p className="mute">{isStale ? "Working it out…" : answerNote(view, others, plan)}</p>
          </div>
          <p className="assumed"><span className="mute">Assumes: {assumed}.</span> <Button className="link" onPress={showAssumptions}>Change</Button></p>
          <nav className="plan-jumps" aria-label="On this screen">
            {parts.filter(({ id }) => id !== "your-savings" || view.saved.length > 0).map(({ id, name }) => <Button key={id} className="link" onPress={() => (id === assumptions ? showAssumptions() : goToPart(id))}>{name}</Button>)}
          </nav>
          <Helpers {...of} scenario={scenario} trial={trial} />
          <PlanNotices {...of} view={view} />
          <div className="plan-columns">
            <div>
              <PlayPlan {...of} view={view} isStale={isStale} picked={age} onPick={setPicked} />
              <AllYourMoney {...of} view={view} low={beside("conservative")} high={beside("optimistic")} before={before} jobsEnd={ends} picked={age} onPick={setPicked} />
              <PlanTimeline {...of} view={view} jobsEnd={ends} />
            </div>
            <PlanRail {...of} view={view} picked={age} onPick={setPicked} />
          </div>
          <YearByYear {...of} view={view} />
          <YourSavings {...of} view={view} />
          <SellingYourHome {...of} view={view} />
          <ToCheck {...of} />
          <Fold id={assumptions} title="Assumptions" says={assumed} isOpen={isOpen} onToggle={setIsOpen}>
            <YourPlan {...of} />
            <GovernmentPensions {...of} />
            <YourPartner {...of} />
            <BasedOn {...of} view={view} />
          </Fold>
          <Estimates />
        </>
      ) : its.problem === undefined && <p className="mute" role="status">Working out your plan…</p>}
      {trial && <TrialBar trial={trial} before={before} now={its.now} plan={plan} session={session} />}
    </div>
  )
}

/** What's half typed is for the household that's open: another one starts afresh. */
export const PlanScreen = (of: OfHousehold) => {
  const opened = useSelector(of.session, (s) => s.context.opened), plan = planOf(of.household)
  return plan ? <Planned key={opened} {...of} plan={plan} /> : <SetUp key={opened} {...of} />
}
