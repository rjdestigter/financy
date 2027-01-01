import { Effect, Layer, ManagedRuntime, Result } from "effect"
import { StrictMode } from "react"
import { createRoot } from "react-dom/client"
import { createActor } from "xstate"
import { recordActivity } from "./application/activity/recording.ts"
import { openDesk } from "./application/assistant/desk.ts"
import { HouseholdRepository } from "./application/household-repository.ts"
import { FileUnreadable } from "./application/refusals.ts"
import { whatFollows } from "./application/what-follows.ts"
import { finishSaving, hasUnsaved, type Session, sessionMachine, type SessionSnapshot } from "./application/session.ts"
import { guessProvince } from "./contexts/calendar/index.ts"
import type { Household } from "./contexts/household/index.ts"
import { browserLines } from "./infrastructure/activity/browser-lines.ts"
import { activityIn } from "./infrastructure/activity/lines.ts"
import { textOf } from "./infrastructure/bank-file-text.ts"
import { browserFolder } from "./infrastructure/household-file/browser-folder.ts"
import { read, writeHousehold } from "./infrastructure/household-file/codec.ts"
import { Folder } from "./infrastructure/household-file/folder.ts"
import { fileRepository } from "./infrastructure/household-file/repository.ts"
import { browserPlanner } from "./infrastructure/planner/worker-planner.ts"
import { version } from "../package.json"
import { Days, type EntryId, dateFromMoment, momentFromDate } from "./shared-kernel/index.ts"
import { App } from "./ui/app.tsx"
import { showKeptAppearance } from "./ui/appearance.ts"
import { learnsRules } from "./ui/learns-rules.ts"
import type { Services } from "./ui/services.ts"
import "./ui/styles.css"

/* The one place where the parts are put together: the domain and its use cases, a folder to keep the file in, the window. */

const desktop = window.financyDesktop
const runtime = ManagedRuntime.make(
  fileRepository.pipe(Layer.provide(Folder.from(desktop ? { ...desktop.folder, alone: (work) => work() } : browserFolder())))
)
const using = <A, E>(work: (r: HouseholdRepository["Service"]) => Effect.Effect<A, E>): Promise<A> =>
  runtime.runPromise(Effect.flatMap(HouseholdRepository, work))

const newId = (): string => crypto.randomUUID().toUpperCase()
const fresh = () => ({ now: momentFromDate(new Date()), id: newId })

/** Checks and pictures open the app on a chosen day with `?today=2026-12-07`, on this computer only. */
const isLocal = location.protocol === "app:" || ["localhost", "127.0.0.1"].includes(location.hostname)
const chosenDay = isLocal ? Days.fromIso(new URLSearchParams(location.search).get("today") ?? "") : undefined
const localDay = (at: Date): Days.Day => Days.day(at.getFullYear(), at.getMonth() + 1, at.getDate())
const today = (): Days.Day => chosenDay ?? localDay(new Date())

/** Sees every change the session makes, as middleware would. */
const activity = recordActivity({ log: activityIn(desktop ? desktop.activity : browserLines()), fresh, isShared: !desktop })

const session: Session = createActor(sessionMachine, {
  inspect: (seen) => {
    if (seen.type === "@xstate.snapshot" && seen.actorRef === session) activity.take({ event: seen.event, snapshot: seen.snapshot as SessionSnapshot })
  },
  input: {
    open: () => using((r) => r.open),
    save: (household: Household) => using((r) => r.save(household)),
    putInPlace: (household: Household) => using((r) => r.putInPlace(household)),
    fileNow: () => using((r) => r.fileNow),
    whatFollows: (before: Household, after: Household) => whatFollows(before, after, today(), fresh())
  }
})
// On its own: what sees the first step looks for the session by its name, which it only has by now.
session.start()
/** What's past its time goes, also when nobody looks at the page. Not while the app is opening. */
setTimeout(activity.tidy, 20_000)

