import type { DateValue } from "@internationalized/date"
import { type FocusEvent, useEffect, useMemo, useRef, useState } from "react"
import { Button } from "react-aria-components"
import { answered, takenBack, withoutTheApps } from "../application/retirement/playing.ts"
import type { Foreseen } from "../application/retirement/planner.ts"
import { doneWords, type PlanTransfer, planTransfers } from "../application/retirement/transfers.ts"
import { lumpMoved } from "../application/retirement/trying.ts"
import { answerChanges, dayAt, everydayName, outcomeWords, questionAsks, questionTitle } from "../application/retirement/words.ts"
import { playedAccounts, type Question } from "../contexts/forecast/index.ts"
import { findAccount } from "../contexts/ledger/index.ts"
import { type AccountId, Days, Money } from "../shared-kernel/index.ts"
import { AmountField, DayField, fromDateValue, readAmount, toDateValue } from "./amount-and-day.tsx"
import { showCents } from "./field-number.ts"
import { whenFocusIsLost } from "./focus.ts"
import { Check, Warning } from "./icons.tsx"
import { useOpenScheduled } from "./open-scheduled.ts"
import { Picker } from "./picker.tsx"
import { type OfPlan, type OfView, Segments, Swatch, tryOut } from "./plan-parts.tsx"
import { PlanRiver } from "./plan-river.tsx"
import { useServices } from "./services.ts"
import { useAskedFor, useWorkedOut } from "./use-planner.ts"

/* Play your plan: it runs forward and stops where money has to move. Each answer is one scheduled transfer. */

