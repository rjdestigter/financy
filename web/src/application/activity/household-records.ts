import type { Biller } from "../../contexts/billing/index.ts"
import { totalOfBill } from "../../contexts/billing/index.ts"
import type { AdjustmentTarget, CategoryPlan } from "../../contexts/budgeting/index.ts"
import { provinceNames } from "../../contexts/calendar/index.ts"
import { type Records, records, theOnlyOne, type Told } from "../../contexts/activity/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import type { Avoidable, TypedCost, WealthsimpleLink } from "../../contexts/investments/index.ts"
import { type Account, type Category, type Entry, findAccount, isCash, registerRows, type RowPart } from "../../contexts/ledger/index.ts"
import { type Job, jobsIn } from "../../contexts/payroll/index.ts"
import { type Receipt, totalOf } from "../../contexts/purchases/index.ts"
import { type Amount, type Flow, type ScheduledItem, scheduleLabel } from "../../contexts/scheduling/index.ts"
import { type AccountId, type CategoryId, type Cents, type Day, Days, Money, type Owner } from "../../shared-kernel/index.ts"
import { kindOf, registrations } from "../accounts.ts"

/*
 * Every record a household holds, by kind, and how each is told in the activity. What only follows from the rest, such
 * as what a sync saw, isn't here: `untold` names it.
 */

const money = (amount: Cents): string => Money.formatMoney(amount)
const maybe = <T>(x: T | undefined, say: (x: T) => string): string | undefined => (x === undefined ? undefined : say(x))
const yes = (is: boolean | undefined): string => (is ? "Yes" : "No")
const some = (text: string): string | undefined => (text === "" ? undefined : text)
const listed = (all: ReadonlyArray<string>): string | undefined => some(all.join(", "))
const rate = (r: number): string => `${(r * 100).toLocaleString("en-CA", { maximumFractionDigits: 3 })}%`

const accountName = (h: Household, id: AccountId): string => findAccount(h.ledger, id)?.name ?? "an account that's gone"
const categoryName = (h: Household, id: CategoryId): string => h.ledger.categories.find((c) => c.id === id)?.name ?? "a category that's gone"
const itemName = (h: Household, id: ScheduledItem["id"]): string =>
  h.scheduling.items.find((i) => i.id === id)?.name
  ?? (h.mortgage?.paymentRuleID === id ? "Your mortgage payment" : h.mortgage?.extras.find((x) => x.id === id)?.name) ?? "an item that's gone"
const owners: Readonly<Record<Owner, string>> = { you: "You", partner: "Your partner", joint: "Both of you" }

// ── Accounts and what's in them ─────────────────────────────────────────────────────────────────────────────────────

const tellAccount = (a: Account, h: Household): Told => ({
  name: a.name,
  facts: [
    ["Name", a.name], ["Kind", kindOf(a)], ["Balance", a.waitingForBalance ? "Not known yet" : `${money(a.known.amount)} on ${Days.mediumDate(a.known.day)}`],
    ["Registered as", maybe(a.registration, (r) => registrations.find((x) => x.id === r)?.name ?? r)], ["Counts as cash", isCash(a) ? yes(a.includeInCash) : undefined],
    ["Low balance alert", maybe(a.lowBalanceAlert, money)], ["Owner", owners[a.owner ?? "you"]], ["Rate a year", maybe(a.rates?.expected, rate)],
    ["Rate if it goes badly", maybe(a.rates?.conservative, rate)], ["Rate if it goes well", maybe(a.rates?.optimistic, rate)],
    ["Paid from", maybe(a.paidFrom, (id) => accountName(h, id))],
    ["Card is paid", maybe(a.cardHabit, (c) => c.kind === "payAsYouGo" ? `${c.lagDays} days after each charge` : `In full, on day ${c.dueDay}, for the statement of day ${c.statementDay}`)],
    ["Payments on another day", listed((a.movedPayments ?? []).map((m) => `${Days.mediumDate(m.kind === "statement" ? m.closing : m.nominal)} to ${Days.mediumDate(m.to)}`))]
  ]
})

