import { useSelector } from "@xstate/react"
import { useEffect } from "react"
import { type Services, ServicesContext, type Session } from "./services.ts"
import { Refused, Welcome } from "./welcome.tsx"
import { Window } from "./window.tsx"

/** How often a file that isn't being changed here is checked for changes from elsewhere. */
const lookEvery = 5_000

const isBusyTyping = (): boolean =>
  document.querySelector("[role=dialog]") !== null || document.activeElement instanceof HTMLInputElement

/** Tells the session when the window is in front, or on its way out. */
const useWindowEvents = (session: Session): void => {
  useEffect(() => {
    const look = () => {
      if (document.visibilityState === "visible" && !isBusyTyping()) session.send({ type: "look" })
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
  const { household, notice } = state.context
  const problem = notice?.kind === "problem" ? notice.text : undefined
  return (
    <ServicesContext value={services}>
      {state.matches("refused")
        ? <Refused session={session} problem={problem} />
        : household
        ? <Window household={household} session={session} state={state} />
        : state.matches("welcome")
        ? <Welcome session={session} problem={problem} />
        : null}
    </ServicesContext>
  )
}