const QuestionCard = ({ isStale, onLook, previews, question: q, ...of }: OfView & {
  readonly question: Question; readonly previews: ReadonlyArray<Foreseen> | undefined
  /** Being worked out again: this question may be answered already. */
  readonly isStale: boolean
  readonly onLook: (account: AccountId | undefined) => void
}) => {
  const { household, plan, session, today, view } = of, { fresh, planner } = useServices()
  const { askFor, busyWith } = useAskedFor([household, view.scenario]), everyday = everydayName(household, plan), accounts = playedAccounts(plan, household.ledger.accounts), isBusy = busyWith !== undefined
  const answer = (id: AccountId) => {
    const chosen = findAccount(household.ledger, id), command = chosen && answered(household, q, chosen, fresh().id)
    onLook(undefined)
    tryOut(session, command && { command, what: answerChanges(q, plan) })
  }
  const answerTheRest = () => askFor("rest", (signal) => planner.ask({ kind: "rest", household, today, scenario: view.scenario }, signal), (commands) => {
    if (commands.length > 0) tryOut(session, { command: { domain: "together", commands }, what: "the rest of your transfers" })
  }, (text) => session.send({ type: "tell", notice: { kind: "problem", text: `The rest couldn't be worked out. ${text}` } }))
  return (
    <div className="question" role="group" aria-labelledby="plan-question">
      <p className="hint">It stopped here because money has to move</p>
      <h3 id="plan-question" tabIndex={-1} aria-live="polite">{questionTitle(q, plan, everyday, today)}</h3>
      <p className="mute">{questionAsks(q, everyday)}</p>
      {q.accounts.length === 0 && <p>There's no savings or investment account it could go to yet.</p>}
      <ul className="answers">
        {q.accounts.map(({ id, name }) => {
          const preview = previews?.find((p) => p.account === id), [follows, amounts] = preview ? outcomeWords(q, preview.outcome, plan) : ["Working out what this does…", ""]
          return (
            <li key={id}>
              <Button className="answer" isDisabled={isBusy || isStale} onPress={() => answer(id)} onHoverChange={(is) => onLook(is ? id : undefined)} onFocusChange={(is) => onLook(is ? id : undefined)}>
                <span className="name"><Swatch at={accounts.findIndex((a) => a.id === id)} />{findAccount(household.ledger, id)?.name ?? name}</span>
                <span>{follows}</span><span className="hint">{amounts}</span>
              </Button>
            </li>
          )
        })}
      </ul>
      <div className="foot">
        <p className="hint">Point at an answer and the chart shows the years that follow. Pick one and it plays on.</p>
        <Button className="button" isDisabled={isBusy || isStale} onPress={answerTheRest}>{isBusy ? "Working It Out…" : "Answer the Rest for Me"}</Button>
      </div>
      <p className="hint">Left to the app, the account with the most in it is taken from when you're short, and extra goes to the first account offered. You can change any of them afterwards.</p>
    </div>
  )
}

const usuallyShown = 8
const Transfers = ({ all, household, plan, session }: OfPlan & { readonly all: ReadonlyArray<PlanTransfer> }) => {
  const [showsAll, setShowsAll] = useState(false), openScheduled = useOpenScheduled(), accounts = playedAccounts(plan, household.ledger.accounts)
  return (
    <div className="panel">
      <div className="panel-title"><h3>{all.length === 0 ? "No transfers yet" : all.length === 1 ? "1 transfer" : `${all.length} transfers`}</h3><span className="hint">Each answer is one scheduled transfer. You never type an amount.</span></div>
      <ul className="transfers">
        {(showsAll ? all : all.slice(0, usuallyShown)).map(({ amount, canChange, item, other, when }) => (
          <li key={item.id}>
            <Swatch at={accounts.findIndex((a) => a.id === other)} /><span className="name">{item.name}</span><span className="detail">{when}</span><span className="detail amount">{amount}</span>
            {canChange
              ? <Button className="button small" aria-label={`Change ${item.name}, ${when}`} onPress={() => tryOut(session, { command: takenBack(item.id), what: "an earlier answer" })}>Change</Button>
              : <Button className="button small" aria-label={`Open ${item.name}, ${when}`} onPress={() => openScheduled(item.id)}>Open</Button>}
          </li>
        ))}
      </ul>
      {all.length > usuallyShown && <Button className="link" onPress={() => setShowsAll(!showsAll)}>{showsAll ? "Show fewer" : `Show all ${all.length}`}</Button>}
    </div>
  )
}

const usualLump = Money.cents(1_000_000)
const MoveALump = ({ household, onClose, picked, plan, session, today }: OfPlan & { readonly picked: number; readonly onClose: () => void }) => {
  const { fresh } = useServices(), accounts = playedAccounts(plan, household.ledger.accounts), tomorrow = Days.addDays(today, 1)
  const [size, setSize] = useState<"amount" | "all">("amount"), [typed, setTyped] = useState(() => showCents(usualLump)), [tried, setTried] = useState(false)
  const [from, setFrom] = useState((accounts[1] ?? accounts[0])?.id), [chosen, setTo] = useState<AccountId>(), to = chosen !== undefined && chosen !== from ? chosen : accounts.find((a) => a.id !== from)?.id
  const [on, setOn] = useState<DateValue | null>(() => toDateValue(Days.latest(dayAt(plan, picked, today), tomorrow)))
  const read = readAmount(typed), amountProblem = size === "all" ? undefined : "problem" in read ? read.problem : read.amount <= 0 ? "The amount should be more than zero." : undefined
  const dayProblem = on === null ? "Fill in the whole date." : fromDateValue(on) < today ? "Pick today or a later day." : undefined, options = accounts.map(({ id, name }) => ({ id, name }))
  const move = () => {
    setTried(true)
    if (amountProblem !== undefined || on === null || dayProblem !== undefined || from === undefined || to === undefined) return
    tryOut(session, lumpMoved(household, { from, to, on: fromDateValue(on), ...(size === "amount" && "amount" in read ? { amount: read.amount } : {}) }, today, fresh().id))
    onClose()
  }
  return (
    <form className="panel lump" aria-labelledby="move-a-lump" onSubmit={(e) => { e.preventDefault(); move() }}>
      <h3 id="move-a-lump">Move money yourself, once</h3>
      <Segments label="How much" value={size} onPick={setSize} options={[{ id: "amount", name: "An amount" }, { id: "all", name: "Everything in it" }]} />
      <div className="fields four">
        {size === "amount" && <AmountField autoFocus={false} label="Amount" value={typed} onChange={setTyped} problem={tried ? amountProblem : undefined} />}
        <Picker label="From" options={options} value={from} onPick={setFrom} />
        <Picker label="To" options={options.filter((o) => o.id !== from)} value={to} onPick={setTo} />
        <DayField label="On" value={on} onChange={setOn} min={today} problem={tried ? dayProblem : undefined} />
      </div>
      <p className="hint">
        {size === "all" ? "Whatever is in the account on that day moves across, so two accounts become one. No tax is held back between RRSPs, RRIFs, LIFs and FHSAs. Out of one of them to anywhere else, it is."
          : "The amount is in today's dollars. Any question after that date is worked out again with it in place."}
      </p>
      <div className="buttons-row start"><Button className="button" onPress={onClose}>Cancel</Button><Button className="button prominent" type="submit">Move It</Button></div>
    </form>
  )
}

/** Keeps the keyboard with the play when what it was on waits or is gone, as every answer is once it's picked. */
const useKeptInPlay = (...changes: ReadonlyArray<unknown>) => {
  const isInPlay = useRef(false)
  useEffect(() => {
    if (isInPlay.current) whenFocusIsLost(() => document.querySelector<HTMLElement>("#plan-question, .played"))
  }, changes)
  return {
    onFocus: () => { isInPlay.current = true },
    onBlur: ({ relatedTarget: to, currentTarget }: FocusEvent<HTMLElement>) => { if (to && !currentTarget.contains(to)) isInPlay.current = false }
  }
}

export const PlayPlan = ({ isStale, onPick, picked, ...of }: OfView & { readonly isStale: boolean; readonly picked: number; readonly onPick: (age: number) => void }) => {
  const { household, plan, session, today, view } = of, { question, river } = view
  const [looksAt, setLooksAt] = useState<AccountId>(), [isMoving, setIsMoving] = useState(false)
  const foreseen = useWorkedOut("previews", question && !isStale ? household : undefined, today, view.scenario), previews = isStale ? undefined : foreseen.now
  const transfers = useMemo(() => planTransfers(household, plan, view.moved, today), [household, plan, view, today]), done = question ? undefined : doneWords(plan, river, transfers, today)
  return (
    <section aria-labelledby="play-your-plan" {...useKeptInPlay(view, isStale)}>
      <div className="section-title">
        <div>
          <h2 id="play-your-plan">Play your plan</h2>
          <p className="subtitle">Your accounts as one river over your life, in today's dollars. It runs forward and stops only when money has to move. Answer, and it carries on. Click an age to see it on the right.</p>
        </div>
        <Button className="button" isDisabled={!transfers.some((t) => t.canChange)} onPress={() => tryOut(session, { command: withoutTheApps(household), what: "your transfers (started over)" })}>Start Over</Button>
      </div>
      <PlanRiver
        household={household} plan={plan} river={river} transfers={transfers} playedTo={question?.on} picked={picked} onPick={onPick}
        foreseen={previews?.find((p) => p.account === looksAt)?.river} highest={Math.max(0, ...(previews ?? []).flatMap((p) => p.river.totals))}
      />
      {question && <QuestionCard {...of} question={question} previews={previews} isStale={isStale} onLook={setLooksAt} />}
      {foreseen.problem !== undefined && <p className="hint">What each answer does couldn't be worked out. {foreseen.problem}</p>}
      {done && <div className={done.isDry ? "played dry" : "played"} role="status" tabIndex={-1}>{done.isDry ? <Warning /> : <Check />}<p>{done.text}</p></div>}
      <Transfers {...of} all={transfers} />
      <p className="hint">Start Over takes away every transfer the app made and asks each question again from today. Transfers you set up yourself stay.</p>
      {isMoving ? <MoveALump {...of} picked={picked} onClose={() => setIsMoving(false)} /> : <Button className="link" onPress={() => setIsMoving(true)}>Move a lump sum, or everything in an account, yourself…</Button>}
    </section>
  )
}

