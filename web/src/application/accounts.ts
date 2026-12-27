import { Result } from "effect"
import { change, type Household, type HouseholdCommand, whyAccountStays } from "../contexts/household/index.ts"
import type { ImportingCommand } from "../contexts/importing/index.ts"
import {
  type Account, type AccountDetails, accountGroups, type AccountGroupId, type AccountKind, findAccount, hasRate, isDebt, rateFor, type RateScenario, type Registration
} from "../contexts/ledger/index.ts"
import { ordinal, recurrenceLabel, type ScheduledItem, typicalAmount } from "../contexts/scheduling/index.ts"
import { type AccountId, type Cents, type Day, Days, type EntryId, Money, type ScheduledItemId } from "../shared-kernel/index.ts"
import { type Dealing, type Dealt, doing, type Fresh, NotDealt, refuse, together } from "./dealing.ts"
import { groupsToday, mainAccount } from "./account-view.ts"
import { downloadsStatements } from "./freshness.ts"
import { isSpendingMoney } from "./import-file.ts"
import { receiptsAfter } from "./receipts.ts"

/* What someone can say of an account in Settings. */

export const kindsOfAccount: ReadonlyArray<{ readonly id: AccountKind; readonly name: string }> = [
  { id: "chequing", name: "Chequing" }, { id: "savings", name: "Savings" }, { id: "cash", name: "Cash" }, { id: "creditCard", name: "Credit card" },
  { id: "mortgage", name: "Mortgage" }, { id: "loan", name: "Loan" }, { id: "investment", name: "Investment" }, { id: "asset", name: "Home or other asset" }
]
export const kindOf = ({ kind }: Account): string => kindsOfAccount.find((k) => k.id === kind)!.name

const plans: Readonly<Record<Registration, string>> = {
  tfsa: "Tax-Free Savings Account", rrsp: "Registered Retirement Savings Plan", rrif: "Registered Retirement Income Fund",
  fhsa: "First Home Savings Account", lira: "Locked-In Retirement Account", lif: "Life Income Fund"
}
export const registrations: ReadonlyArray<{ readonly id: Registration; readonly name: string }> =
  (Object.keys(plans) as ReadonlyArray<Registration>).map((id) => ({ id, name: `${id.toUpperCase()}: ${plans[id]}` }))

/** 2.75%, or 2% without decimals that say nothing. */
const percent = (rate: number): string => `${(rate * 100).toLocaleString("en-CA", { maximumFractionDigits: 3 })}%`

export interface AccountRow {
  readonly account: Account
  readonly balance: Cents
  /** Never below zero for a debt, unless it's in credit. */
  readonly shown: Cents
  readonly tags: ReadonlyArray<{ readonly text: string; readonly isRate?: true }>
}

/** Every account with what's in it today, in the order of the sidebar's groups. */
export const accountRows = (h: Household, today: Day, order: ReadonlyArray<AccountGroupId> = accountGroups.map((g) => g.id)): ReadonlyArray<AccountRow> =>
  groupsToday(h, today).toSorted((a, b) => order.indexOf(a.id) - order.indexOf(b.id)).flatMap((g) => g.accounts).map(({ account, balance }) => {
    const { rates, registration } = account
    return {
      account, balance, shown: isDebt(account) ? Money.negate(balance) : balance,
      tags: [{ text: kindOf(account) }, ...(registration ? [{ text: registration.toUpperCase() }] : []), ...(rates?.expected ? [{ text: percent(rates.expected), isRate: true as const }] : [])]
    }
  })

// ── What's said of it ───────────────────────────────────────────────────────────────────────────────────────────────

const goneSince = () => refuse("That account isn't there any more.")
const ledger = (command: Extract<HouseholdCommand, { domain: "ledger" }>["command"]): HouseholdCommand => ({ domain: "ledger", command })
const importing = (command: ImportingCommand): HouseholdCommand => ({ domain: "importing", command })

/** Being counted as money to spend goes with the kind, when that turns into cash or out of it. */
const withItsCash = (a: Account, details: AccountDetails): AccountDetails =>
  details.kind === undefined || isSpendingMoney(details.kind) === isSpendingMoney(a.kind) ? details : { includeInCash: isSpendingMoney(details.kind), ...details }

export const describeAccount = (h: Household, id: AccountId, details: AccountDetails): Dealing => {
  const a = findAccount(h.ledger, id)
  return !a ? goneSince() : doing(h, ledger({ kind: "describeAccount", account: id, details: withItsCash(a, details) }),
    details.name === undefined ? `Changed ${a.name}.` : `Renamed ${a.name} to ${details.name.trim()}.`)
}

