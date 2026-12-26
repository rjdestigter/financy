import { answerPlan } from "../../application/retirement/planner.ts"
import type { FromWorker, ToWorker } from "./messages.ts"

/* Works out what's asked of the planner, one thing at a time, away from the window. */

const answerTo = (ask: ToWorker): FromWorker => {
  try {
    return { answer: answerPlan(ask, () => crypto.randomUUID().toUpperCase()) }
  } catch (e) {
    return { failed: e instanceof Error ? e.message : String(e) }
  }
}

addEventListener("message", ({ data }: MessageEvent<ToWorker>) => postMessage(answerTo(data)))
