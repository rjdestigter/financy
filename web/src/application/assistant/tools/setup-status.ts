import { monthOf, planRows } from "../../../contexts/budgeting/index.ts"
import { provinceNames } from "../../../contexts/calendar/index.ts"
import { type Household, jobsOf, schedulingFacts } from "../../../contexts/household/index.ts"
import { kindName } from "../../../contexts/importing/index.ts"
import { type Account, isCash, isImported, register, type RegisterRow } from "../../../contexts/ledger/index.ts"
import { yearTables } from "../../../contexts/payroll/index.ts"
import { goesOn, type ScheduledItem, timesAYear } from "../../../contexts/scheduling/index.ts"
import { isOn, switchNames } from "../../../contexts/assistance/index.ts"
import { type AccountId, type Day, Days } from "../../../shared-kernel/index.ts"
import { billersHere } from "../../bills/history.ts"
import { budgetFor } from "../../budget/budget.ts"
import { type Asked, nothing, shows, tool, whereSwitches } from "../tool.ts"
import { counted, iso, mediumDate } from "../words.ts"

/*
 * What's set up and what isn't, for an assistant that helps someone get started. Names, counts and dates only: no balance or amount is in it, so it's
 * given whether or not the person has turned reading on.
 */

type State = "set up" | "partly" | "not yet"
interface Part {
  readonly part: string
  readonly title: string
  readonly state: State
  /** The forecast is made from these. The rest adds detail, and can wait. */
  readonly needed: boolean
  readonly summary: string
  /** How what's missing gets added: by a tool, or by the person in the app. */
  readonly how?: string | undefined
}

/** What a part is, given how it stands. Nothing is said of how to add what's all there. */
const part = (id: string, title: string, state: State, summary: string, how: string, needed = false): Part => ({ part: id, title, state, needed, summary, how: state === "set up" ? undefined : how })
const names = (all: ReadonlyArray<{ readonly name: string }>): string => all.map((a) => a.name).join(", ")

// ── The four a forecast needs ───────────────────────────────────────────────────────────────────────────────────────

const province = ({ daysOff: { province: p }, preferences }: Household, today: Day): Part => {
  const { taxedBy } = yearTables(Days.civil(today).year, p), isGuess = preferences.setupPending === true
  return part("province", "Province", isGuess ? "partly" : "set up", `${provinceNames[p]}${isGuess ? ", which is the app's guess until the person confirms it" : ""}.${
    taxedBy === p ? "" : ` Its own income tax isn't built in yet, so pay and tax are worked out with ${provinceNames[taxedBy]}'s.`}`,
    "The setup that's on screen shows it with the forecast, where the person can change it. No tool sets it.", true)
}

const accounts = ({ ledger: { accounts: all } }: Household): Part => part("accounts", "Accounts", all.length === 0 ? "not yet" : "set up",
  all.length === 0 ? "None yet." : `${counted(all.length, "account")}: ${all.map((a) => `${a.name} (${kindName[a.kind].toLowerCase()})`).join(", ")}.`,
  "The person drops a statement from their bank's website (CSV, OFX or QFX) on the app, which makes the account and fills it in, or adds one by hand there. For a statement they have only as a PDF or on paper, add_statement makes the account from it. For an account with no statement to hand (a card seen only as its payments from chequing), add_account makes it empty, and its statements go in later.", true)

/** A statement older than this leaves its account behind. */
const daysBehind = 45

const statements = ({ ledger: { accounts: all } }: Household, rows: ReadonlyArray<RegisterRow>, today: Day): Part => {
  const imported = rows.filter((r) => isImported(r.posting)), days = imported.map((r) => r.day), banked = all.filter((a) => (isCash(a) && a.kind !== "cash") || a.kind === "creditCard")
  const latest = new Map<AccountId, Day>([...Map.groupBy(imported, (r) => r.account)].map(([id, its]) => [id, its.map((r) => r.day).reduce(Days.latest)]))
  const without = banked.filter((a) => !latest.has(a.id)), behind = banked.flatMap((a) => { const day = latest.get(a.id); return day !== undefined && today - day > daysBehind ? [{ name: a.name, day }] : [] })
  const summary = days.length === 0 ? "No statement has been imported." : [
    `${counted(imported.length, "transaction")} from statements, ${mediumDate(days.reduce(Days.earliest))} to ${mediumDate(days.reduce(Days.latest))}.`,
    ...(behind.length === 0 ? [] : [`More than six weeks old: ${behind.map((b) => `${b.name} (to ${mediumDate(b.day)})`).join(", ")}. A newer statement brings ${behind.length === 1 ? "it" : "each"} up to today.`]),
    ...(without.length === 0 ? [] : [`No statement yet for: ${names(without)}.`])
  ].join(" ")
  return part("statements", "Bank statements", days.length === 0 ? "not yet" : behind.length + without.length > 0 ? "partly" : "set up", summary,
    "The person downloads each account's transactions from their bank's website as CSV, OFX or QFX (a few months is enough) and drops the files on the app window. For a statement they have only as a PDF or on paper, read it and use add_statement.", true)
}

