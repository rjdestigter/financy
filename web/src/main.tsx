import { Effect, Layer, ManagedRuntime, Result } from "effect"
import { StrictMode } from "react"
import { createRoot } from "react-dom/client"
import { createActor } from "xstate"
import { HouseholdRepository } from "./application/household-repository.ts"
import { FileUnreadable } from "./application/refusals.ts"
import { sessionMachine } from "./application/session.ts"
import type { Household } from "./contexts/household/index.ts"
import { browserFolder } from "./infrastructure/household-file/browser-folder.ts"
import { read, writeHousehold } from "./infrastructure/household-file/codec.ts"
import { Folder } from "./infrastructure/household-file/folder.ts"
import { fileRepository } from "./infrastructure/household-file/repository.ts"
import { Days, type EntryId, momentFromDate } from "./shared-kernel/index.ts"
import { App } from "./ui/app.tsx"
import type { Services } from "./ui/services.ts"
import "./ui/styles.css"

/* The one place where the parts are put together: the domain and its use cases, a folder to keep the file in, the window. */

const desktop = window.financyDesktop
const runtime = ManagedRuntime.make(
  fileRepository.pipe(Layer.provide(Folder.from(desktop ? { ...desktop.folder, alone: (work) => work() } : browserFolder())))
)
const using = <A, E>(work: (r: HouseholdRepository["Service"]) => Effect.Effect<A, E>): Promise<A> =>
  runtime.runPromise(Effect.flatMap(HouseholdRepository, work))

const session = createActor(sessionMachine, {
  input: {
    open: () => using((r) => r.open),
    save: (household: Household) => using((r) => r.save(household)),
    putInPlace: (household: Household) => using((r) => r.putInPlace(household)),
    changedElsewhere: () => using((r) => r.changedElsewhere)
  }
}).start()

/** The desktop app waits for this before it closes the window. */
desktop?.beforeClosing(() =>
  new Promise((resolve) => {
    session.send({ type: "saveNow" })
    const isDone = () => {
      const s = session.getSnapshot()
      return !s.matches({ ready: "waiting" }) && !s.matches({ ready: "saving" })
    }
    if (isDone()) return resolve()
    const watching = session.subscribe(() => {
      session.send({ type: "saveNow" })
      if (!isDone()) return
      watching.unsubscribe()
      resolve()
    })
  })
)

/** Checks and pictures open the app on a chosen day with `?today=2026-12-07`. */
const chosenDay = Days.fromIso(new URLSearchParams(location.search).get("today") ?? "")

const services: Services = {
  today: () => {
    const now = new Date()
    return chosenDay ?? Days.day(now.getFullYear(), now.getMonth() + 1, now.getDate())
  },
  now: () => momentFromDate(new Date()),
  newEntryId: () => crypto.randomUUID().toUpperCase() as EntryId,
  readFile: async (file) => {
    try {
      const text = new TextDecoder("utf-8", { fatal: true }).decode(await file.arrayBuffer())
      return Result.map(read(text), (r) => r.household)
    } catch {
      return Result.fail(new FileUnreadable({ detail: "it isn't text" }))
    }
  },
  writeFile: (household) => new Blob([writeHousehold(household)], { type: "application/json" }),
  sample: async () => Result.getOrThrow(read((await import("./sample/household.json?raw")).default)).household,
  keptIn: desktop ? "in Financy's own folder on this computer" : "in this browser, on this computer"
}

// Asks the browser not to clear the household away when it's short of space, or after weeks without a visit.
if (!desktop) void navigator.storage?.persist?.().catch(() => false)

createRoot(document.getElementById("app")!).render(
  <StrictMode><App session={session} services={services} /></StrictMode>
)
