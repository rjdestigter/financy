import { useEffect, useMemo, useRef, useState } from "react"
import { type CheckIn, checkIn, moveExtra, saysLeft } from "../application/budget/check-in.ts"
import type { Household } from "../contexts/household/index.ts"
import type { Account } from "../contexts/ledger/index.ts"
import { type Day, Days } from "../shared-kernel/index.ts"
import { send } from "./dealing.tsx"
import { type Session, useServices } from "./services.ts"

const name = "paydayHandled"

export interface PaydayNow {
  readonly now: CheckIn
  readonly onMove: (to: Account) => void
  readonly onLeave: () => void
  /** Without a word: it's back on the next payday. */
  readonly onHide: () => void
}

/** The check-in of the latest payday, until it's answered or hidden. Which one was is kept on this computer. */
export const useCheckIn = (household: Household, session: Session, today: Day): PaydayNow | undefined => {
  const { fresh, preferences } = useServices()
  const [handled, setHandled] = useState(() => Days.fromIso(preferences.read(name) ?? ""))
  /** The household before the move, which is what's there again when it's undone, and what was handled then. */
  const moved = useRef<{ readonly from: Household; readonly handled: Day | undefined }>(undefined)
  const handle = (payday: Day | undefined) => {
    preferences.write(name, payday === undefined ? "" : Days.toIso(payday))
    setHandled(payday)
  }
  useEffect(() => {
    if (moved.current?.from !== household) return
    handle(moved.current.handled)
    moved.current = undefined
  }, [household])
  const now = useMemo(() => checkIn(household, today, handled), [household, today, handled])
  return now && {
    now,
    onMove: (to) => {
      const why = send(session, moveExtra(household, now, to, fresh()))
      if (why !== undefined) return session.send({ type: "tell", notice: { kind: "problem", text: why } })
      moved.current = { from: household, handled }
      handle(now.payday)
    },
    onLeave: () => {
      handle(now.payday)
      session.send({ type: "tell", notice: { kind: "news", text: saysLeft(now) } })
    },
    onHide: () => handle(now.payday)
  }
}