const tellCategory = (c: Category, h: Household): Told => ({
  name: c.name,
  facts: [
    ["Name", c.name], ["Inside", c.kind === "inside" ? categoryName(h, c.parent) : undefined], ["Income", c.kind === "top" ? yes(c.isIncome) : undefined],
    ["Irregular", c.kind === "top" ? yes(c.isIrregular) : undefined], ["Colour", c.kind === "top" ? c.colorKey : undefined], ["Hidden", yes(c.archived)]
  ]
})

/** "Groceries", or what went to each: "Groceries $40.00, Household $12.50". */
const filedAs = (h: Household, parts: ReadonlyArray<RowPart>): string => {
  const by = Map.groupBy(parts, (p) => p.category), name = (id: CategoryId | undefined) => (id === undefined ? "Not filed" : categoryName(h, id))
  return by.size <= 1 ? name(parts[0]?.category) : [...by].map(([id, all]) => `${name(id)} ${money(Money.sum(all.map((p) => p.amount)))}`).join(", ")
}

/** The balances an account is worked back from follow from the rest, so only what happened is told. */
const tellEntry = (e: Entry, h: Household): Told | undefined => {
  if (e.kind !== "recorded") return undefined
  const rows = registerRows(e), row = rows.find((r) => r.amount < 0) ?? rows[0]
  if (!row) return undefined
  const other = rows.find((r) => r !== row), { bank, isEstimated, receipt, settles } = row.posting
  return {
    name: row.payee || "A payment",
    facts: [
      ["Payee", row.payee], ["Day", Days.mediumDate(row.day)], ["Amount", money(row.amount)],
      ["Account", other ? `${accountName(h, row.account)} to ${accountName(h, other.account)}` : accountName(h, row.account)],
      ["Category", e.isMove && row.category === undefined ? "Transfer" : filedAs(h, row.parts)], ["Note", some(row.memo)],
      ["Made of", listed(row.parts.flatMap(({ amount, line }) => (line ? [`${line.name} ${money(amount)}`] : [])))],
      ["Payment of", maybe(settles, ({ item, nominal }) => `${itemName(h, item)}${nominal === undefined ? "" : `, ${Days.mediumDate(nominal)}`}`)],
      ["Receipt", receipt === undefined ? undefined : "Attached"], ["Amount is a guess", isEstimated ? "Yes" : undefined], ["Bank's words", bank?.description === row.payee ? undefined : bank?.description]
    ]
  }
}

// ── What's planned ──────────────────────────────────────────────────────────────────────────────────────────────────

const amountWords = (a: Amount): string =>
  a.kind === "fixed" ? money(a.amount)
    : a.kind === "seasonal" ? a.seasons.map((s) => `${money(s.amount)} ${Days.monthNames[s.fromMonth - 1]} to ${Days.monthNames[s.toMonth - 1]}`).join(", ")
    : a.steps.map((s, i) => (i === 0 ? money(s.amount) : `${money(s.amount)} from ${Days.mediumDate(s.from)}`)).join(", ")
const flowWords = (h: Household, f: Flow): string =>
  f.kind === "transfer" ? `${accountName(h, f.from)} to ${f.to === undefined ? "somewhere else" : accountName(h, f.to)}` : accountName(h, f.account)
const flowNames: Readonly<Record<Flow["kind"], string>> = { income: "Income", expense: "Expense", transfer: "Transfer" }

const tellScheduled = (i: ScheduledItem, h: Household): Told => ({
  name: i.name,
  facts: [
    ["Name", i.name], ["Kind", flowNames[i.flow.kind]],
    ["Amount", i.sizing === "asNeeded" ? "As needed" : i.sizing === "wholeBalance" ? "The whole balance" : jobsIn(h.payroll).some((j) => j.ruleID === i.id) ? "From your pay" : amountWords(i.amount)], ["Repeats", scheduleLabel(i.schedule)],
    ["Starts", Days.mediumDate(i.schedule.start)], ["Ends", i.schedule.end.kind === "on" ? Days.mediumDate(i.schedule.end.day) : i.schedule.end.kind === "after" ? `After ${i.schedule.end.count} payments` : i.runsForLife ? "Never" : undefined],
    ["Account", flowWords(h, i.flow)], ["Category", maybe(i.category, (c) => categoryName(h, c))], ["Paused", yes(!i.isActive)],
    ["Everyday spending", i.isEstimate ? "Yes" : undefined], ["Amount varies", i.amountVaries ? "Yes" : undefined], ["Records itself", yes(i.recordsItselfFrom !== undefined)],
    ["Rises", maybe(i.rises, (r) => `${r.rate === undefined ? "With inflation" : `${rate(r.rate)} a year`} from ${Days.mediumDate(r.from)}`)],
    ["Skipped", listed((i.skipped ?? []).map(Days.mediumDate))], ["On another day", listed((i.moved ?? []).map((m) => `${Days.mediumDate(m.from)} to ${Days.mediumDate(m.to)}`))],
    ["On top of the budget", i.keptWithBudget ? "Yes" : undefined], ["Owner", maybe(i.owner, (o) => owners[o])], ["Known on statements as", listed(i.matchText)],
    ["Details", some(i.detail)], ["Note", some(i.note)]
  ]
})

