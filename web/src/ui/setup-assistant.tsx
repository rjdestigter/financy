import { type ReactNode, useEffect, useMemo, useRef, useState } from "react"
import { Button } from "react-aria-components"
import { type ChecklistRow, setupChecklist } from "../application/setup/checklist.ts"
import { type AccountSaid, paymentOf } from "../application/setup/draft.ts"
import { finish, finishing, foundItems, type Looked, lookedAt, turned } from "../application/setup/reviewing.ts"
import { nameInASentence } from "../contexts/calendar/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { balanceOn, isImported, register } from "../contexts/ledger/index.ts"
import type { AccountId } from "../shared-kernel/index.ts"
import { AssistantQuestions } from "./assistant-questions.tsx"
import { PresenceLine, usePresence, WhatTheyMay } from "./assistants.tsx"
import { Banner } from "./banner.tsx"
import { ConnectSheet } from "./connect-sheet.tsx"
import { type AssistantsHere, type Session, type SessionSnapshot, useServices, useToday } from "./services.ts"
import { SetupForecast } from "./setup-forecast.tsx"
import { SetupRail, StepHeading } from "./setup-parts.tsx"
import { SetupRegular } from "./setup-regular.tsx"
import { UpdateBalance } from "./update-balance.tsx"
import { useImporting } from "./use-importing.tsx"
import { useSheet } from "./use-sheet.ts"
import { WhichAccounts } from "./which-accounts.tsx"

/*
 * The other way to set up: an assistant reads what it's handed and fills Financy in, and the person looks at what it made. The household is there
 * from the start, so all of this is kept as it goes, and an app that's opened again comes back here.
 */

type Step = "assistant" | "regular" | "forecast"
const steps = [{ id: "assistant", name: "Your assistant" }, { id: "regular", name: "What repeats" }, { id: "forecast", name: "Your forecast" }] as const satisfies ReadonlyArray<{ readonly id: Step; readonly name: string }>

const toSay = "Set up Financy. Here are my statements, pay statements and bills."

const Box = ({ children, id, isDone = false, title }: { readonly id: string; readonly title: string; readonly isDone?: boolean; readonly children: ReactNode }) => (
  <section className={`setup-box${isDone ? " done" : ""}`} aria-labelledby={id}><h2 id={id}>{title}</h2>{children}</section>
)

