import { useEffect, useRef, useState } from "react"
import type { PlanAnswer, PlanAskKind } from "../application/retirement/planner.ts"
import type { Household } from "../contexts/household/index.ts"
import type { RateScenario } from "../contexts/ledger/index.ts"
import type { Day } from "../shared-kernel/index.ts"
import { useServices } from "./services.ts"

/*
 * What's worked out about a plan away from the window. An answer is kept for as long as its household is around, so going
 * back to one, or looking at it with other returns again, takes no time.
 */

type Kept = Exclude<PlanAskKind, "start">
const answers = new WeakMap<Household, Map<string, PlanAnswer<Kept>>>()

export interface WorkedOut<T> {
  /** The answer for the household as it is. Undefined while it's worked out. */
  readonly now: T | undefined
  /** The last one there was, to keep showing meanwhile. */
  readonly latest: T | undefined
  readonly problem: string | undefined
}

/** Asks for one thing about a household, again after each change. With no household nothing is asked. */
export const useWorkedOut = <K extends "view" | "previews">(kind: K, household: Household | undefined, today: Day, scenario: RateScenario): WorkedOut<PlanAnswer<K>> => {
  const { planner } = useServices(), key = `${kind}|${today}|${scenario}`
  const now = household && (answers.get(household)?.get(key) as PlanAnswer<K> | undefined)
  const [latest, setLatest] = useState(now), [problem, setProblem] = useState<{ readonly of: Household; readonly text: string }>(), [, setCount] = useState(0)
  if (now !== undefined && latest !== now) setLatest(() => now)
  useEffect(() => {
    if (!household || answers.get(household)?.has(key)) return
    const giveUp = new AbortController()
    planner.ask({ kind, household, today, scenario }, giveUp.signal).then((answer) => {
      answers.set(household, (answers.get(household) ?? new Map<string, PlanAnswer<Kept>>()).set(key, answer))
      setCount((n) => n + 1)
    }, (e: unknown) => {
      if (!giveUp.signal.aborted) setProblem({ of: household, text: e instanceof Error ? e.message : String(e) })
    })
    return () => giveUp.abort()
  }, [household, key, kind, planner, scenario, today])
  return { now, latest: now ?? latest, problem: problem?.of === household ? problem?.text : undefined }
}

/** Something longer that's asked for once, by a press. It's given up when what it was for changes, and its answer is dropped. */
export const useAskedFor = (stillFor: ReadonlyArray<unknown>) => {
  const [asked, setAsked] = useState<{ readonly what: string; readonly giveUp: AbortController }>(), running = useRef<AbortController>(undefined)
  useEffect(() => () => {
    running.current?.abort()
    running.current = undefined
    setAsked(undefined)
    // What it was asked about is all that ends it.
  }, stillFor)
  const askFor = <T,>(what: string, work: (signal: AbortSignal) => Promise<T>, then: (answer: T) => void, onProblem: (text: string) => void): void => {
    const giveUp = new AbortController()
    running.current?.abort()
    running.current = giveUp
    setAsked({ what, giveUp })
    const over = () => {
      if (running.current === giveUp) running.current = undefined
      setAsked((a) => (a?.giveUp === giveUp ? undefined : a))
    }
    work(giveUp.signal).then((answer) => {
      if (giveUp.signal.aborted) return
      over()
      then(answer)
    }, (e: unknown) => {
      if (giveUp.signal.aborted) return
      over()
      onProblem(e instanceof Error ? e.message : String(e))
    })
  }
  return { busyWith: asked?.what, askFor }
}