interface Regular { readonly income: ReadonlyArray<ScheduledItem>; readonly expense: ReadonlyArray<ScheduledItem>; readonly transfer: ReadonlyArray<ScheduledItem>; readonly over: ReadonlyArray<ScheduledItem> }
/** What still repeats. A one-time item, or one past its last date, puts nothing regular in the forecast. */
const regularIn = (h: Household, today: Day): Regular => {
  const { calendar } = schedulingFacts(h), active = h.scheduling.items.filter((i) => i.isActive), repeats = (i: ScheduledItem) => timesAYear(i.schedule) !== undefined && goesOn(i.schedule, today, calendar)
  const of = (kind: ScheduledItem["flow"]["kind"]) => active.filter((i) => i.flow.kind === kind && repeats(i))
  return { income: of("income"), expense: of("expense"), transfer: of("transfer"), over: active.filter((i) => !repeats(i)) }
}
const regularItems = ({ expense, income, over, transfer }: Regular): Part => {
  const n = income.length + expense.length + transfer.length
  const some = [...(income.length > 0 ? [counted(income.length, "income")] : []), ...(expense.length > 0 ? [counted(expense.length, "bill or payment", "bills and payments")] : []), ...(transfer.length > 0 ? [counted(transfer.length, "transfer")] : [])]
  return part("regularItems", "Regular income and bills", n === 0 ? "not yet" : income.length === 0 || expense.length === 0 ? "partly" : "set up", [
    n === 0 ? "Nothing is scheduled." : `${some.join(", ")} scheduled.`, ...(n > 0 && income.length === 0 ? ["No income is scheduled, so the forecast only goes down."] : []),
    ...(n > 0 && expense.length === 0 ? ["No bill or payment is scheduled."] : []), ...(over.length > 0 ? [`Not counted, being one-time or past their last date: ${names(over)}.`] : [])
  ].join(" "), "find_regular_items lists what repeats in the statements, and schedule_regular_items schedules the ones the person keeps (the first-run setup's “What repeats” step does the same on screen). set_up_biller adds a utility bill and add_pay_statement links pay to its income. Anything the statements don't show, the person adds on the app's Scheduled screen.", true)
}

// ── What can wait ───────────────────────────────────────────────────────────────────────────────────────────────────

const pay = (h: Household): Part => {
  const jobs = jobsOf(h), n = jobs.reduce((sum, j) => sum + j.statements.length, 0)
  const summary = jobs.length === 0 ? "No pay statements." : `${jobs.map((j) => `${j.employer}: ${counted(j.statements.length, "pay statement")}${
    j.statements.length === 0 ? "" : `, the latest ${mediumDate(j.statements.map((s) => s.payDate).reduce(Days.latest))}`}`).join("; ")}.`
  return part("pay", "Pay statements", n > 0 ? "set up" : jobs.length === 0 ? "not yet" : "partly", summary,
    "add_pay_statement, once for each pay statement the person hands over (two or three recent ones are enough); then set_tax_details if they have other income or RRSP contributions outside payroll.")
}

const bills = (h: Household): Part => {
  const billers = billersHere(h).map((b) => b.item)
  return part("bills", "Utility bills", billers.length === 0 ? "not yet" : "set up", billers.length === 0 ? "No bill is broken into its lines." : `${counted(billers.length, "biller")} with a bill template: ${names(billers)}.`,
    "set_up_biller with a recent bill from each utility, phone or internet provider; add_bill for later ones.")
}

const isLoan = ({ kind }: Account): boolean => kind === "mortgage" || kind === "loan"
const mortgage = ({ ledger, mortgage: m }: Household): Part => {
  const debts = ledger.accounts.filter(isLoan)
  return part("mortgage", "Mortgage or loan", m ? "set up" : "not yet", m ? "A mortgage is set up." : `None is set up${debts.length === 0 ? "." : `, though there's an account for one: ${names(debts)}.`}`,
    "set_up_mortgage, from the mortgage statement the person hands over: what's owed, the rate, the payment and when it's made. Nothing to do for someone without one. A car loan or line of credit is an account like any other: add_statement, and find_regular_items finds its payment.")
}

