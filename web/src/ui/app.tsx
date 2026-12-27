import { useSelector } from "@xstate/react"
import { useEffect, useState } from "react"
import { recordWhatsDue } from "../application/dealing.ts"
import { receiptsAfter } from "../application/receipts.ts"
import { completeOldPlan } from "../application/retirement/starting.ts"
import { type Services, ServicesContext, type Session } from "./services.ts"
import { Refused } from "./refused.tsx"
import { SetupWithAssistant } from "./setup-assistant.tsx"
import { Setup } from "./setup.tsx"
import { Window } from "./window.tsx"

/** How often a file that isn't being changed here is checked for changes from elsewhere. */
const lookEvery = 5_000

const isBusyTyping = (): boolean =>
  document.querySelector("[role=dialog], [role=alertdialog]") !== null || document.activeElement instanceof HTMLInputElement

/** In a browser only while it can be seen. The desktop's menu bar can show a figure of it while the window is out of sight. */
const isSeen = (): boolean => document.visibilityState === "visible" || window.financyDesktop !== undefined

/** Records what's due of the items set to record themselves, and finds receipts their payments: when the app opens, after each change, and on a new day. */
const useKeepingUp = (session: Session, { fresh, today }: Services): void => {
  useEffect(() => {
    let last: { readonly household: unknown; readonly day: number } | undefined
    const keepUp = () => {
      // As it is now, so nothing is recorded twice.
      const now = session.getSnapshot(), { household } = now.context, day = today()
      if (!household || !now.matches("ready") || document.visibilityState !== "visible" || isBusyTyping()) return
      if (last?.household === household && last.day === day) return
      const due = recordWhatsDue(household, day, fresh())
      const follows = due ? undefined : completeOldPlan(household, day) ?? receiptsAfter(household, fresh())
      const event = due ? { type: "keepUp" as const, command: due.command, says: due.recorded > 0 ? due.says : undefined }
        : follows && { type: "keepUp" as const, command: follows.command }
      // While a save is failing it isn't taken, and is tried again later.
      if (event && !now.can(event)) return
      last = { household, day }
      if (event) session.send(event)
    }
    const timer = setInterval(keepUp, lookEvery)
    const changes = session.subscribe(keepUp)
    keepUp()
    return () => {
      clearInterval(timer)
      changes.unsubscribe()
    }
  }, [session, fresh, today])
}

/** Tells the session when the window is in front, or on its way out. */
const useWindowEvents = (session: Session): void => {
  useEffect(() => {
    const look = () => {
      if (isSeen() && !isBusyTyping()) session.send({ type: "look" })
    }
    const leave = () => {
      if (document.visibilityState === "hidden") session.send({ type: "saveNow" })
    }
    const saveNow = () => session.send({ type: "saveNow" })
    const timer = setInterval(look, lookEvery)
    addEventListener("focus", look)
    addEventListener("pagehide", saveNow)
    document.addEventListener("visibilitychange", leave)
    return () => {
      clearInterval(timer)
      removeEventListener("focus", look)
      removeEventListener("pagehide", saveNow)
      document.removeEventListener("visibilitychange", leave)
    }
  }, [session])
}

export const App = ({ services, session }: { readonly session: Session; readonly services: Services }) => {
  const state = useSelector(session, (s) => s)
  useWindowEvents(session)
  useKeepingUp(session, services)
  const { household, notice } = state.context
  const [startsAt, setStartsAt] = useState<"welcome" | "accounts">("welcome"), { assistants } = services
  const problem = notice?.kind === "problem" ? notice.text : undefined
  return (
    <ServicesContext value={services}>
      {state.matches("refused")
        ? <Refused session={session} problem={problem} />
        : household?.preferences.setupPending && assistants
        ? (
          <SetupWithAssistant
            assistants={assistants} household={household} session={session} state={state}
            onWizard={(at) => {
              setStartsAt(at)
              session.send({ type: "startOver" })
            }}
          />
        )
        : household
        ? <Window household={household} session={session} state={state} />
        // While what was set up is put in place too: if that fails, all of it is still here.
        : state.matches("welcome") || state.matches("adopting")
        ? <Setup startsAt={startsAt} session={session} problem={problem} isOpening={state.matches("adopting")} />
        : null}
    </ServicesContext>
  )
}
