import { useState } from "react"
import { Button, type PressEvent } from "react-aria-components"
import { undoneWords } from "../application/activity/recording.ts"
import { canRedo, canUndo } from "../application/session.ts"
import { Check, Close, Warning } from "./icons.tsx"
import type { Session, SessionSnapshot } from "./services.ts"
import { useSettled } from "./use-settled.ts"

/** Two clicks this close are one double click. */
const aDoubleClick = 500

export type PutAway = readonly [hidden: object | undefined, hide: (change: object) => void]
export const usePutAway = (): PutAway => useState<object>()

/** One place that says what just happened, with the way back while there is one. */
export const Banner = ({ offer, putAway: [hidden, setHidden], session, state }: {
  readonly session: Session; readonly state: SessionSnapshot
  /** The change that was dismissed, for every place that says it. */
  readonly putAway: PutAway
  /** What could be done next, after the last change. */
  readonly offer?: { readonly says: string; readonly onTake: () => void } | undefined
}) => {
  const { notice, told } = state.context
  // An assistant's change comes when it comes, also under a hand that's on its way to undo one's own.
  const isStep = told !== undefined && (told.isUndone || told.isRedone === true), isSettled = useSettled(told, isStep ? aDoubleClick : undefined), canPress = told?.step.run === undefined || isSettled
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
  // The plan says itself what's being tried, with its own way back.
  if (!told || told === hidden || (told.step.tries !== undefined && !(isStep && (told.isUndone || state.context.trial === undefined)))) return null
  // Right after one step back or on the buttons are others, where the one before was: a second click was meant for that.
  const { isUndone, step } = told, steps = (type: "redo" | "undo") => (e: PressEvent) => void ((!isStep || isSettled || e.pointerType === "keyboard") && session.send({ type }))
  return (
    <div className="banner" role="status">
      <Check />
      <span className="message">{isUndone ? undoneWords(step) : step.of}</span>
      {offer && <Button className="link" onPress={offer.onTake}>{offer.says}</Button>}
      {canUndo(state.context) && <Button className="link" isDisabled={!canPress && !isUndone} onPress={steps("undo")}>{isUndone ? "Undo another" : "Undo"}</Button>}
      {canRedo(state.context) && <Button className="link" onPress={steps("redo")}>Redo</Button>}
      <Button className="close" aria-label="Dismiss" onPress={() => setHidden(told)}><Close /></Button>
    </div>
  )
}