/** Whether day-to-day spending has a plan this month. Bills and fixed costs plan themselves, so they don't count. */
const budget = (h: Household, rows: ReadonlyArray<RegisterRow>, hasRegular: boolean, today: Day): Part => {
  const b = budgetFor(h, today)(monthOf(today)), planned = planRows(b).filter((r) => r.isPlanned && r.planned > 0)
  const inSection = (section: string) => planned.filter((r) => r.node.section === section).length, dayToDay = inSection("dayToDay"), setAside = inSection("setAside")
  const real = rows.filter((r) => !r.isMove), unfiled = real.filter((r) => r.parts.every((p) => p.category === undefined)).length, hasStatements = rows.some((r) => isImported(r.posting))
  return part("budget", "Budget", dayToDay > 0 ? "set up" : "not yet", [
    dayToDay === 0 ? "Nothing is planned for day-to-day spending yet." : `Day-to-day spending is planned in ${counted(dayToDay, "category", "categories")}.`,
    ...(setAside > 0 ? [`${counted(setAside, "category has", "categories have")} money set aside each month.`] : []), ...(real.length > 0 ? [`${unfiled} of ${counted(real.length, "transaction")} ${unfiled === 1 ? "has" : "have"} no category.`] : [])
  ].join(" "), `${!hasStatements ? "By hand" : hasRegular
    ? "The app's Budget screen has “Build from what you spend”, which plans it from the last three months of statements. The person checks the amounts and keeps them; no tool does this. Or by hand"
    : "Once the regular items are scheduled, the app's Budget screen plans it from the last three months of statements. Or by hand"
  } on the app's Budget screen. When the person has turned on "${switchNames.changing}" (${whereSwitches(h)}), categorize_transaction files a transaction they name, so it counts toward the plan.`)
}

const investments = ({ investments: { wealthsimple }, ledger }: Household): Part => {
  const invested = ledger.accounts.filter((a) => a.kind === "investment")
  return part("investments", "Investments", invested.length === 0 ? "not yet" : "set up",
    `${invested.length === 0 ? "No investment account." : `${counted(invested.length, "investment account")}: ${names(invested)}.`}${wealthsimple ? " Linked to Wealthsimple." : ""}`,
    "By hand on the app's Investments screen. No tool does this yet.")
}
const retirement = ({ retirement: plan }: Household): Part =>
  part("retirement", "Retirement plan", plan ? "set up" : "not yet", plan ? "A retirement plan is set up." : "No retirement plan.", "By hand on the app's Plan screen. No tool does this yet.")

// ── All of it ───────────────────────────────────────────────────────────────────────────────────────────────────────

const status = ({ household: h, today }: Asked) => {
  const rows = register(h.ledger), regular = regularIn(h, today), hasRegular = regular.income.length + regular.expense.length + regular.transfer.length > 0, isOpen = h.preferences.setupPending === true
  const parts = [province(h, today), accounts(h), statements(h, rows, today), regularItems(regular), pay(h), bills(h), mortgage(h), budget(h, rows, hasRegular, today), investments(h), retirement(h)]
  const left = parts.filter((p) => p.state !== "set up"), isEnough = h.ledger.accounts.length > 0 && hasRegular, called = (items: ReadonlyArray<ScheduledItem>) => items.map((i) => i.name).toSorted()
  return shows({
    today: iso(today), province: provinceNames[h.daysOff.province], firstRunSetupOpen: isOpen, enoughForAForecast: isEnough, parts,
    next: [...left.filter((p) => p.needed), ...left.filter((p) => !p.needed)].map((p) => `${p.title}: ${p.how ?? p.summary}`),
    accounts: h.ledger.accounts.map((a) => {
      const days = rows.filter((r) => r.account === a.id).map((r) => r.day)
      return { name: a.name, kind: kindName[a.kind], transactions: days.length, ...(days.length === 0 ? {} : { from: iso(days.reduce(Days.earliest)), through: iso(days.reduce(Days.latest)) }) }
    }),
    regularItems: { income: called(regular.income), billsAndPayments: called(regular.expense), transfers: called(regular.transfer), oneTimeOrEnded: called(regular.over) },
    assistantsMay: { seeMoney: isOn(h.assistance, "reading"), makeChanges: isOn(h.assistance, "changing") },
    notes: [
      "Names, counts and dates only: no balance or amount is in this, whether or not reading is turned on.",
      ...(isOpen ? ["The first-run setup is on screen in the app. What the person does there (statements dropped in, regular items ticked) isn't in this status until they press Open Financy. Anything added with these tools is kept either way."] : []),
      ...(rows.length > 0 ? ["find_regular_items says whether anything else repeats in the statements that isn't scheduled yet."] : []),
      ...(isEnough ? [] : ["The parts marked needed come first: the forecast is made from them. Each is something the person does in the app; say what to do and wait for them."])
    ]
  })
}

export const lookingAtTheSetup = { get_setup_status: tool("What's set up in the Financy app and what's missing: the province, accounts, bank statements, regular income and bills (the four a forecast needs), then pay statements, utility bills, a mortgage, the budget, investments and the retirement plan. Each part says where it stands and how what's missing gets added: a tool here, or something the person does in the app. Names, counts and dates only, no balances or amounts, so it works whether or not reading is turned on. Call it when the user asks to set up Financy or what's left to do, and work down `next`.", nothing, (_, asked) => status(asked)) }
