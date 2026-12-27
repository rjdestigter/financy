import { useEffect, useMemo, useRef, useState } from "react"
import { Button, Dialog, FileTrigger, Heading, Modal } from "react-aria-components"
import { build, dropped, emptyDraft, saying, type SetupDraft } from "../application/setup/draft.ts"
import { finish, foundItems, type Looked, lookedAt, turned } from "../application/setup/reviewing.ts"
import type { Province } from "../contexts/calendar/index.ts"
import type { AccountId } from "../shared-kernel/index.ts"
import { Eye, Hand, Lock, Tray } from "./icons.tsx"
import { KeptCopies } from "./kept-copies.tsx"
import { useOpenFile } from "./open-file.ts"
import { Problem } from "./problem.tsx"
import { type Session, useServices } from "./services.ts"
import { SetupAccounts } from "./setup-accounts.tsx"
import { SetupForecast } from "./setup-forecast.tsx"
import { DropZone, SetupRail } from "./setup-parts.tsx"
import { SetupRegular } from "./setup-regular.tsx"
import { useDrop } from "./use-importing.tsx"

/*
 * From nothing to a six-week forecast. It stands in for the whole window while there's no household here, and keeps nothing until
 * "Open Financy": what's on screen is worked out from the files each time.
 */

type Step = "welcome" | "accounts" | "regular" | "forecast"
const steps = [{ id: "accounts", name: "Your accounts" }, { id: "regular", name: "What repeats" }, { id: "forecast", name: "Your forecast" }] as const satisfies ReadonlyArray<{ readonly id: Step; readonly name: string }>

const Private = ({ onClose }: { readonly onClose: () => void }) => {
  const { keptIn } = useServices()
  return (
    <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog>
        <Heading slot="title">What stays private</Heading>
        <p className="subtitle">Everything. Your statements are read here, on this computer, and your household is kept {keptIn}.</p>
        <p className="subtitle">Financy has no accounts to sign up for and sends nothing anywhere. The files you drop are only read, never changed.</p>
        <div className="buttons"><Button className="button" onPress={onClose}>Done</Button></div>
      </Dialog>
    </Modal>
  )
}

const Welcome = ({ isReading, onAssistant, onFiles, onStart, problem, session, stillWanted }: {
  readonly session: Session; readonly problem: string | undefined; readonly onFiles: (files: ReadonlyArray<File>) => void; readonly onStart: () => void
  /** Missing where no assistant can reach. */
  /** Files that were dropped are still being read, and go along with what's set up. */
  readonly isReading: boolean
  readonly onAssistant: (() => void) | undefined
  /**
   * Asked when something starts to load, and gives whether it's still wanted once it has. Someone who has gone on to set up their own doesn't want
   * what they left loading, also not when they come back here.
   */
  readonly stillWanted: () => () => boolean
}) => {
  const { sample } = useServices(), openFile = useOpenFile(session)
  /** One at a time: what's picked first is what's opened. */
  const [loading, setLoading] = useState<"file" | "sample">()
  const [shows, setShows] = useState<"copies" | "private">()
  const load = async (what: "file" | "sample", work: () => Promise<void>) => {
    setLoading(what)
    await work().finally(() => setLoading(undefined))
  }
  const openSample = async () => {
    const isWanted = stillWanted()
    try {
      const household = await sample()
      if (isWanted()) session.send({ type: "adopt", household })
    } catch {
      if (isWanted()) session.send({ type: "tell", notice: { kind: "problem", text: "The sample household couldn't be loaded. Check your connection and try again." } })
    }
  }
  return (
    <>
      <header>
        <h1 className="welcome-title" tabIndex={-1}>See your next six weeks.</h1>
        <p className="lead">Drop in downloads from your bank. Everything stays on this computer.</p>
      </header>
      {problem && <Problem text={problem} />}
      <DropZone isLarge title="Drop your bank downloads here" detail="or click to choose them" onFiles={onFiles} />
      <p className="hint">From your bank's website, not its phone app: 6 months of each account, as QFX or OFX (it may say Quicken or Money), or else CSV.</p>
      <div className="links">
        <Button className="link" isDisabled={loading === "file"} isPending={loading === "sample"} onPress={() => void load("sample", openSample)}><Eye />Try a sample household</Button>
        {onAssistant && <Button className="link" isDisabled={loading !== undefined || isReading} onPress={onAssistant}><Hand />Let an AI assistant set it up</Button>}
        <Button className="link" onPress={() => setShows("private")}><Lock />What stays private</Button>
        <Button className="link" onPress={onStart}>No downloads? Start without</Button>
      </div>
      <section aria-labelledby="had">
        <h2 id="had">Used Financy before?</h2>
        <p className="hint">The file you pick is only read, never changed. On a Mac, it's finances.json in Library › Application Support › Finances, inside your home folder.</p>
        <div className="links">
          <FileTrigger acceptedFileTypes={[".json", "application/json"]} onSelect={(files) => void load("file", () => openFile(files?.[0], stillWanted()))}>
            <Button className="link" isDisabled={loading === "sample"} isPending={loading === "file"}>Open a Financy file…</Button>
          </FileTrigger>
          <Button className="link" onPress={() => setShows("copies")}>Kept copies…</Button>
        </div>
      </section>
      {shows === "copies" && <KeptCopies onClose={() => setShows(undefined)} />}
      {shows === "private" && <Private onClose={() => setShows(undefined)} />}
    </>
  )
}

