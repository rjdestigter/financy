import { Match, Result, Schema } from "effect"
import { AccountId, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { Assistance } from "../assistance/index.ts"
import { Biller } from "../billing/index.ts"
import { Budget } from "../budgeting/index.ts"
import { businessCalendar, DaysOff } from "../calendar/index.ts"
import { Importing } from "../importing/index.ts"
import { Investments } from "../investments/index.ts"
import { handle, Ledger, type LedgerCommand, type LedgerRefusal, RateScenario, settledCount } from "../ledger/index.ts"
import { Mortgage } from "../mortgage/index.ts"
import { Payroll } from "../payroll/index.ts"
import { Purchases } from "../purchases/index.ts"
import { RetirementPlan } from "../retirement/index.ts"
import {
  handleScheduling, Scheduling, type SchedulingCommand, type SchedulingFacts, type SchedulingRefusal
} from "../scheduling/index.ts"

const opt = Schema.optionalKey

/** The household's own choices. They travel with its file; what belongs to one computer is kept elsewhere. */
export const Preferences = Schema.Struct({
  lookAheadDays: Schema.Int,
  projectionMonths: Schema.Int,
  rateScenario: opt(RateScenario),
  setupPending: opt(Schema.Boolean),
  nextSteps: opt(Schema.Boolean),
  /** The account day-to-day spending leaves from. Missing: the app picks. */
  budgetAccount: opt(AccountId),
  importFromDownloads: opt(Schema.Boolean)
})
export type Preferences = typeof Preferences.Type

/** The version of the household's file this app writes. 6 brought the double-entry ledger. */
export const fileVersion = 6

/**
 * One household: everything the app knows, saved as one file. It's the root that keeps the parts together, and the unit
 * that's saved, backed up and undone. Each part belongs to its own domain, and only that domain changes it.
 */
export const Household = Schema.Struct({
  version: Schema.Literal(fileVersion),
  ledger: Ledger,
  scheduling: Scheduling,
  billing: Schema.Array(Biller),
  budget: Budget,
  importing: Importing,
  purchases: Purchases,
  payroll: Payroll,
  mortgage: opt(Mortgage),
  retirement: opt(RetirementPlan),
  investments: Investments,
  assistance: Assistance,
  daysOff: DaysOff,
  preferences: Preferences
})
export type Household = typeof Household.Type

/** What someone can ask of a household. Each part's commands go to that part: one door for screens and assistants. */
export type HouseholdCommand =
  | { readonly domain: "ledger"; readonly command: LedgerCommand }
  | { readonly domain: "scheduling"; readonly command: SchedulingCommand }
  /** All of them in order, or none. */
  | { readonly domain: "together"; readonly commands: ReadonlyArray<HouseholdCommand> }

export type HouseholdRefusal = LedgerRefusal | SchedulingRefusal

/** The mortgage keeps what's owed as of a day to work its payments out from, so a new balance for its account is its too. */
const mortgageAfter = (mortgage: Mortgage, c: LedgerCommand): Mortgage =>
  c.kind === "setKnownBalance" && c.account === mortgage.accountID
    ? { ...mortgage, balance: Money.negate(c.known.amount), balanceDate: c.known.day }
    : mortgage

const changeLedger = (h: Household, c: LedgerCommand): Result.Result<Household, LedgerRefusal> =>
  Result.map(handle(h.ledger, c), (ledger) => ({
    ...h, ledger, ...(h.mortgage ? { mortgage: mortgageAfter(h.mortgage, c) } : {})
  }))

export const jobsOf = (h: Pick<Household, "payroll">) => [h.payroll.main, ...(h.payroll.others ?? [])].filter((job) => job !== undefined)

/** The scheduled items a job pays into. */
export const paidByJobs = (h: Pick<Household, "payroll">): ReadonlySet<ScheduledItemId> =>
  new Set(jobsOf(h).flatMap((job) => (job.ruleID ? [job.ruleID] : [])))

/** What the rest of the household knows that says what can be done with a scheduled payment. */
export const schedulingFacts = (h: Household): SchedulingFacts => {
  const known = facts.get(h)
  if (known) return known
  const found = { calendar: businessCalendar(h.daysOff), matches: settledCount(h.ledger), paidByJob: paidByJobs(h) }
  facts.set(h, found)
  return found
}
/** A household never changes, so what it knows is found once: a list asks for each of its rows. */
const facts = new WeakMap<Household, SchedulingFacts>()

export const change = (h: Household, c: HouseholdCommand): Result.Result<Household, HouseholdRefusal> =>
  Match.value(c).pipe(
    Match.discriminatorsExhaustive("domain")({
      ledger: ({ command }): Result.Result<Household, HouseholdRefusal> => changeLedger(h, command),
      scheduling: ({ command }) =>
        Result.map(handleScheduling(h.scheduling, command, schedulingFacts(h)), (scheduling) => ({ ...h, scheduling })),
      together: ({ commands }) =>
        commands.reduce<Result.Result<Household, HouseholdRefusal>>((so, one) => Result.flatMap(so, (now) => change(now, one)), Result.succeed(h))
    })
  )
