import { Match, Result, Schema } from "effect"
import { AccountId, type CategoryId, type Day, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import { Assistance, type AssistanceCommand, handleAssistance } from "../assistance/index.ts"
import { Biller, type BillingCommand, type BillingRefusal, handleBilling, refiledBilling, renewedBy, withoutBillers } from "../billing/index.ts"
import { Budget, type BudgetingCommand, type BudgetingRefusal, handleBudgeting, mergedPlans, withoutPlanOf } from "../budgeting/index.ts"
import { businessCalendar, type CalendarKind, DaysOff, type Province, withHoliday } from "../calendar/index.ts"
import { handleImporting, Importing, type ImportingCommand, refiledRules, withoutAccountIn } from "../importing/index.ts"
import { handleInvestments, Investments, type InvestmentsCommand, type InvestmentsRefusal, withoutAccountLinked } from "../investments/index.ts"
import { findAccount, handle, Ledger, type LedgerCommand, LedgerRefusal, RateScenario, register, settledBy, settledCount, type SettledRow, settledRows } from "../ledger/index.ts"
import { handleMortgage, Mortgage, type MortgageCommand, type MortgageRefusal, withBalance } from "../mortgage/index.ts"
import { handlePayroll, type Job, jobsIn, Payroll, type PayrollCommand, type PayrollRefusal, withoutRrspAccount } from "../payroll/index.ts"
import { type CatalogueRefusal, handlePurchases, Purchases, type PurchasesCommand, refiledCatalogue } from "../purchases/index.ts"
import { handleRetirement, planWithoutAccount, type RetirementCommand, RetirementPlan, type RetirementRefusal } from "../retirement/index.ts"
import {
  afterDaysOff, changeDates, type DatesChanged, handleScheduling, refiledItems, type ScheduledItem, Scheduling, type SchedulingCommand, type SchedulingFacts, type SchedulingRefusal
} from "../scheduling/index.ts"
import { budgetFacts } from "./budget-facts.ts"
import { whyAccountStays, whyCategoryStays } from "./in-use.ts"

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

export type PreferencesCommand =
  /** Whether bank files that match an account are taken from Downloads. */
  | { readonly kind: "setImportFromDownloads"; readonly isOn: boolean }
  /** What's left to do after setting up, on Overview or put away. */
  | { readonly kind: "showNextSteps"; readonly isOn: boolean }
  /** The account day-to-day spending leaves from. */
  | { readonly kind: "setBudgetAccount"; readonly account: AccountId }
  /** The person has looked at what the first-run setup made, and goes on from there. */
  | { readonly kind: "finishSetup" }
  /** Which returns every forecast uses. */
  | { readonly kind: "chooseReturns"; readonly scenario: RateScenario }
  /** How many days ahead low balances are looked for, or how many months the everyday forecast runs. */
  | { readonly kind: "lookAhead"; readonly days: number }
  | { readonly kind: "forecastMonths"; readonly months: number }

/** How far the app can look for low balances, and forecast. */
export const lookAheadRange = { least: 14, most: 180, step: 7 } as const
export const forecastMonthsRange = { least: 3, most: 36 } as const
const within = (n: number, { least, most }: { readonly least: number; readonly most: number }): number => Math.min(Math.max(Math.round(n), least), most)

const changePreferences = (preferences: Preferences, command: PreferencesCommand): Preferences => {
  if (command.kind === "setBudgetAccount") return { ...preferences, budgetAccount: command.account }
  if (command.kind === "chooseReturns") return { ...preferences, rateScenario: command.scenario }
  if (command.kind === "lookAhead") return { ...preferences, lookAheadDays: within(command.days, lookAheadRange) }
  if (command.kind === "forecastMonths") return { ...preferences, projectionMonths: within(command.months, forecastMonthsRange) }
  if (command.kind === "finishSetup") {
    const { setupPending: _, ...others } = preferences
    return { ...others, nextSteps: true }
  }
  const { importFromDownloads, nextSteps, ...others } = preferences, { isOn, kind } = command
  const takes = kind === "setImportFromDownloads" ? isOn : importFromDownloads === true, shows = kind === "showNextSteps" ? isOn : nextSteps === true
  return { ...others, ...(takes ? { importFromDownloads: true } : {}), ...(shows ? { nextSteps: true } : {}) }
}

/** Where the household lives, which its holidays and its pay follow. */
export type DaysOffCommand = { readonly today: Day } & (
  | { readonly kind: "setProvince"; readonly province: Province }
  /** Whether banks close, or pay isn't deposited, on a holiday. */
  | { readonly kind: "setHoliday"; readonly holiday: string; readonly who: CalendarKind; readonly isOff: boolean }
)

/** What someone can ask of a household. Each part's commands go to that part: one door for screens and assistants. */
export type HouseholdCommand =
  | { readonly domain: "ledger"; readonly command: LedgerCommand }
  | { readonly domain: "scheduling"; readonly command: SchedulingCommand }
  | { readonly domain: "billing"; readonly command: BillingCommand }
  | { readonly domain: "budgeting"; readonly command: BudgetingCommand }
  | { readonly domain: "payroll"; readonly command: PayrollCommand }
  | { readonly domain: "mortgage"; readonly command: MortgageCommand }
  | { readonly domain: "retirement"; readonly command: RetirementCommand }
  | { readonly domain: "investments"; readonly command: InvestmentsCommand }
  | { readonly domain: "importing"; readonly command: ImportingCommand }
  | { readonly domain: "purchases"; readonly command: PurchasesCommand }
  | { readonly domain: "preferences"; readonly command: PreferencesCommand }
  | { readonly domain: "assistance"; readonly command: AssistanceCommand }
  | { readonly domain: "daysOff"; readonly command: DaysOffCommand }
  /** The plan and everything scheduled, as they were. */
  | { readonly domain: "planned"; readonly was: Planned }
  /** All of them in order, or none. */
  | { readonly domain: "together"; readonly commands: ReadonlyArray<HouseholdCommand> }

export type HouseholdRefusal = LedgerRefusal | SchedulingRefusal | CatalogueRefusal | BillingRefusal | BudgetingRefusal | PayrollRefusal | MortgageRefusal | RetirementRefusal | InvestmentsRefusal

/** The mortgage keeps what's owed as of a day to work its payments out from, so a new balance for its account is its too. */
const mortgageAfter = (h: Household, mortgage: Mortgage, c: LedgerCommand): Mortgage =>
  c.kind === "setKnownBalance" && c.account === mortgage.accountID
    ? withBalance(mortgage, { balance: Money.negate(c.known.amount), day: c.known.day }, businessCalendar(h.daysOff))
    : mortgage

/** Everything filed under one category goes under another, in every part. */
const mergedInto = (h: Household, from: CategoryId, into: CategoryId): Household => ({
  ...h, scheduling: refiledItems(h.scheduling, from, into), billing: refiledBilling(h.billing, from, into), budget: mergedPlans(h.budget, from, into),
  importing: refiledRules(h.importing, from, into), purchases: { ...h.purchases, ...(h.purchases.catalogue ? { catalogue: refiledCatalogue(h.purchases.catalogue, from, into) } : {}) }
})

/** The household without what the other parts keep of an account. */
const withoutAccount = ({ preferences: { budgetAccount, ...preferences }, retirement, ...h }: Household, id: AccountId): Household => ({
  ...h, importing: withoutAccountIn(h.importing, id), investments: withoutAccountLinked(h.investments, id), payroll: withoutRrspAccount(h.payroll, id),
  preferences: { ...preferences, ...(budgetAccount === undefined || budgetAccount === id ? {} : { budgetAccount }) },
  ...(retirement ? { retirement: planWithoutAccount(retirement, id) } : {})
})

/** Why the other parts of the household can't do with a change to the ledger. */
const whyNot = (h: Household, c: LedgerCommand): string | undefined =>
  c.kind === "removeCategory" ? whyCategoryStays(h, c.category)
    : c.kind === "removeAccount" ? whyAccountStays(h, c.account)
    : c.kind === "describeAccount" && c.account === h.mortgage?.accountID && c.details.kind !== undefined && c.details.kind !== findAccount(h.ledger, c.account)?.kind
    ? "It's your mortgage's account, so its kind stays." : undefined

/** The other parts, once the ledger has changed. */
const keepingUpWith = (h: Household, c: LedgerCommand): Household =>
  c.kind === "mergeCategory" ? mergedInto(h, c.category, c.into)
    // What a breakdown that was removed had there isn't seen anywhere, so it doesn't keep a category.
    : c.kind === "removeCategory" ? { ...h, budget: withoutPlanOf(h.budget, c.category), billing: refiledBilling(h.billing, c.category, undefined) }
    : c.kind === "removeAccount" ? withoutAccount(h, c.account)
    : h

const changeLedger = (h: Household, c: LedgerCommand): Result.Result<Household, LedgerRefusal> => {
  const why = whyNot(h, c)
  return why !== undefined ? Result.fail(new LedgerRefusal({ reason: "inUse", message: why })) : Result.map(handle(h.ledger, c), (ledger) => keepingUpWith({
    ...h, ledger, ...(h.mortgage ? { mortgage: mortgageAfter(h, h.mortgage, c) } : {})
  }, c))
}

export const jobsOf = (h: Pick<Household, "payroll">): ReadonlyArray<Job> => jobsIn(h.payroll)

/** The scheduled items a job pays into. */
export const paidByJobs = (h: Pick<Household, "payroll">): ReadonlySet<ScheduledItemId> =>
  new Set(jobsOf(h).flatMap((job) => (job.ruleID ? [job.ruleID] : [])))

/** What the rest of the household knows that says what can be done with a scheduled payment. */
export const schedulingFacts = (h: Household): SchedulingFacts => {
  const known = facts.get(h)
  if (known) return known
  const found: SchedulingFacts = {
    calendar: businessCalendar(h.daysOff), matches: settledCount(h.ledger), matchesOf: (item) => settledBy(h.ledger, item), paidByJob: paidByJobs(h),
    paidByMortgage: new Set(h.mortgage ? [h.mortgage.paymentRuleID, ...h.mortgage.extras.map((e) => e.id)] : []),
    accounts: new Set(h.ledger.accounts.map((a) => a.id)), categories: new Set(h.ledger.categories.map((c) => c.id))
  }
  facts.set(h, found)
  return found
}
/** A household never changes, so what it knows is found once: a list asks for each of its rows. */
const facts = new WeakMap<Household, SchedulingFacts>()

/** What a change to what's scheduled asks of the ledger: the entries that stood for payments keep up with them. */
const ledgerAfter = (h: Household, c: SchedulingCommand, gone: ReadonlyArray<ScheduledItemId>): Result.Result<Ledger, HouseholdRefusal> => {
  if (gone.length > 0) return handle(h.ledger, { kind: "freeSettled", items: gone })
  const item = c.kind === "changeDates" ? h.scheduling.items.find((i) => i.id === c.item) : undefined
  return c.kind !== "changeDates" || !item ? Result.succeed(h.ledger)
    : Result.flatMap(changeDates(item, c, schedulingFacts(h)), ({ restated }): Result.Result<Ledger, HouseholdRefusal> =>
      handle(h.ledger, { kind: "restateSettled", item: item.id, entries: restated }))
}

const changeScheduling = (h: Household, c: SchedulingCommand): Result.Result<Household, HouseholdRefusal> =>
  Result.flatMap(handleScheduling(h.scheduling, c, schedulingFacts(h)), (scheduling) => {
    const left = new Set(scheduling.items.map((i) => i.id)), gone = h.scheduling.items.flatMap((i) => (left.has(i.id) ? [] : [i.id]))
    return Result.map(ledgerAfter(h, c, gone), (ledger): Household => ({ ...h, scheduling, ledger, billing: gone.length > 0 ? withoutBillers(h.billing, gone) : h.billing }))
  })

/** What each item's payments keep up with when the household's days off become others, for those that do. */
export const itemsAfterDaysOff = (h: Household, c: DaysOffCommand): ReadonlyArray<DatesChanged> => {
  const now = { ...h, daysOff: daysOffAfter(h.daysOff, c) }, facts = schedulingFacts(now), before = businessCalendar(h.daysOff)
  return h.scheduling.items.map((i) => afterDaysOff(i, c.today, facts, before))
}
const daysOffAfter = (off: DaysOff, c: DaysOffCommand): DaysOff => (c.kind === "setProvince" ? { ...off, province: c.province } : withHoliday(off, c.holiday, c.who, c.isOff))

/** This month's pay, received on its last business day, is still this month's when that's another day now. */
const changeDaysOff = (h: Household, c: DaysOffCommand): Result.Result<Household, HouseholdRefusal> => {
  const items = itemsAfterDaysOff(h, c), now: Household = { ...h, daysOff: daysOffAfter(h.daysOff, c), scheduling: { ...h.scheduling, items: items.map((i) => i.item) } }
  return items.reduce<Result.Result<Household, HouseholdRefusal>>((so, { item, restated }) => restated.length === 0 ? so : Result.flatMap(so, (h) =>
    Result.map(handle(h.ledger, { kind: "restateSettled", item: item.id, entries: restated }), (ledger) => ({ ...h, ledger }))), Result.succeed(now))
}

/** The household with an item's payments on the day its newest bill says a term starts. */
const withRenewal = (h: Household, c: BillingCommand): Result.Result<Household, HouseholdRefusal> => {
  const item = h.scheduling.items.find((i) => i.id === c.item), received = h.billing.find((b) => b.item === c.item)?.received ?? []
  const schedule = c.kind === "keepBill" && item ? renewedBy(c.bill, received, item.schedule, businessCalendar(h.daysOff)) : undefined
  return c.kind !== "keepBill" || c.movesPayments === undefined || !schedule ? Result.succeed(h) : changeScheduling(h, { kind: "changeDates", item: c.item, schedule, today: c.movesPayments, toNearest: true })
}

const changeBilling = (h: Household, c: BillingCommand): Result.Result<Household, HouseholdRefusal> =>
  Result.flatMap(withRenewal(h, c), (h): Result.Result<Household, HouseholdRefusal> => {
    const schedules = new Map(h.scheduling.items.map((i) => [i.id, i.schedule]))
    return Result.map(handleBilling(h.billing, c, { calendar: businessCalendar(h.daysOff), scheduleOf: (item) => schedules.get(item), hasCategory: (id) => h.ledger.categories.some((c) => c.id === id) }), (billing) => ({ ...h, billing }))
  })

/** A new balance is its account's too. One that shows it already keeps when it was told. */
const changeMortgage = (h: Household, c: MortgageCommand): Result.Result<Household, HouseholdRefusal> =>
  Result.flatMap(handleMortgage(h.mortgage, c, businessCalendar(h.daysOff)), (mortgage): Result.Result<Household, HouseholdRefusal> => {
    const now = { ...h, mortgage }, known = findAccount(h.ledger, mortgage.accountID), amount = Money.negate(mortgage.balance), day = mortgage.balanceDate
    if (c.kind !== "setBalance" || (known?.known.amount === amount && known.known.day === day && !known.waitingForBalance)) return Result.succeed(now)
    return Result.map(handle(h.ledger, { kind: "setKnownBalance", account: mortgage.accountID, known: { amount, day, setAt: c.setAt }, adjustment: c.adjustment, today: c.today }), (ledger) => ({ ...now, ledger }))
  })

/** The retirement plan with everything it plays on: what's scheduled, and the payments and bills that stand for it. */
export interface Planned {
  readonly plan: RetirementPlan | undefined
  readonly items: ReadonlyArray<ScheduledItem>
  readonly billing: Household["billing"]
  readonly settled: ReadonlyArray<SettledRow>
}
export const plannedIn = (h: Household): Planned => ({ plan: h.retirement, items: h.scheduling.items, billing: h.billing, settled: settledRows(h.ledger) })

/** What's happened since stays: payments that were recorded, and bills that came in. */
const backTo = (h: Household, { billing, items, plan, settled }: Planned): Result.Result<Household, HouseholdRefusal> => {
  const { retirement: _, ...rest } = h, now = new Map(h.billing.map((b) => [b.item, b])), before = new Set(billing.map((b) => b.item))
  return Result.flatMap(changeScheduling(rest, { kind: "putItemsBack", items }), (h) =>
    Result.map(handle(h.ledger, { kind: "settleAgain", settled }), (ledger): Household => ({
      ...h, ledger, billing: [...billing.map((b) => now.get(b.item) ?? b), ...h.billing.filter((b) => !before.has(b.item))], ...(plan ? { retirement: plan } : {})
    })))
}

const changeRetirement = ({ retirement: _, ...h }: Household, c: RetirementCommand): Result.Result<Household, RetirementRefusal> =>
  Result.map(handleRetirement(c), (retirement) => ({ ...h, ...(retirement ? { retirement } : {}) }))

/** What a change to the catalogue asks of the ledger: lines go along with what they're of. One with a category, its own or its payment's, keeps it. */
const linesAfter = (ledger: Ledger, c: PurchasesCommand): LedgerCommand | undefined =>
  c.kind === "mergeItem" ? { kind: "relinkLines", from: c.item, to: c.into }
    : c.kind === "removeItem" ? { kind: "relinkLines", from: c.item, to: undefined }
    : c.kind === "fileItem" && c.category !== undefined ? {
      kind: "linkLines", links: register(ledger).flatMap((r) => (r.category !== undefined ? [] : r.parts.flatMap(({ category, line }) => (line?.item === c.item && category === undefined ? [{ line: line.id, item: c.item, category: c.category }] : []))))
    } : undefined

const changePurchases = (h: Household, c: PurchasesCommand): Result.Result<Household, HouseholdRefusal> =>
  Result.flatMap(handlePurchases(h.purchases, c), (purchases): Result.Result<Household, HouseholdRefusal> => {
    const lines = linesAfter(h.ledger, c)
    return lines ? Result.map(handle(h.ledger, lines), (ledger) => ({ ...h, purchases, ledger })) : Result.succeed({ ...h, purchases })
  })

export const change = (h: Household, c: HouseholdCommand): Result.Result<Household, HouseholdRefusal> =>
  Match.value(c).pipe(
    Match.discriminatorsExhaustive("domain")({
      ledger: ({ command }): Result.Result<Household, HouseholdRefusal> => changeLedger(h, command),
      scheduling: ({ command }) => changeScheduling(h, command),
      billing: ({ command }) => changeBilling(h, command),
      budgeting: ({ command }) => Result.map(handleBudgeting(h.budget, command, budgetFacts(h)), (budget) => ({ ...h, budget })),
      payroll: ({ command }) => Result.map(handlePayroll(h.payroll, command), (payroll) => ({ ...h, payroll })),
      mortgage: ({ command }) => changeMortgage(h, command),
      retirement: ({ command }) => changeRetirement(h, command),
      investments: ({ command }) => Result.map(handleInvestments(h.investments, command), (investments) => ({ ...h, investments })),
      assistance: ({ command }) => Result.succeed({ ...h, assistance: handleAssistance(h.assistance, command) }),
      daysOff: ({ command }) => changeDaysOff(h, command),
      planned: ({ was }) => backTo(h, was),
      importing: ({ command }) => Result.succeed({ ...h, importing: handleImporting(h.importing, command) }),
      purchases: ({ command }) => changePurchases(h, command),
      preferences: ({ command }) => Result.succeed({ ...h, preferences: changePreferences(h.preferences, command) }),
      together: ({ commands }) =>
        commands.reduce<Result.Result<Household, HouseholdRefusal>>((so, one) => Result.flatMap(so, (now) => change(now, one)), Result.succeed(h))
    })
  )