/** The desktop app waits for this before it closes the window, and asks first when something couldn't be saved. A field keeps what's typed once it's left. */
desktop?.beforeClosing(async () => {
  if (document.activeElement instanceof HTMLElement) document.activeElement.blur()
  const isSaved = await finishSaving(session)
  // The household is what the window waits for. The activity gets a moment.
  await Promise.race([activity.settled(), new Promise((resolve) => setTimeout(resolve, 1_000))])
  return isSaved
})

// A browser won't wait for a save, so it's started and the person is asked. It's usually done before they answer, but
// nothing says so: leaving anyway can lose the last change.
if (!desktop) {
  addEventListener("beforeunload", (e) => {
    if (!hasUnsaved(session.getSnapshot())) return
    session.send({ type: "saveNow" })
    e.preventDefault()
  })
}

/** Years of a busy account are a few megabytes. */
const largestStatement = 30_000_000

const timeOf = (at: Date): string => at.toLocaleTimeString("en-CA", { hour: "numeric", minute: "2-digit", hour12: true }).replace("a.m.", "AM").replace("p.m.", "PM")

const outside: Omit<Services, "assistants"> = {
  today,
  dayOf: (at) => localDay(dateFromMoment(at)),
  now: () => momentFromDate(new Date()),
  sayWhen: (at) => {
    const then = dateFromMoment(at)
    return `${Days.mediumDate(localDay(then))} at ${timeOf(then)}`
  },
  sayTime: (at) => timeOf(dateFromMoment(at)),
  newEntryId: () => newId() as EntryId,
  fresh,
  activity,
  readFile: async (file) => {
    try {
      const text = new TextDecoder("utf-8", { fatal: true }).decode(await file.arrayBuffer())
      return Result.map(read(text), (r) => r.household)
    } catch {
      return Result.fail(new FileUnreadable({ detail: "it isn't text" }))
    }
  },
  readText: async (file) => {
    try {
      return file.size > largestStatement ? undefined : textOf(new Uint8Array(await file.arrayBuffer()))
    } catch {
      return undefined
    }
  },
  writeFile: (household) => new Blob([writeHousehold(household)], { type: "application/json" }),
  copies: () => using((r) => r.copies),
  readCopy: async (name) => {
    const text = await using((r) => r.readCopy(name))
    return text === undefined ? undefined : new Blob([text], { type: "application/json" })
  },
  sample: async () => Result.getOrThrow(read((await import("./sample/household.json?raw")).default)).household,
  preferences: {
    read: (name) => {
      try {
        return localStorage.getItem(`financy.${name}`) ?? undefined
      } catch {
        return undefined
      }
    },
    write: (name, text) => {
      try {
        localStorage.setItem(`financy.${name}`, text)
      } catch {
        // A browser can refuse to keep anything. It's only for next time.
      }
    }
  },
  ...(desktop ? { documents: desktop.documents, downloads: desktop.downloads, wealthsimple: desktop.wealthsimple, whereKept: desktop.whereKept } : {}),
  planner: browserPlanner(),
  guessedProvince: () => guessProvince(Intl.DateTimeFormat().resolvedOptions().timeZone) ?? "AB",
  keptIn: desktop ? "in Financy's own folder on this computer" : "in this browser, on this computer",
  version
}

/** Assistants reach the app through a connector on this computer, so only the desktop app has a desk for them. */
const assistantsAt = ({ assistant, connecting, documents }: NonNullable<typeof desktop>): NonNullable<Services["assistants"]> => {
  const { dayOf, preferences, today } = outside
  const desk = openDesk({ session, fresh, today, dayOf, learnsRules: () => learnsRules(preferences), callForAttention: assistant.callForAttention, keepDocument: documents.keep })
  assistant.onTrouble((text) => session.send({ type: "tell", notice: { kind: "news", text } }))
  assistant.onAsked(desk.answer)
  return { desk, connecting }
}
const services: Services = { ...outside, ...(desktop ? { assistants: assistantsAt(desktop) } : {}) }

// Asks the browser not to clear the household away when it's short of space, or after weeks without a visit.
if (!desktop) void navigator.storage?.persist?.().catch(() => false)

showKeptAppearance(services.preferences)
createRoot(document.getElementById("app")!).render(
  <StrictMode><App session={session} services={services} /></StrictMode>
)