/** "2026-12" as a month. */
const monthNamed = (key: string): string => maybe(Days.fromIso(`${key}-01`), Days.wholeMonthYear) ?? key
const placements = { fixed: "Fixed", dayToDay: "Day to day", setAside: "Set aside" } as const
const tellPlan = (p: CategoryPlan, h: Household): Told => ({
  name: categoryName(h, p.category),
  facts: [
    ["A month", money(p.monthly)], ["From", maybe(p.since, monthNamed)], ["In one month only", listed(Object.entries(p.only ?? {}).map(([month, amount]) => `${monthNamed(month)} ${money(amount)}`))],
    ["Counted as", maybe(p.placement, (x) => placements[x])], ["Set aside before", maybe(p.potOpening, money)]
  ]
})
const targetName = (h: Household, t: AdjustmentTarget): string =>
  t.kind === "room" ? "Day-to-day money" : t.kind === "pot" ? `${categoryName(h, t.category)}, set aside` : categoryName(h, t.category)

// ── The rest ────────────────────────────────────────────────────────────────────────────────────────────────────────

const billersOf = ({ billing }: Household) => billing.map(({ received: _, ...b }): Omit<Biller, "received"> => b)
const billsOf = ({ billing }: Household) => billing.flatMap(({ item, received = [] }) => received.map((bill) => ({ item, bill })))
/** A job has no id of its own: what it's deposited by is its nearest. */
const jobId = ({ employer, ruleID, salary }: Pick<Job, "employer" | "ruleID" | "salary">): string => ruleID ?? `${employer}/${salary[0]?.from ?? ""}`
const jobFactsOf = ({ payroll }: Household) => jobsIn(payroll).map((of): { readonly isMain: boolean; readonly job: Omit<Job, "statements"> } => {
  const { statements: _, ...job } = of
  return { isMain: of === payroll.main, job }
})
const paysOf = ({ payroll }: Household) => jobsIn(payroll).flatMap((job) => job.statements.map((pay) => ({ job: jobId(job), employer: job.employer, pay })))

/** What a sync sees is seen again by the next one, so it's no change of the household's. */
const untoldOfWealthsimple = ["accounts", "tax", "whose", "lastSync", "lastResult", "history", "holdings", "holdingsAsOf", "seen", "olderTax", "signIn"] as const satisfies ReadonlyArray<keyof WealthsimpleLink>
/** What of the household is left out of the activity: it's kept by the app for itself, or it's told elsewhere. */
export const untold = { assistance: ["activity"], "investments.wealthsimple": untoldOfWealthsimple } as const
const wealthsimpleOf = ({ investments: { wealthsimple } }: Household) => {
  if (!wealthsimple) return []
  const { accounts: _a, history: _b, holdings: _c, holdingsAsOf: _d, lastResult: _e, lastSync: _f, olderTax: _g, seen: _h, signIn, tax: _i, whose: _j, ...choices } = wealthsimple
  return [{ ...choices, isSignedIn: signIn !== undefined }]
}
const heldName = ({ investments: { wealthsimple } }: Household, id: string): string => wealthsimple?.accounts.find((a) => a.id === id)?.name ?? "An account"
const heldThing = (h: Household, { id, of }: Pick<TypedCost, "id" | "of">): string => (of === "account" ? heldName(h, id) : h.investments.wealthsimple?.holdings?.find((x) => x.securityID === id)?.name ?? "A holding")
const receiptTotal = (r: Receipt): string => money(totalOf(r))
const only = <T>(x: T | undefined): ReadonlyArray<T> => (x === undefined ? [] : [x])
const avoidedNames: Readonly<Record<Avoidable, string>> = { company: "single companies", crypto: "crypto", option: "options" }
const single = () => theOnlyOne

