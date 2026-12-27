import { type ReactNode, useEffect, useId, useLayoutEffect, useRef, useState } from "react"
import { Button } from "react-aria-components"
import { Minus, Plus } from "./icons.tsx"

/* A whole number that's changed by one at a time, such as an age, or by more, such as a week of days. */

/** Long enough to press a few times. What follows from it is worked out once. */
const settlesAfter = 350

/** What's shown at once, and saved when it's left alone for a moment. */
const useSettled = <T,>(value: T, save: (value: T) => void) => {
  const [shown, setShown] = useState({ there: value, now: value }), waiting = useRef<{ readonly value: T; readonly timer: ReturnType<typeof setTimeout> }>(undefined), latest = useRef(save)
  if (shown.there !== value) setShown({ there: value, now: value })
  useLayoutEffect(() => { latest.current = save })
  const settle = () => {
    const { current } = waiting
    if (!current) return
    clearTimeout(current.timer)
    waiting.current = undefined
    latest.current(current.value)
  }
  useEffect(() => () => settle(), [])
  const set = (now: T) => {
    if (waiting.current) clearTimeout(waiting.current.timer)
    waiting.current = { value: now, timer: setTimeout(settle, settlesAfter) }
    setShown({ there: value, now })
  }
  return { now: shown.now, set, settle }
}

export const Stepper = ({ hidesLabel = false, hint, label, least, most, onChange, say = String, step = 1, value }: {
  readonly label: string; readonly value: number; readonly least: number; readonly most: number
  readonly onChange: (value: number) => void; readonly say?: (value: number) => string; readonly hint?: ReactNode; readonly step?: number; readonly hidesLabel?: boolean
}) => {
  const { now, set, settle } = useSettled(value, onChange), id = useId(), by = step === 1 ? "one" : String(step), to = (n: number) => set(Math.min(Math.max(n, least), most))
  return (
    <div className="stepper">
      <span id={id} className={hidesLabel ? "unseen" : "label"}>{label}</span>
      <span
        className="steps" role="spinbutton" tabIndex={0} aria-labelledby={id} aria-valuenow={now} aria-valuemin={least} aria-valuemax={most} aria-valuetext={say(now)}
        onBlur={settle}
        onKeyDown={(e) => {
          const next = { ArrowUp: now + step, ArrowRight: now + step, ArrowDown: now - step, ArrowLeft: now - step, PageUp: now + 5 * step, PageDown: now - 5 * step, Home: least, End: most }[e.key]
          if (next === undefined) return
          e.preventDefault()
          to(next)
        }}
      >
        <Button excludeFromTabOrder className="step" aria-label={`${label}: ${by} less`} isDisabled={now <= least} onPress={() => to(now - step)}><Minus /></Button>
        <span className="number" aria-hidden="true">{say(now)}</span>
        <Button excludeFromTabOrder className="step" aria-label={`${label}: ${by} more`} isDisabled={now >= most} onPress={() => to(now + step)}><Plus /></Button>
      </span>
      {hint !== undefined && <span className="hint">{hint}</span>}
    </div>
  )
}
