import { useCallback, useEffect, useEffectEvent, useRef, useState } from "react"
import { connect, disconnect, isOurs, takeSync } from "../application/investments/sync.ts"
import { type SignedIn, type Wealthsimple, whatToRead } from "../application/investments/wealthsimple.ts"
import type { Household, HouseholdCommand } from "../contexts/household/index.ts"
import { isDue } from "../contexts/investments/index.ts"
import { send } from "./dealing.tsx"
import { type Session, useServices } from "./services.ts"

/* The sign-in at Wealthsimple and its syncs, for as long as the window is open. */

export interface AtWealthsimpleNow {
  /** Missing where there's no signing in, which is anywhere but in the desktop app. */
  readonly door: Wealthsimple | undefined
  readonly signedIn: SignedIn | undefined
  /** Whether the sign-in is this household's, and not one that was here before. */
  readonly isOurs: boolean
  readonly isSyncing: boolean
  readonly problem: string | undefined
  readonly onSync: () => void
  /** Makes a sign-in this household's, and syncs. */
  readonly onSignedIn: (as: SignedIn) => void
  readonly onSignOut: () => void
}

/** Someone is in the middle of something. */
const isBusy = (): boolean => document.querySelector("[role=dialog], [role=alertdialog]") !== null
const lookAgainIn = 500

export const useWealthsimple = (session: Session, household: Household): AtWealthsimpleNow => {
  const { fresh, now, today, wealthsimple: door } = useServices()
  const [signedIn, setSignedIn] = useState<SignedIn>(), [isSyncing, setSyncing] = useState(false), [problem, setProblem] = useState<string>()
  /** When a sync was last begun, so one that fails or is undone isn't begun over and over. */
  const begun = useRef<{ readonly of: string; readonly at: ReturnType<typeof now> }>(undefined), isReading = useRef(false)

  const sync = useCallback(async (as: SignedIn, isAsked: boolean): Promise<void> => {
    const here = () => session.getSnapshot(), { household: h, opened } = here().context
    const isUnsaved = (): boolean => here().matches({ ready: "unsaved" })
    if (!door || !h || isReading.current || !isOurs(h, as) || (!isAsked && isUnsaved())) return
    isReading.current = true
    begun.current = { of: as.signIn, at: now() }
    setSyncing(true)
    setProblem(undefined)
    const fail = (why: string): void => {
      setProblem(why)
      session.send({ type: "tell", notice: { kind: "problem", text: `Wealthsimple sync didn't finish: ${why}` } })
    }
    const isHere = (): boolean => { const { household: h, opened: now } = here().context; return h !== undefined && now === opened && isOurs(h, as) }
    /** Not in the middle of what someone's doing, unless they asked. */
    const mayTake = (): boolean => (isAsked ? here().matches("ready") : here().matches({ ready: "saved" }) && !isBusy())
    try {
      const answer = await door.read(whatToRead(h.investments.wealthsimple, today()))
      while (isHere() && !mayTake()) {
        // The banner says that saving didn't work, so this doesn't take its place.
        if (!isAsked && isUnsaved()) return setProblem("The last changes aren't saved yet. Sync again once they are.")
        await new Promise((done) => setTimeout(done, lookAgainIn))
      }
      // For the household that asked, as it is by now.
      const { household: current } = here().context
      if (!current || !isHere()) return
      if (!answer.isDone) {
        if (answer.why === "signedOut") setSignedIn(await door.signedIn())
        return fail(answer.message)
      }
      const dealt = takeSync(current, answer.value, today(), fresh())
      if (isAsked) {
        const refused = send(session, dealt)
        if (refused !== undefined) fail(refused)
      } else if (dealt._tag === "Success") session.send({ type: "keepUp", ...dealt.success })
      else fail(dealt.failure.message)
    } catch (e) {
      fail(e instanceof Error ? e.message : "Something went wrong.")
    } finally {
      isReading.current = false
      setSyncing(false)
    }
  }, [door, fresh, now, session, today])

  const syncIfDue = useEffectEvent((as: SignedIn | undefined) => {
    const { household: h } = session.getSnapshot().context, last = begun.current
    if (!as || !h || document.visibilityState !== "visible" || !isDue(h.investments.wealthsimple, now())) return
    if (last?.of === as.signIn && !isDue({ accounts: [], throughPayroll: [], tax: [], lastSync: last.at }, now())) return
    void sync(as, false)
  })
  const isThis = isOurs(household, signedIn)
  /** Asked for, so it's done too when the last save didn't work. By itself it isn't worth an Undo. */
  const keep = (command: HouseholdCommand, says: string): void =>
    session.send(session.getSnapshot().matches({ ready: "unsaved" }) ? { type: "change", command, says } : { type: "keepUp", command })
  useEffect(() => {
    if (!door) return
    let isGone = false
    void door.signedIn().then((as) => { if (!isGone) setSignedIn(as) }, () => undefined)
    return () => { isGone = true }
  }, [door])
  // When the app opens, and when someone comes back to it hours later.
  useEffect(() => {
    if (!isThis) return
    const look = () => syncIfDue(signedIn)
    look()
    addEventListener("focus", look)
    return () => removeEventListener("focus", look)
  }, [isThis, signedIn])

  return {
    door, signedIn, isOurs: isThis, isSyncing, problem,
    onSync: () => { if (signedIn) void sync(signedIn, true) },
    onSignedIn: (as) => {
      setSignedIn(as)
      keep(connect(as), "This household syncs with Wealthsimple now.")
      void sync(as, true)
    },
    onSignOut: () => {
      const { opened } = session.getSnapshot().context
      void door?.signOut().then(() => {
        setSignedIn(undefined)
        setProblem(undefined)
        const { household: h, opened: now } = session.getSnapshot().context
        // Another one that was opened meanwhile isn't signed out.
        if (now === opened && h?.investments.wealthsimple) keep(disconnect, "Signed out of Wealthsimple.")
      }, (e: unknown) => setProblem(e instanceof Error ? e.message : "Financy couldn't sign out. Try again."))
    }
  }
}