/** All of it, in the order it's told: what a person would call the change first. */
export const householdRecords: ReadonlyArray<Records<Household>> = [
  records({ what: "transaction", of: (h: Household) => h.ledger.entries, idOf: (e) => e.id, tell: tellEntry }),
  records({ what: "account", of: (h: Household) => h.ledger.accounts, idOf: (a) => a.id, tell: tellAccount, isOrdered: true }),
  records({ what: "scheduled item", of: (h: Household) => h.scheduling.items, idOf: (i) => i.id, tell: tellScheduled, isOrdered: true }),
  records({ what: "budget plan", of: (h: Household) => h.budget.plans, idOf: (p) => p.category, tell: tellPlan }),
  records({
    what: "closed month", of: (h: Household) => h.budget.book?.closed ?? [], idOf: (c) => String(c.month),
    tell: (c) => ({ name: Days.wholeMonthYear(c.month), facts: c.leftover < 0 ? [["Over by", money(Money.negate(c.leftover))], ["Covered by", c.destination]] : [["Left over", money(c.leftover)], ["Went to", some(c.destination)]] })
  }),
  records({
    what: "budget move", of: (h: Household) => h.budget.book?.adjustments ?? [], idOf: (a) => a.id,
    tell: (a, h) => ({ name: targetName(h, a.target), facts: [["Month", Days.wholeMonthYear(a.month)], ["Amount", Money.formatMoney(a.amount, { sign: true })]] })
  }),
  records({ what: "category", of: (h: Household) => h.ledger.categories, idOf: (c) => c.id, tell: tellCategory, isOrdered: true }),
  records({
    what: "bill", of: billsOf, idOf: ({ bill, item }) => `${item}/${bill.id}`,
    tell: ({ bill: b, item }, h) => ({
      name: itemName(h, item),
      facts: [["Day", Days.mediumDate(b.date)], ["Total", money(totalOfBill(b))], ["For", b.from !== undefined && b.to !== undefined ? `${Days.mediumDate(b.from)} to ${Days.mediumDate(b.to)}` : undefined],
        ["Charges", listed(b.lines.map((l) => `${l.name} ${money(l.amount)}`))], ["Note", some(b.note)], ["File", b.document]]
    })
  }),
  records({ what: "bill estimate", of: billersOf, idOf: (b) => b.item, tell: (b, h) => ({ name: itemName(h, b.item), facts: [["Charges", listed((b.template?.lines ?? []).map((l) => l.name))]] }) }),
  records({
    what: "pay statement", of: paysOf, idOf: ({ pay }) => pay.id,
    tell: ({ employer, pay }) => ({
      name: employer || "Your pay", facts: [["Pay day", Days.mediumDate(pay.payDate)], ["Net", money(pay.net)], ["Lines", listed(pay.items.map((i) => `${i.name} ${money(i.amount)}`))], ["Note", some(pay.note)], ["File", pay.document]]
    })
  }),
  records({
    what: "job", of: jobFactsOf, idOf: ({ job }) => jobId(job), goesByPlace: true,
    tell: ({ job: j }, h) => ({
      name: j.employer || "Your job",
      facts: [["Employer", some(j.employer)], ["Gross for one pay", listed(j.salary.map((s) => `${money(s.gross)} from ${Days.mediumDate(s.from)}`))], ["Pays a year", String(j.periodsPerYear)],
        ["To your RRSP", rate(j.rrspRate)], ["To it from your employer", rate(j.employerRRSPRate)], ["Other income", money(j.otherIncome)], ["RRSP outside your pay", money(j.extraRRSP)],
        ["RRSP room", maybe(j.rrspRoom, (room) => `${money(room)}${j.rrspRoomYear === undefined ? "" : ` for ${j.rrspRoomYear}`}`)], ["RRSP account", maybe(j.rrspAccountID, (id) => accountName(h, id))],
        ["Raise a year", maybe(j.yearlyRaise, rate)], ["Raise comes in", maybe(j.raiseMonth, (m) => Days.monthNames[m - 1] ?? String(m))], ["Deposited by", maybe(j.ruleID, (id) => itemName(h, id))]]
    })
  }),
  records({
    what: "mortgage", of: (h: Household) => only(h.mortgage), idOf: single,
    tell: (m, h) => ({
      name: accountName(h, m.accountID),
      facts: [["Owed", `${money(m.balance)} on ${Days.mediumDate(m.balanceDate)}`], ["Rate", rate(m.annualRate)], ["Term", some(m.termName)], ["Renews", maybe(m.renewalDate, Days.mediumDate)],
        ["Payments", listed(m.payments.map((p) => `${money(p.amount)} from ${Days.mediumDate(p.from)}`))], ["Paid", scheduleLabel(m.paymentSchedule)], ["Paid from", accountName(h, m.payFromAccountID)],
        ["Extra payments", listed(m.extras.map((x) => `${x.name} ${amountWords(x.amount)}${x.enabled ? "" : " (off)"}`))], ["Extra allowed a year", maybe(m.prepaymentLimitPerYear, money)], ["Borrowed", money(m.originalAmount)]]
    })
  }),
  records({
    what: "retirement plan", of: (h: Household) => only(h.retirement), idOf: single,
    tell: (p, h) => ({
      name: "your retirement plan",
      facts: [["Born", Days.mediumDate(p.birth)], ["Retire at", String(p.retireAge)], ["Retire on", maybe(p.retireDate, Days.mediumDate)], ["Plan to age", String(p.lifeExpectancy)],
        ["CPP from", String(p.cppStartAge)], ["OAS from", String(p.oasStartAge)], ["CPP at 65", maybe(p.cppAt65, money)], ["Years in Canada", String(p.yearsInCanada)], ["Goal a year", maybe(p.goal, money)],
        ["Inflation", rate(p.inflation)], ["Return once retired", rate(p.retirementReturn)], ["Pensions and other income", listed(p.pensions.map((x) => `${x.name} ${money(x.annual)} a year`))],
        ["Sells the home", maybe(p.homeSale, (s) => (s.date === undefined ? `At ${s.age}` : Days.mediumDate(s.date)))], ["Partner", maybe(p.partner, (x) => x.name || "Yes")],
        ["Saved for it", listed((p.accounts ?? []).map((id) => accountName(h, id)))]]
    })
  }),
  records({
    what: "Wealthsimple", of: wealthsimpleOf, idOf: single,
    tell: (w, h) => ({
      name: "Wealthsimple",
      facts: [["Signed in", yes(w.isSignedIn)], ["Brings in from", maybe(w.importFrom, Days.mediumDate)], ["TFSA room", maybe(w.tfsaRoom, (room) => `${money(room)}${w.tfsaRoomYear === undefined ? "" : ` for ${w.tfsaRoomYear}`}`)],
        ["Comes off your pay", listed(w.throughPayroll.map((id) => heldName(h, id)))]]
    })
  }),
  records({ what: "Wealthsimple account", of: (h: Household) => h.investments.links, idOf: (l) => l.wealthsimple, tell: (l, h) => ({ name: heldName(h, l.wealthsimple), facts: [["Kept in", accountName(h, l.account)]] }) }),
  records({
    what: "fund cost", of: (h: Household) => h.investments.costs ?? [], idOf: (c) => `${c.of}/${c.id}`,
    tell: (c, h) => ({
      name: heldThing(h, c),
      facts: [["A year", rate(c.rate)], ["Typed on", Days.mediumDate(c.on)]]
    })
  }),
  records({
    what: "stocks and bonds", of: (h: Household) => h.investments.splits ?? [], idOf: (s) => `${s.of}/${s.id}`,
    tell: (s, h) => ({ name: heldThing(h, s), facts: [["Stocks", rate(s.stocks)], ["Bonds", rate(s.bonds)], ["Typed on", Days.mediumDate(s.on)]] })
  }),
  records({
    what: "trade limits", of: (h: Household) => only(h.investments.limits), idOf: single,
    tell: ({ mostInOne, wontBuy = [] }) => ({ name: "your limits for buying", facts: [["Most in one company", maybe(mostInOne, rate)], ["Won't buy", listed(wontBuy.map((k) => avoidedNames[k]))]] })
  }),
  records({
    what: "file", of: (h: Household) => h.importing.history, idOf: (r) => r.id,
    tell: (r) => ({
      name: r.fileName,
      facts: [["Into", listed(r.accountNames)], ["Added", String(r.added)], ["Already there", r.duplicates === 0 ? undefined : String(r.duplicates)], ["Matched to scheduled items", r.matched === 0 ? undefined : String(r.matched)],
        ["To look at", r.needsReview === 0 ? undefined : String(r.needsReview)], ["Problem", r.problem]]
    })
  }),
  records({
    what: "payee rule", of: (h: Household) => h.importing.payeeRules, idOf: (r) => r.id, isOrdered: true,
    tell: (r, h) => ({
      name: r.contains.join(" or "),
      facts: [[r.whole ? "The description is" : "The description has", r.contains.join(" or ")], ["Files it under", r.isTransfer ? "Transfer" : maybe(r.categoryID, (id) => categoryName(h, id))], ["Calls it", r.renameTo], ["Only in", maybe(r.accountID, (id) => accountName(h, id))]]
    })
  }),
  records({
    what: "bank link", of: (h: Household) => h.importing.links, idOf: (l) => l.account,
    tell: (l, h) => ({ name: accountName(h, l.account), facts: [["Download page", l.downloadPage], ["Cards ending in", listed((l.cardNumbers ?? []).map((n) => n.slice(-4)))], ["Called in files", l.importKey === undefined ? undefined : l.importKey.replace(/\d(?=(?:\D*\d){4})/g, "•")]] })
  }),
  records({
    what: "receipt", of: (h: Household) => h.purchases.receipts ?? [], idOf: (r) => r.id,
    tell: ({ fileName, receipt: r, transactionID }) => ({ name: r.store, facts: [["Day", Days.mediumDate(r.date)], ["Total", receiptTotal(r)], ["Lines", String(r.lines.length)], ["Goes with a payment", yes(transactionID !== undefined)], ["File", some(fileName)]] })
  }),
  records({
    what: "item", of: (h: Household) => h.purchases.catalogue ?? [], idOf: (i) => i.id,
    tell: (i, h) => ({ name: i.name, facts: [["Name", i.name], ["Also written as", listed(i.aliases)], ["Category", maybe(i.categoryID, (id) => categoryName(h, id))], ["Unit", i.unit], ["Note", some(i.note)]] })
  }),
  records({
    what: "assistant switches", of: ({ assistance: { activity: _, ...switches } }: Household) => [switches], idOf: single,
    tell: (s) => ({ name: "what AI assistants may do", facts: [["May look", yes(s.mayRead)], ["May change things", yes(s.mayChange)]] })
  }),
  records({
    what: "days off", of: (h: Household) => [h.daysOff], idOf: single,
    tell: (d) => ({
      name: "your days off", facts: [["Province or territory", provinceNames[d.province]], ["Extra days off", listed(d.extraDaysOff.map((x: Day) => Days.mediumDate(x)))],
        ["Changed holidays", listed(Object.entries(d.holidayOverrides).map(([id, { bank, payroll }]) => `${id.replaceAll("-", " ")}${bank === undefined ? "" : `, banks ${bank ? "closed" : "open"}`}${payroll === undefined ? "" : `, pay ${payroll ? "waits" : "goes on"}`}`))]]
    })
  }),
  records({
    what: "choices", of: (h: Household) => [h.preferences], idOf: single,
    tell: (p, h) => ({
      name: "your choices",
      facts: [["Days looked ahead", String(p.lookAheadDays)], ["Months forecast", String(p.projectionMonths)], ["Returns", maybe(p.rateScenario, (s) => ({ expected: "Expected", conservative: "Conservative", optimistic: "Optimistic" })[s])],
        ["Everyday account", maybe(p.budgetAccount, (id) => accountName(h, id))], ["Imports from Downloads", yes(p.importFromDownloads)]]
    })
  }),
  records({ what: "days recorded", of: (h: Household) => only(h.scheduling.recordedThrough), idOf: single, tell: () => undefined })
]