export const Setup = ({ isOpening, problem, session, startsAt }: {
  readonly session: Session; readonly problem: string | undefined; readonly startsAt: "welcome" | "accounts"
  /** What was set up, or picked, is being put in place. */
  readonly isOpening: boolean
}) => {
  const { assistants, fresh, guessedProvince, readText, today: dayNow } = useServices(), today = dayNow()
  const [step, setStep] = useState<Step>(startsAt)
  const [draft, setDraft] = useState<SetupDraft>(() => emptyDraft(guessedProvince()))
  /** How many lots of files are still being read. */
  const [reading, setReading] = useState(0)
  const [looked, setLooked] = useState<ReadonlyArray<Looked>>([])
  const [ids] = useState(() => new Map<string, AccountId>()), page = useRef<HTMLElement>(null)
  const built = useMemo(() => build(draft, {
    fresh, today,
    idOf: (key) => {
      const id = ids.get(key) ?? fresh().id() as AccountId
      ids.set(key, id)
      return id
    }
  }), [draft, fresh, ids, today])
  const { accounts, household } = built
  const found = useMemo(() => foundItems(household, looked), [household, looked])
  /** As it will be opened: with what they kept scheduled. */
  const ready = useMemo(() => (step === "forecast" ? finish(household, found, { fresh, today }) : undefined), [step, household, found, fresh, today])
  const unseen = found.filter((f) => !f.isSeen).length

  const go = (to: Step) => {
    // Files that were still being read can come in then. They're in the draft, for if it can't be saved.
    if (isOpening) return
    // Everything on What repeats has been in front of them once they leave it.
    if (step === "regular") setLooked(lookedAt(looked, found))
    setStep(to)
  }
  /** Files take a while to read, and what was on screen can have changed by then: they go on from what's there now. */
  const goNow = useRef(go), hasGoneOn = useRef(0)
  useEffect(() => {
    goNow.current = go
  })
  // Whenever they leave it, by whichever way.
  useEffect(() => () => {
    hasGoneOn.current++
  }, [step])
  const stillWanted = () => {
    const before = hasGoneOn.current
    return () => hasGoneOn.current === before
  }
  const add = async (picked: ReadonlyArray<File>) => {
    if (picked.length === 0 || isOpening) return
    hasGoneOn.current++
    setReading((n) => n + 1)
    try {
      const read = await Promise.all(picked.map(async (f) => ({ id: fresh().id(), name: f.name, text: await readText(f) })))
      setDraft((now) => dropped(now, read))
    } finally {
      setReading((n) => n - 1)
    }
    goNow.current("accounts")
  }
  const isOver = useDrop((some) => void add(some))
  useEffect(() => {
    document.title = "Welcome to Financy"
    return () => {
      document.title = "Financy"
    }
  }, [])
  // Coming back from the assistant's way, the keyboard is with what went away.
  const last = useRef<Step>("welcome")
  useEffect(() => {
    if (last.current === step) return
    last.current = step
    page.current?.scrollTo(0, 0)
    page.current?.querySelector<HTMLElement>("h1")?.focus()
  }, [step])

  /** What was dropped so far goes along. The assistant adds to a household, so there's one from here on. */
  const withAssistant = () => session.send({ type: "adopt", household: { ...household, preferences: { ...household.preferences, setupPending: true } } })

  return (
    <div className="setup">
      <SetupRail steps={steps} step={step} isOff={isOpening} onStep={go}>Nothing leaves this computer. No sign-up.</SetupRail>
      <main ref={page}>
        <div className="setup-page" inert={isOpening}>
          {step !== "welcome" && problem && <Problem text={problem} />}
          {step === "welcome" ? <Welcome stillWanted={stillWanted} isReading={reading > 0} session={session} problem={problem} onFiles={(some) => void add(some)} onStart={() => go("accounts")} onAssistant={assistants && withAssistant} />
            : step === "accounts" ? <SetupAccounts draft={draft} built={built} onChange={setDraft} onFiles={(some) => void add(some)} />
            : step === "regular"
            ? <SetupRegular found={found} household={household} hasFiles={accounts.some((a) => a.transactions > 0)} onTurn={(one, isOn) => setLooked(lookedAt(looked, turned(found, one, isOn)))} />
            : ready && <SetupForecast household={ready} accounts={accounts} province={draft.province} unseen={unseen} onSay={(card, more) => setDraft(saying(draft, card.key, more))} today={today} onAccounts={() => go("accounts")} onProvince={(province: Province) => setDraft({ ...draft, province })} />}
        </div>
        {step !== "welcome" && (
          <footer className="setup-footer">
            <Button className="button" isDisabled={isOpening} onPress={() => go(step === "accounts" ? "welcome" : step === "regular" ? "accounts" : "regular")}>Back</Button>
            {step === "accounts" ? <Button className={accounts.length === 0 ? "button" : "button prominent"} onPress={() => go("regular")}>{accounts.length === 0 ? "Skip for now" : "Continue"}</Button>
              : step === "regular" ? <Button className="button prominent" onPress={() => go("forecast")}>Show my forecast</Button>
              : unseen > 0 ? <Button className="button prominent" onPress={() => go("regular")}>Check what repeats</Button>
              : <Button className="button prominent" isDisabled={reading > 0} isPending={isOpening} onPress={() => ready && session.send({ type: "adopt", household: ready })}>Open Financy</Button>}
          </footer>
        )}
      </main>
      {isOver && <div className="drop-here"><p><Tray />Drop to read them</p></div>}
    </div>
  )
}
