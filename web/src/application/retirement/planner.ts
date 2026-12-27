import { Match, Result } from "effect"
import { type Outcome, type River, riverOf } from "../../contexts/forecast/index.ts"
import type { Household, HouseholdCommand } from "../../contexts/household/index.ts"
import { findAccount, type RateScenario } from "../../contexts/ledger/index.ts"
import type { AccountId, Cents, Day } from "../../shared-kernel/index.ts"
import type { Dealt, Fresh } from "../dealing.ts"
import { earliestStop, roomToSpend } from "./helpers.ts"
import { planOf } from "./plan-ahead.ts"
import { planView, type PlanView } from "./plan-view.ts"
import { answerTheRest, planForecast, previewOf, questionIn } from "./playing.ts"
import { type NewPlan, startPlan } from "./starting.ts"

/*
 * What the Plan screen asks that takes whole forecasts to answer, some of them many. Questions and answers are plain data, so
 * they can be worked out away from the screen.
 */

/** What an answer to the plan's question would do, and the years that would follow. */
export interface Foreseen {
  readonly account: AccountId
  readonly outcome: Outcome
  readonly river: River
}

/** Each thing that can be asked, with what's said back. */
interface Answers {
  readonly view: PlanView | undefined
  /** Of every account the open question offers. */
  readonly previews: ReadonlyArray<Foreseen>
  readonly rest: ReadonlyArray<HouseholdCommand>
  readonly room: Cents | undefined
  readonly stop: number | undefined
  readonly start: Dealt | { readonly refused: string }
}
export type PlanAskKind = keyof Answers
export type PlanAnswer<K extends PlanAskKind> = Answers[K]

interface About { readonly household: Household; readonly today: Day; readonly scenario: RateScenario }
export type PlanAsk =
  | (About & { readonly kind: Exclude<PlanAskKind, "start"> })
  | (Omit<About, "scenario"> & { readonly kind: "start"; readonly start: NewPlan })

/** Answers what's asked, in its own time. Asking is given up through the signal. */
export interface Planner {
  readonly ask: <A extends PlanAsk>(ask: A, signal: AbortSignal) => Promise<PlanAnswer<A["kind"]>>
}

const previews = ({ household: h, scenario, today }: About): ReadonlyArray<Foreseen> => {
  const plan = planOf(h), before = planForecast(h, today, scenario), question = before && questionIn(h, before)
  if (!plan || !question) return []
  return question.accounts.flatMap(({ id }) => {
    const chosen = findAccount(h.ledger, id), preview = chosen && previewOf(h, question, chosen, before, scenario)
    return preview ? [{ account: id, outcome: preview.outcome, river: riverOf(preview.forecast, plan, h.ledger.accounts) }] : []
  })
}

export const answerPlan = (ask: PlanAsk, id: Fresh["id"]): PlanAnswer<PlanAskKind> => Match.value(ask).pipe(Match.discriminatorsExhaustive("kind")({
  view: ({ household, scenario, today }) => planView(household, today, scenario),
  previews,
  rest: ({ household, scenario, today }) => answerTheRest(household, today, scenario, id),
  room: ({ household, scenario, today }) => roomToSpend(household, today, scenario),
  stop: ({ household, scenario, today }) => earliestStop(household, today, scenario),
  start: ({ household, start, today }): PlanAnswer<"start"> => Result.match(startPlan(household, start, today, { id }), { onFailure: ({ message }) => ({ refused: message }), onSuccess: (dealt) => dealt })
}))
