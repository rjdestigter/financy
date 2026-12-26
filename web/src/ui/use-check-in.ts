import { Result } from "effect"
import { useEffect, useEffectEvent, useMemo, useRef, useState } from "react"
import { type CheckIn, checkIn, isMoveUndone, moveExtra, saysLeft } from "../application/budget/check-in.ts"
import type { Household } from "../contexts/household/index.ts"
import type { Account } from "../contexts/ledger/index.ts"
import { type Day, Days, type ScheduledItemId } from "../shared-kernel/index.ts"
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
  /** The move that was planned last, and what was handled before it, which is so again once that's undone. */
  const moved = useRef<{ readonly planned: ScheduledItemId; readonly handled: Day | undefined }>(undefined)
  const handle = (payday: Day | undefined) => {
    preferences.write(name, payday === undefined ? "" : Days.toIso(payday))
    setHandled(payday)
  }
  const undone = useEffectEvent((from: Household, to: Household) => {
    if (!moved.current || !isMoveUndone(moved.current.planned, from, to)) return
    handle(moved.current.handled)
    moved.current = undefined
  })
  useEffect(() => {
    const on = session.on("undone", ({ from, to }) => undone(from, to))
    return () => on.unsubscribe()
  }, [session])
  const now = useMemo(() => checkIn(household, today, handled), [household, today, handled])
  return now && {
    now,
    onMove: (to) => {
      const move = moveExtra(household, now, to, fresh()), why = send(session, move)
      if (why !== undefined) return session.send({ type: "tell", notice: { kind: "problem", text: why } })
      if (Result.isSuccess(move)) moved.current = { planned: move.success.planned, handled }
      handle(now.payday)
    },
    onLeave: () => {
      handle(now.payday)
      session.send({ type: "tell", notice: { kind: "news", text: saysLeft(now) } })
    },
    onHide: () => handle(now.payday)
  }
}
