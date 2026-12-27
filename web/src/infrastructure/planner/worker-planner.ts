import type { PlanAnswer, PlanAsk, Planner } from "../../application/retirement/planner.ts"
import type { FromWorker, ToWorker } from "./messages.ts"

/*
 * Answers what the planner is asked with a few workers, each busy with one thing at a time. What's no longer wanted is
 * dropped: when it's being worked out, by ending its worker.
 */

/** The part of a browser's worker that's used here. */
export interface PlanWorker {
  onmessage: ((e: { readonly data: FromWorker }) => void) | null
  onerror: ((e: { readonly message?: string }) => void) | null
  readonly postMessage: (ask: ToWorker) => void
  readonly terminate: () => void
}

interface Waiting {
  readonly ask: PlanAsk
  readonly signal: AbortSignal
  readonly onDone: (worker: PlanWorker, said: FromWorker) => void
  readonly onStarted: (worker: PlanWorker) => void
  readonly onRefused: (cause: unknown) => void
}

export const workerPlanner = (makeWorker: () => PlanWorker, most: number): Planner => {
  const waiting: Array<Waiting> = [], idle: Array<PlanWorker> = []
  let busy = 0

  /** A browser can refuse to start one. */
  const started = (one: Waiting): PlanWorker | undefined => {
    try {
      return makeWorker()
    } catch (cause) {
      one.onRefused(cause)
      return undefined
    }
  }

  const next = (): void => {
    if (busy >= most) return
    const one = waiting.shift()
    if (!one) return
    const worker = idle.pop() ?? started(one)
    if (!worker) return next()
    busy += 1
    one.onStarted(worker)
    worker.onmessage = ({ data }) => one.onDone(worker, data)
    worker.onerror = ({ message }) => one.onDone(worker, { failed: message ?? "The planner stopped." })
    worker.postMessage(one.ask)
    next()
  }

  const ask = <A extends PlanAsk>(ask: A, signal: AbortSignal): Promise<PlanAnswer<A["kind"]>> => new Promise((resolve, reject) => {
    let on: PlanWorker | undefined
    const leave = (keep: PlanWorker | undefined): void => {
      signal.removeEventListener("abort", giveUp)
      busy -= 1
      if (keep) idle.push(keep)
      next()
    }
    const mine: Waiting = {
      ask, signal,
      onStarted: (worker) => { on = worker },
      onRefused: (cause) => {
        signal.removeEventListener("abort", giveUp)
        reject(cause instanceof Error ? cause : new Error("The planner couldn't start.", { cause }))
      },
      onDone: (worker, said) => {
        if ("failed" in said) {
          worker.terminate()
          leave(undefined)
          reject(new Error(said.failed))
        } else {
          leave(worker)
          resolve(said.answer as PlanAnswer<A["kind"]>)
        }
      }
    }
    const giveUp = (): void => {
      reject(signal.reason)
      if (on) {
        on.terminate()
        leave(undefined)
      } else waiting.splice(waiting.indexOf(mine), 1)
    }
    if (signal.aborted) return reject(signal.reason)
    signal.addEventListener("abort", giveUp, { once: true })
    waiting.push(mine)
    // What's given up in the same breath never starts.
    queueMicrotask(next)
  })
  return { ask }
}

/** One processor is left to the window. */
export const browserPlanner = (): Planner =>
  workerPlanner(() => new Worker(new URL("./worker.ts", import.meta.url), { type: "module" }) as PlanWorker, Math.max(1, Math.min(4, navigator.hardwareConcurrency - 1)))
