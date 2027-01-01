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
  /** The moves that were planned, and what was handled before each, which is so again once that one is undone. */
  const moved = useRef<ReadonlyArray<{ readonly planned: ScheduledItemId; readonly account: AccountId; readonly payday: Day; readonly handled: Day | undefined }>>([])
  const handle = (of: AccountId, payday: Day | undefined) => {
    preferences.write(nameFor(of), payday === undefined ? "" : Days.toIso(payday))
    setAnswered((all) => new Map(all).set(of, payday))
  }
  /** Said after a move was planned, it stands, also when that move is undone. */
  const settle = (c: CheckIn) => {
    moved.current = moved.current.filter((m) => m.account !== c.account.id)
    handle(c.account.id, c.payday)
  }
  /** Undone, the payday isn't answered any more, and done again it is. Going to another household and back is the same. */
  const stepped = useEffectEvent(({ from, to }: { readonly from: Household; readonly to: Household }) => {
    for (const m of moved.current) {
      if (isMoveUndone(m.planned, from, to)) handle(m.account, m.handled)
      if (isMoveUndone(m.planned, to, from)) handle(m.account, m.payday)
    }
  })
  useEffect(() => {
    const on = [session.on("undone", (s) => stepped(s)), session.on("redone", (s) => stepped(s))]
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
      moved.current = [...moved.current, { planned: move.success.planned, account: now.account.id, payday: now.payday, handled }]
      handle(now.account.id, now.payday)
    },
    onLeave: () => {
      settle(now)
      session.send({ type: "tell", notice: { kind: "news", text: saysLeft(now) } })
    },
    onHide: () => settle(now)
  }
}
