import { Result, Schema } from "effect"
import { AccountId, Money } from "../../shared-kernel/index.ts"
import { Assistance } from "../assistance/index.ts"
import { Biller } from "../billing/index.ts"
import { Budget } from "../budgeting/index.ts"
import { DaysOff } from "../calendar/index.ts"
import { Importing } from "../importing/index.ts"
import { Investments } from "../investments/index.ts"
import { handle, Ledger, type LedgerCommand, type LedgerRefusal, RateScenario } from "../ledger/index.ts"
import { Mortgage } from "../mortgage/index.ts"
import { Payroll } from "../payroll/index.ts"
import { Purchases } from "../purchases/index.ts"
import { RetirementPlan } from "../retirement/index.ts"
import { Scheduling } from "../scheduling/index.ts"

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
export type HouseholdCommand = { readonly domain: "ledger"; readonly command: LedgerCommand }

/** The mortgage keeps what's owed as of a day to work its payments out from, so a new balance for its account is its too. */
const mortgageAfter = (mortgage: Mortgage, c: LedgerCommand): Mortgage =>
  c.kind === "setKnownBalance" && c.account === mortgage.accountID
    ? { ...mortgage, balance: Money.negate(c.known.amount), balanceDate: c.known.day }
    : mortgage

export const change = (h: Household, c: HouseholdCommand): Result.Result<Household, LedgerRefusal> =>
  Result.map(handle(h.ledger, c.command), (ledger) => ({
    ...h, ledger, ...(h.mortgage ? { mortgage: mortgageAfter(h.mortgage, c.command) } : {})
  }))