/** What an account had at the end of a day, as someone says. Payments after that day go on top of it. */
export const setBalance = (h: Household, id: AccountId, amount: Cents, day: Day, today: Day, fresh: Fresh): Dealing => {
  const a = findAccount(h.ledger, id)
  return !a ? goneSince() : doing(h, ledger({ kind: "setKnownBalance", account: id, adjustment: fresh.id() as EntryId, today, known: { amount, day, setAt: fresh.now } }),
    `${a.name}'s balance is ${Money.formatMoney(amount)} as of ${Days.mediumDate(day)}.`)
}

export const setImportKey = (h: Household, id: AccountId, typed: string): Dealing => {
  const importKey = typed.trim() || undefined, name = findAccount(h.ledger, id)?.name
  return name === undefined ? goneSince() : doing(h, importing({ kind: "setImportKey", account: id, importKey }),
    importKey === undefined ? `Files aren't matched to ${name} by a text any more.` : `Files with “${importKey}” go to ${name}.`)
}

/** Commas, spaces or both between them. */
export const cardNumbersIn = (typed: string): ReadonlyArray<string> => [...new Set(typed.split(/[\s,;]+/).filter((n) => n !== ""))]

/** Keeps which cards pay from an account, and gives receipts that waited for one of them their payment. */
export const setCardNumbers = (h: Household, id: AccountId, typed: string, fresh: Fresh): Dealing => {
  const cardNumbers = cardNumbersIn(typed), name = findAccount(h.ledger, id)?.name, keep = importing({ kind: "setCardNumbers", account: id, cardNumbers })
  if (name === undefined) return goneSince()
  if (!cardNumbers.every((n) => /^\d{4}$/.test(n))) return refuse("Type the last 4 digits of each card, with commas between them.")
  return Result.flatMap(Result.mapError(change(h, keep), ({ message }) => new NotDealt({ message })), (now) => {
    const follows = receiptsAfter(now, fresh), matched = follows?.matched ?? 0
    return doing(h, follows ? together([keep, follows.command]) : keep,
      `Saved the card numbers for ${name}.${matched === 0 ? "" : ` ${matched} waiting ${matched === 1 ? "receipt" : "receipts"} matched.`}`)
  })
}

/** A chequing account with nothing in it yet, to be filled in. Its first statement can give it a balance, however old. */
export const addAccount = (h: Household, today: Day, fresh: Fresh): Result.Result<Dealt & { readonly account: AccountId }, NotDealt> => {
  const id = fresh.id() as AccountId, account: Account = { id, name: "New account", kind: "chequing", known: { amount: Money.zero, day: today }, waitingForBalance: true, includeInCash: true }
  return Result.map(doing(h, ledger({ kind: "openAccount", account, entry: fresh.id() as EntryId }), "Added an account. Give it a name and a balance."), (dealt) => ({ ...dealt, account: id }))
}

export const deleteAccount = (h: Household, id: AccountId): Dealing => {
  const why = whyAccountStays(h, id), name = findAccount(h.ledger, id)?.name, rules = h.importing.payeeRules.filter((r) => r.accountID === id).length
  return name === undefined ? goneSince() : why !== undefined ? refuse(why) : doing(h, ledger({ kind: "removeAccount", account: id }), `Deleted ${name}${rules === 0 ? "" : `, with ${rules} payee ${rules === 1 ? "rule" : "rules"} that only looked at it`}.`)
}

// ── What a field says about it ──────────────────────────────────────────────────────────────────────────────────────

const paysADebt = "As your statement shows it; a minus sign means it's in credit."
export const balanceWords = (a: Account): { readonly label: string; readonly hint: string } => ({
  label: isDebt(a) ? "Owed today" : a.kind === "asset" ? "Worth today" : "Balance today",
  hint: [...(isDebt(a) ? [paysADebt] : []), a.waitingForBalance ? "No balance yet: its first statement gives it one." : `Last set ${Days.mediumDate(a.known.day)}.`].join(" ")
})

