import type { PlanAnswer, PlanAsk, PlanAskKind } from "../../application/retirement/planner.ts"

/* What the window and the planner's workers send each other. */

export type ToWorker = PlanAsk
export type FromWorker = { readonly answer: PlanAnswer<PlanAskKind> } | { readonly failed: string }