const Connecting = ({ assistants, session }: { readonly assistants: AssistantsHere; readonly session: Session }) => {
  const isThere = usePresence(assistants.desk).there.length > 0, [connects, setConnects] = useSheet<true>(session)
  return (
    <Box id="connect" title={isThere ? "1. Connected" : "1. Connect your assistant"} isDone={isThere}>
      {isThere ? <PresenceLine desk={assistants.desk} />
        : <p className="mute">One click adds Financy to Claude's desktop app. Any other assistant that supports MCP gets a line to copy.</p>}
      <div className="buttons-row start"><Button className={isThere ? "button" : "button prominent"} onPress={() => setConnects(true)}>Connect an Assistant…</Button></div>
      {connects && <ConnectSheet {...assistants} onClose={() => setConnects(undefined)} />}
    </Box>
  )
}

const Handing = () => {
  const [says, setSays] = useState<"Copied" | "Couldn't copy">()
  return (
    <Box id="hand" title="3. Hand it your files and say this">
      <div className="to-say">
        <p>“{toSay}”</p>
        <Button className="button" aria-label="Copy what to say" onPress={() => void navigator.clipboard.writeText(toSay).then(() => setSays("Copied"), () => setSays("Couldn't copy"))}>{says ?? "Copy"}</Button>
      </div>
      <p className="hint">
        Statements, pay statements, bills, a mortgage statement: PDFs or downloads. Your files go to your AI provider when you hand them over. Financy itself sends nothing.
      </p>
    </Box>
  )
}

const marks: Readonly<Record<ChecklistRow["mark"], { readonly says: string; readonly tone: string }>> = {
  done: { says: "Done", tone: " accent" }, needsYou: { says: "Needs your OK", tone: " warn" }, notYet: { says: "Not yet", tone: "" }
}
const Checking = ({ household, onReview, found }: { readonly household: Household; readonly found: number; readonly onReview: () => void }) => {
  const today = useToday(), { isWaiting, rows } = useMemo(() => setupChecklist(household, today, found), [household, today, found])
  return (
    <section aria-labelledby="check">
      <h2 id="check">4. Check what it did</h2>
      {isWaiting ? <p className="mute">Nothing yet. This fills in as your assistant works.</p> : (
        <ul className="setup-rows checklist">
          {rows.map(({ detail, id, mark, title }) => (
            <li key={id}>
              <div className="what"><strong>{title}</strong><span className="detail">{detail}</span></div>
              <span className={`chip${marks[mark].tone}`}>{marks[mark].says}</span>
              {mark === "needsYou" && <Button className="button" aria-label="Review what repeats" onPress={onReview}>Review</Button>}
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}

export const SetupWithAssistant = ({ assistants, household, onWizard, session, state }: {
  readonly assistants: AssistantsHere; readonly household: Household; readonly session: Session; readonly state: SessionSnapshot
  /** To where a household is set up by hand, from its first screen or at its accounts. */
  readonly onWizard: (at: "welcome" | "accounts") => void
}) => {
  const { fresh } = useServices(), today = useToday(), page = useRef<HTMLElement>(null)
  const [step, setStep] = useState<Step>("assistant")
  const [looked, setLooked] = useState<ReadonlyArray<Looked>>([])
  const [said, setSaid] = useState<ReadonlyMap<AccountId, Pick<AccountSaid, "paidFrom" | "payment">>>(new Map())
  const [updating, setUpdating] = useSheet<AccountId>(session)
  const importing = useImporting({ session, today, onAsk: () => setStep("assistant") })
  const { accounts } = household.ledger, updated = accounts.find((a) => a.id === updating)
  const found = useMemo(() => foundItems(household, looked), [household, looked]), unseen = found.filter((f) => !f.isSeen).length
  /** How a card is paid is asked of each that has no way yet. */
  const shown = useMemo(() => accounts.map((a) => ({
    id: a.id, kind: a.kind, name: a.name, balance: a.waitingForBalance ? undefined : balanceOn(household.ledger, a.id, today),
    ...(a.kind === "creditCard" && !a.cardHabit ? paymentOf(household, a, said.get(a.id)) : {})
  })), [accounts, household, said, today])
  const cards = useMemo(() => shown.flatMap((a) => ("payment" in a && a.payment ? [{ card: a.id, payment: a.payment, from: a.paidFrom }] : [])), [shown])
  const ready = useMemo(() => (step === "forecast" && accounts.length > 0 ? finish(household, found, { fresh, today }, cards) : household), [step, accounts, household, found, fresh, today, cards])
  const province = household.daysOff.province, isEmpty = accounts.length === 0

  const go = (to: Step) => {
    // Everything on What repeats has been in front of them once they leave it.
    if (step === "regular") setLooked(lookedAt(looked, found))
    setStep(to)
  }
  useEffect(() => {
    document.title = "Welcome to Financy"
    return () => {
      document.title = "Financy"
    }
  }, [])
  useEffect(() => {
    page.current?.scrollTo(0, 0)
    page.current?.querySelector<HTMLElement>("h1")?.focus()
  }, [step])

  return (
    <div className="setup">
      <SetupRail steps={steps.map((s) => ({ ...s, isOff: isEmpty && s.id !== "assistant" }))} step={step} isOff={false} onStep={go}>
        Financy sends nothing anywhere. What you hand your assistant goes to its provider.
      </SetupRail>
      <main ref={page}>
        <AssistantQuestions desk={assistants.desk} household={household} />
        <Banner session={session} state={state} />
        <div className="setup-page">
          {step === "assistant"
            ? (
              <>
                <StepHeading step="With your assistant" lead="It reads what you hand it and fills Financy in. You check the result here.">Let your assistant do the setup</StepHeading>
                <WhichAccounts household={household} importing={importing} onGone={() => page.current?.querySelector<HTMLElement>("h1")?.focus()} />
                <Connecting assistants={assistants} session={session} />
                <Box id="may" title="2. What your assistant may do">
                  <WhatTheyMay household={household} session={session} />
                  <p className="hint">Both start off. Without them it can still add what you hand it. Change them later in Settings → AI assistants.</p>
                </Box>
                <Handing />
                <Checking household={household} found={found.length} onReview={() => go("regular")} />
              </>
            )
            : step === "regular"
            ? (
              <SetupRegular
                found={found} household={household} hasFiles={register(household.ledger).some((r) => isImported(r.posting))}
                onTurn={(one, isOn) => setLooked(lookedAt(looked, turned(found, one, isOn)))}
              />
            )
            : (
              <SetupForecast
                household={ready} accounts={shown} province={province} unseen={unseen} today={today}
                onSay={(card, more) => setSaid(new Map([...said, [card.id, { ...said.get(card.id), ...more }]]))}
                onAccounts={() => setUpdating(accounts.find((a) => a.waitingForBalance)?.id)}
                onProvince={(to) => session.send({ type: "change", command: { domain: "daysOff", command: { kind: "setProvince", province: to } }, says: `Holidays and pay dates follow ${nameInASentence(to)}.` })}
              />
            )}
        </div>
        <footer className="setup-footer">
          {step !== "assistant" ? <Button className="button" onPress={() => go(step === "regular" ? "assistant" : "regular")}>Back</Button>
            // A household with something in it isn't left behind for an empty one.
            : isEmpty ? <Button className="button" onPress={() => onWizard("welcome")}>Back</Button> : <span />}
          {step === "assistant"
            ? isEmpty ? <Button className="button" onPress={() => onWizard("accounts")}>Use the wizard instead</Button>
              : <Button className="button prominent" onPress={() => go(found.length > 0 ? "regular" : "forecast")}>{found.length > 0 ? "Check what repeats" : "Show my forecast"}</Button>
            : step === "regular" ? <Button className="button prominent" onPress={() => go("forecast")}>Show my forecast</Button>
            : unseen > 0 ? <Button className="button prominent" onPress={() => go("regular")}>Check what repeats</Button>
            : <Button className="button prominent" onPress={() => session.send({ type: "change", command: finishing(household, found, { fresh, today }, cards), says: "Financy is set up." })}>Open Financy</Button>}
        </footer>
      </main>
      {updated && <UpdateBalance account={updated} balance={balanceOn(household.ledger, updated.id, today)} session={session} onClose={() => setUpdating(undefined)} />}
      {importing.over}
    </div>
  )
}