/** What a rate is called, and what it comes to at today's balance. */
export const rateWords = (a: Account, balance: Cents): { readonly label: string; readonly hint: string } | undefined => {
  if (!hasRate(a)) return undefined
  const rate = a.rates?.expected ?? 0, held = Math.max(balance, 0)
  if (a.kind === "asset") {
    return {
      label: "Expected yearly change in value (%)", hint: rate === 0 ? "For a home, a few percent a year is a common guess. Use a minus for something that loses value, like a car."
        : `An assumption: about ${Money.formatMoney(Money.rounded(held * Math.abs(rate)), { decimals: false })} ${rate > 0 ? "more" : "less"} a year at today's value. Use Update balance when you get an appraisal.`
    }
  }
  const isInvested = a.kind === "investment", monthly = Money.formatMoney(Money.rounded(held * (isInvested ? Math.pow(1 + rate, 1 / 12) - 1 : rate / 12)))
  return isInvested
    ? { label: "Expected yearly return (%)", hint: rate > 0 ? `An assumption, not a promise: real returns go up and down. About ${monthly} a month at today's value.` : "Your own assumption. The forecast adds the growth at the end of each month." }
    : { label: "Interest rate (%)", hint: rate > 0 ? `Paid monthly, worked out on each day's balance. About ${monthly} a month at today's balance.` : "A yearly rate. The forecast adds the interest at the end of each month." }
}

/** What a scenario's rate is when nobody says: the grey figure. */
export const workedOutRate = (a: Account, scenario: RateScenario): string => {
  const { rates, ...rest } = a
  return percent(rateFor({ ...rest, ...(rates?.expected === undefined ? {} : { rates: { expected: rates.expected } }) }, scenario) ?? 0)
}

/** Which fields an account's kind asks for. */
export const asksFor = (h: Household, a: Account) => ({
  importKey: a.kind !== "investment" && a.kind !== "asset", downloadPage: downloadsStatements(h, a), cardNumbers: ["creditCard", "chequing", "savings"].includes(a.kind),
  // What comes out of anything but a TFSA, or of investments outside a plan, is on someone's tax return.
  whose: h.retirement?.partner !== undefined && (a.registration ? a.registration !== "tfsa" : a.kind === "investment")
})

export const howPaid = [
  { id: "payAsYouGo", name: "Each purchase, a few days later" }, { id: "statementInFull", name: "Statement in full on the due date" }, { id: "none", name: "Not modelled" }
] as const
export const habitToStart = (how: (typeof howPaid)[number]["id"]): Account["cardHabit"] =>
  how === "none" ? undefined : how === "payAsYouGo" ? { kind: how, lagDays: 2 } : { kind: how, statementDay: 20, dueDay: 15 }
export const dayWords = ordinal

// ── What goes in on schedule ────────────────────────────────────────────────────────────────────────────────────────

export interface Contribution {
  readonly item: ScheduledItem
  readonly says: string
  /** Undefined for a transfer whose size is worked out on its day. */
  readonly amount: Cents | undefined
}
export const contributionsTo = (h: Household, id: AccountId): ReadonlyArray<Contribution> => h.scheduling.items.flatMap((item): ReadonlyArray<Contribution> => {
  const { flow } = item
  if (flow.kind === "transfer" ? flow.to !== id : flow.kind !== "income" || flow.account !== id) return []
  const from = flow.kind === "transfer" ? ` from ${findAccount(h.ledger, flow.from)?.name ?? "another account"}` : ""
  return [{ item, says: `${recurrenceLabel(item.schedule.recurrence)}${from}${item.sizing === "asNeeded" ? ", as needed" : item.sizing === "wholeBalance" ? ", everything in it" : ""}${item.isActive ? "" : " · paused"}`, amount: item.sizing === undefined ? typicalAmount(item.amount) : undefined }]
})

export const addContribution = (h: Household, id: AccountId, today: Day, fresh: Fresh): Result.Result<Dealt & { readonly item: ScheduledItemId }, NotDealt> => {
  const from = mainAccount(h), to = findAccount(h.ledger, id)
  if (!from || !to || from.id === id) return Result.fail(new NotDealt({ message: "It needs a chequing account to come from." }))
  const item: ScheduledItem = {
    id: fresh.id() as ScheduledItemId, name: `${to.name} contribution`, detail: "", note: "", flow: { kind: "transfer", from: from.id, to: id }, amount: { kind: "fixed", amount: Money.zero },
    schedule: { recurrence: { kind: "monthly", on: { kind: "day", day: 1 } }, shift: "keep", calendar: "bank", start: today, end: { kind: "never" } }, matchText: [], isEstimate: false, isActive: true
  }
  return Result.map(doing(h, { domain: "scheduling", command: { kind: "addItem", item } }, `Added “${item.name}”. Give it an amount.`), (dealt) => ({ ...dealt, item: item.id }))
}
