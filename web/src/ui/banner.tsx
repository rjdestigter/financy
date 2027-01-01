import { useState } from "react"
import { Button } from "react-aria-components"
import { canUndo } from "../application/session.ts"
import { Check, Close, Warning } from "./icons.tsx"
import type { Session, SessionSnapshot } from "./services.ts"
import { useSettled } from "./use-settled.ts"

export type PutAway = readonly [hidden: object | undefined, hide: (change: object) => void]
export const usePutAway = (): PutAway => useState<object>()

/** One place that says what just happened, with the way back while there is one. */
export const Banner = ({ putAway: [hidden, setHidden], session, state }: {
  readonly session: Session; readonly state: SessionSnapshot
  /** The change that was dismissed, for every place that says it. */
  readonly putAway: PutAway
}) => {
  const { notice } = state.context
  const [last, setLast] = useState(state.context.undo)
  // An assistant's change comes when it comes, also under a hand that's on its way to undo one's own.
  const isSettled = useSettled(state.context.undo), canPress = state.context.undo?.run === undefined || isSettled
  // The words stay after Undo is withdrawn, until something replaces them.
  if (state.context.undo && state.context.undo !== last) setLast(state.context.undo)
  if (notice) {
    // A change that isn't saved keeps its notice, which has the only way to try again.
    const isUnsaved = state.matches({ ready: "unsaved" })
    return (
      <div className={`banner ${notice.kind}`} role="status">
        {notice.kind === "problem" ? <Warning /> : <Check />}
        <span className="message">{notice.text}</span>
        {isUnsaved
          ? <Button className="link" onPress={() => session.send({ type: "tryAgain" })}>Try again</Button>
          : <Button className="close" aria-label="Dismiss" onPress={() => session.send({ type: "putNoticeAway" })}><Close /></Button>}
      </div>
    )
  }
  if (!last || last === hidden) return null
  // Undone: there's nothing left to say.
  if (state.context.household === last.change.before) return null
  return (
    <div className="banner" role="status">
      <Check />
      <span className="message">{last.of}</span>
      {canUndo(state.context) && <Button className="link" isDisabled={!canPress} onPress={() => session.send({ type: "undo" })}>Undo</Button>}
      <Button className="close" aria-label="Dismiss" onPress={() => setHidden(last)}><Close /></Button>
    </div>
  )
}
