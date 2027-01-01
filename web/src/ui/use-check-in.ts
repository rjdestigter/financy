import { Result } from "effect"
import { useEffect, useEffectEvent, useMemo, useRef, useState } from "react"
import { type CheckIn, checkIn, isMoveUndone, moveExtra, paidInto, saysLeft } from "../application/budget/check-in.ts"
import type { Household } from "../contexts/household/index.ts"
import type { Account } from "../contexts/ledger/index.ts"
import { type AccountId, type Day, Days, type ScheduledItemId } from "../shared-kernel/index.ts"
import { send } from "./dealing.tsx"
import { type Session, useServices } from "./services.ts"

/** One household's answer says nothing of another's, so it's kept by the account the pay goes into. */
const nameFor = (account: AccountId): string => `paydayHandled.${account}`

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
  const account = paidInto(household)?.id
  const [answered, setAnswered] = useState<ReadonlyMap<AccountId, Day | undefined>>(new Map())
  const kept = useMemo(() => (account === undefined ? undefined : Days.fromIso(preferences.read(nameFor(account)) ?? "")), [preferences, account])
  const handled = account !== undefined && answered.has(account) ? answered.get(account) : kept
  /** The move that was planned last, and what was handled before it, which is so again once that's undone. */
  const moved = useRef<{ readonly planned: ScheduledItemId; readonly account: AccountId; readonly payday: Day; readonly handled: Day | undefined }>(undefined)
  const handle = (of: AccountId, payday: Day | undefined) => {
    preferences.write(nameFor(of), payday === undefined ? "" : Days.toIso(payday))
    setAnswered((all) => new Map(all).set(of, payday))
  }
  /** Said after a move was planned, it stands, also when that move is undone. */
  const settle = (c: CheckIn) => {
    if (moved.current?.account === c.account.id) moved.current = undefined
    handle(c.account.id, c.payday)
  }
  const undone = useEffectEvent((from: Household, to: Household) => {
    if (!moved.current || !isMoveUndone(moved.current.planned, from, to)) return
    handle(moved.current.account, moved.current.handled)
  })
  /** Done again, it's answered again. */
  const redone = useEffectEvent((from: Household, to: Household) => {
    if (moved.current && isMoveUndone(moved.current.planned, to, from)) handle(moved.current.account, moved.current.payday)
  })
  useEffect(() => {
    const on = [session.on("undone", ({ from, to }) => undone(from, to)), session.on("redone", ({ from, to }) => redone(from, to))]
    return () => on.forEach((o) => o.unsubscribe())
  }, [session])
  const now = useMemo(() => checkIn(household, today, handled), [household, today, handled])
  return now && {
    now,
    onMove: (to) => {
      const move = moveExtra(household, now, to, fresh()), why = send(session, move)
      if (why !== undefined) return session.send({ type: "tell", notice: { kind: "problem", text: why } })
      // While another file is being opened nothing is changed, and it says so.
      if (Result.isFailure(move) || !session.getSnapshot().context.household?.scheduling.items.some((i) => i.id === move.success.planned)) return
      moved.current = { planned: move.success.planned, account: now.account.id, payday: now.payday, handled }
      handle(now.account.id, now.payday)
    },
    onLeave: () => {
      settle(now)
      session.send({ type: "tell", notice: { kind: "news", text: saysLeft(now) } })
    },
    onHide: () => settle(now)
  }
}
