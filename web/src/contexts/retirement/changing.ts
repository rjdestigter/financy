import { Result, Schema } from "effect"
import { ageOn, type PlanIncome, type RetirementPlan } from "./plan.ts"

/* A household has one plan, or none. Its answers are kept together: what one means can hang on another. */

export type RetirementCommand =
  /** The plan as it is now: a new one, or this one changed. */
  | { readonly kind: "keepPlan"; readonly plan: RetirementPlan }
  | { readonly kind: "clearPlan" }

export class RetirementRefusal extends Schema.TaggedError<RetirementRefusal>()("RetirementRefusal", {
  reason: Schema.Literals(["badAge", "badAmount", "badShare", "noName"]),
  message: Schema.String
}) {}

/** The furthest age a plan can run to. */
export const oldestAge = 105

const refusal = (reason: RetirementRefusal["reason"], message: string): RetirementRefusal => new RetirementRefusal({ reason, message })
const isWithin = (n: number, least: number, most: number): boolean => Number.isFinite(n) && n >= least && n <= most

const problemWithIncome = ({ annual, fromAge, indexShare, name, toAge }: PlanIncome): RetirementRefusal | undefined =>
  name.trim() === "" ? refusal("noName", "Give the pension a name.")
    : annual < 0 ? refusal("badAmount", "An amount can't be less than zero.")
    : toAge !== undefined && toAge < fromAge ? refusal("badAge", `${name.trim()} can't end before it starts.`)
    : indexShare !== undefined && !isWithin(indexShare, 0, 1) ? refusal("badShare", "A pension can rise by none of inflation up to all of it.") : undefined

/** Whose CPP and OAS start when, yours or a partner's. */
const problemWithStarts = ({ cppStartAge, oasStartAge }: Pick<RetirementPlan, "cppStartAge" | "oasStartAge">): RetirementRefusal | undefined =>
  !isWithin(cppStartAge, 60, 70) ? refusal("badAge", "CPP starts between 60 and 70.")
    : !isWithin(oasStartAge, 65, 70) ? refusal("badAge", "Old Age Security starts between 65 and 70.") : undefined

/** Why a plan can't be one. */
export const problemWithPlan = (plan: RetirementPlan): RetirementRefusal | undefined => {
  const { birth, homeSale, inflation, lifeExpectancy, moves, partner, pensions, retireAge } = plan
  const incomes = [...pensions, ...(partner?.pensions ?? [])].map(problemWithIncome).find((p) => p !== undefined)
  return !isWithin(lifeExpectancy, 1, oldestAge) ? refusal("badAge", `A plan can run to ${oldestAge} at most.`)
    : !isWithin(retireAge, 1, oldestAge) ? refusal("badAge", "That isn't an age to stop working at.")
    : problemWithStarts(plan) ?? (partner && problemWithStarts(partner)) ?? incomes
      ?? (!isWithin(inflation, 0, 0.2) ? refusal("badShare", "Inflation is between 0% and 20% a year.")
        : homeSale && !isWithin(homeSale.sellingCosts, 0, 1) ? refusal("badShare", "Selling costs are a share of the price, up to all of it.")
        : homeSale && homeSale.rentMonthly < 0 ? refusal("badAmount", "Rent can't be less than zero.")
        : homeSale?.date !== undefined && ageOn(birth, homeSale.date) > oldestAge ? refusal("badAge", "The home has to be sold before the plan ends.")
        : moves && moves.cushion < 0 ? refusal("badAmount", "The comfortable amount can't be less than zero.") : undefined)
}

/** The plan there is after a command, or why it's refused. */
export const handleRetirement = (command: RetirementCommand): Result.Result<RetirementPlan | undefined, RetirementRefusal> => {
  if (command.kind === "clearPlan") return Result.succeed(undefined)
  const problem = problemWithPlan(command.plan)
  return problem ? Result.fail(problem) : Result.succeed(command.plan)
}
