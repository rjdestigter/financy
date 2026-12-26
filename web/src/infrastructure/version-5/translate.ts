import { Match } from "effect"
import type { CategoryPlan } from "../../contexts/budgeting/index.ts"
import { mortgageLines } from "../../contexts/forecast/index.ts"
import type { BankLink } from "../../contexts/importing/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { fileVersion } from "../../contexts/household/index.ts"
import {
  type Account, type AccountPosting, type BankFacts, type CardPaymentMove, type Category, countsSinceKnown, type Line,
  type OpeningEntry, type Posting, type RecordedEntry, type RowPart
} from "../../contexts/ledger/index.ts"
import { withoutBonusInSalary } from "../../contexts/payroll/index.ts"
import type { Flow, ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type CategoryId, type Cents, Days, type EntryId, Money } from "../../shared-kernel/index.ts"
import type { Account5, Category5, File5, Line5, Rule5, Transaction5 } from "./file.ts"
import { findMoves, type Move } from "./moves.ts"

/*
 * A version 5 household, said in this app's words. Every account has the same balance on every day from the day it was
 * last known, and every transaction keeps its id, day, words and links.
 */

type Defined<T> = { [K in keyof T]: Exclude<T[K], undefined> }

/** Leaves out what's missing, so an optional key is either there with a value or not there. */
const present = <T extends object>(fields: T): Partial<Defined<T>> =>
  Object.fromEntries(Object.entries(fields).filter(([, v]) => v !== undefined)) as Partial<Defined<T>>

const hasAny = (o: object): boolean => Object.keys(o).length > 0

// ── Accounts ────────────────────────────────────────────────────────────────────────────────────────────────────────

type OldMove = NonNullable<Account5["movedCardPayments"]>[number]

const cardMove = (m: OldMove): ReadonlyArray<CardPaymentMove> => {
  const isCharge = m.rule !== undefined && m.charge !== undefined
  if (m.statement !== undefined) return isCharge ? [] : [{ kind: "statement", closing: m.statement, to: m.to }]
  return m.rule !== undefined && m.charge !== undefined
    ? [{ kind: "charge", item: m.rule, nominal: m.charge, to: m.to }]
    : []
}

const account = (a: Account5): Account => {
  const rates = present({ expected: a.interestRate, conservative: a.interestRateLow, optimistic: a.interestRateHigh })
  return {
    id: a.id,
    name: a.name,
    kind: a.kind,
    known: { amount: a.balance, day: a.balanceDate, ...present({ setAt: a.balanceSetAt }) },
    includeInCash: a.includeInCash,
    ...present({
      waitingForBalance: a.waitingForBalance,
      lowBalanceAlert: a.lowBalanceAlert,
      registration: a.registration,
      owner: a.owner,
      rates: hasAny(rates) ? rates : undefined,
      cardHabit: a.cardHabit,
      paidFrom: a.paidFrom,
      movedPayments: a.movedCardPayments?.flatMap(cardMove)
    })
  }
}

const bankLink = (a: Account5): ReadonlyArray<BankLink> => {
  const known = present({
    importKey: a.importKey, cardNumbers: a.cardNumbers, csv: a.csvMapping, downloadPage: a.downloadPage
  })
  return hasAny(known) ? [{ account: a.id, ...known }] : []
}

/**
 * What an account held before its first entry: the balance it's known to have had, less every row that was already in it.
 * So its entries add up to that balance on that day, and to what the version 5 rule gives on every day after.
 */
const opening = (a: Account5, rows: ReadonlyArray<Transaction5>): OpeningEntry => {
  const known = account(a).known
  const alreadyIn = rows.filter((t) => !countsSinceKnown(known, { day: t.date, ...present({ recordedAt: t.recordedAt }) }))
  return {
    kind: "opening",
    // The account's own id, so importing a file twice gives the same household.
    id: a.id as string as EntryId,
    account: a.id,
    day: Days.addDays(rows.reduce((first, t) => (t.date < first ? t.date : first), Days.addDays(known.day, 1)), -1),
    amount: Money.subtract(known.amount, Money.sum(alreadyIn.map((t) => t.amount))),
    workedBackFrom: { day: known.day, ...present({ setAt: known.setAt }) }
  }
}

// ── Transactions ────────────────────────────────────────────────────────────────────────────────────────────────────

type Known = (id: CategoryId | undefined) => CategoryId | undefined

interface Telling {
  readonly known: Known
  /** One of the mortgage's regular payments: version 5 worked out what it was made of again each time it saved. */
  readonly isPayment: (t: Transaction5) => boolean
}

/** What the Mac app writes in the note of what it records by itself. Someone who typed it in anew has another. */
const recordedByItself = "Recorded automatically"

const accountPosting = (t: Transaction5): AccountPosting => {
  const bank: BankFacts = present({
    fingerprint: t.importHash,
    description: t.bankDescription,
    balance: t.bankBalance,
    foreignAmount: t.foreignAmount
  })
  return {
    to: "account",
    account: t.accountID,
    amount: t.amount,
    row: t.id,
    ...present({
      bank: hasAny(bank) ? bank : undefined,
      settles: t.ruleID && { item: t.ruleID, ...present({ nominal: t.fulfills }) },
      recordedAt: t.recordedAt,
      receipt: t.receiptID,
      isEstimated: (t.memo === recordedByItself && !t.importHash && t.ruleID !== undefined) || undefined,
      needsReview: t.needsReview || undefined,
      awaitingReview: t.awaitingReview
    })
  }
}

/** Where a part of a row's money went: the posting is the other side of it. */
const counterpart = (t: Transaction5, { amount, category, line }: RowPart): Posting => {
  const side = { amount: Money.negate(amount), ...present({ line }) }
  if (t.isTransfer) return { to: "transit", ...side, ...present({ category }) }
  return category ? { to: "category", category, ...side } : { to: "unfiled", ...side }
}

const line = (l: Line5, follows: boolean, workedOut: boolean): Line => ({
  id: l.id,
  name: l.name,
  ...present({
    quantity: l.quantity, unit: l.unit, billLine: l.billLineID, item: l.itemID, followsPayment: follows || undefined,
    workedOut: workedOut || undefined
  })
})

/** What a row was made of: its lines, and what they leave of it. */
const partsOf = (t: Transaction5, { isPayment, known }: Telling): ReadonlyArray<RowPart> => {
  const filedUnder = known(t.categoryID)
  // A line's amount is positive in its transaction's direction.
  const signed = (l: Line5): Cents => (t.amount < 0 ? Money.negate(l.amount) : l.amount)
  const lines = t.lines ?? [], isWorkedOut = isPayment(t) && lines.every((l) => l.quantity === undefined && l.unit === undefined && mortgageLines.has(l.name))
  const rest = Money.subtract(t.amount, Money.sum(lines.map(signed)))
  return [
    ...lines.map((l) => {
      const own = known(l.categoryID)
      return { amount: signed(l), line: line(l, own === undefined, isWorkedOut), ...present({ category: own ?? filedUnder }) }
    }),
    ...(lines.length === 0 || rest !== 0 ? [{ amount: rest, ...present({ category: filedUnder }) }] : [])
  ]
}

const singleSided = (t: Transaction5, telling: Telling): RecordedEntry => {
  const parts = partsOf(t, telling), { known } = telling
  const showsRest = parts.some((p) => p.line === undefined)
  return {
    kind: "recorded",
    id: t.id as string as EntryId,
    day: t.date,
    payee: t.payee,
    memo: t.memo,
    isMove: t.isTransfer,
    postings: [
      { ...accountPosting(t), ...present({ filedUnder: showsRest ? undefined : known(t.categoryID) }) },
      ...parts.map((p) => counterpart(t, p))
    ]
  }
}

const move = ([from, to]: Move, telling: Telling): RecordedEntry => {
  const { known } = telling
  const differing = (t: Transaction5) =>
    present({
      day: t.date === from.date ? undefined : t.date,
      payee: t.payee === from.payee ? undefined : t.payee,
      memo: t.memo === from.memo ? undefined : t.memo,
      filedUnder: known(t.categoryID),
      parts: t.lines?.length ? partsOf(t, telling) : undefined
    })
  return {
    kind: "recorded",
    id: from.id as string as EntryId,
    day: from.date,
    payee: from.payee,
    memo: from.memo,
    isMove: true,
    postings: [{ ...accountPosting(from), ...differing(from) }, { ...accountPosting(to), ...differing(to) }]
  }
}

// ── Categories ──────────────────────────────────────────────────────────────────────────────────────────────────────

const category = (all: ReadonlySet<CategoryId>) => (c: Category5): Category => {
  const shared = { id: c.id, name: c.name, ...present({ archived: c.archived, role: c.role }) }
  return c.parentID !== undefined && c.parentID !== c.id && all.has(c.parentID)
    ? { kind: "inside", parent: c.parentID, ...shared }
    : { kind: "top", isIncome: c.isIncome, isIrregular: c.isIrregular, colorKey: c.colorKey, ...shared }
}

const plan = (c: Category5): CategoryPlan => ({
  category: c.id,
  monthly: c.monthlyBudget,
  ...present({
    since: c.planSince,
    history: c.planHistory,
    only: c.monthPlans,
    placement: c.budgetKind,
    placementSince: c.budgetKindSince,
    potStart: c.potStart,
    potOpening: c.potOpening
  })
})

// ── Scheduled items ─────────────────────────────────────────────────────────────────────────────────────────────────

const flow = (r: Rule5): Flow =>
  Match.value(r.direction).pipe(
    Match.when("income", (): Flow => ({ kind: "income", account: r.accountID })),
    Match.when("expense", (): Flow => ({ kind: "expense", account: r.accountID })),
    Match.when("transfer", (): Flow => ({ kind: "transfer", from: r.accountID, ...present({ to: r.toAccountID }) })),
    Match.exhaustive
  )

const scheduledItem = (r: Rule5): ScheduledItem => ({
  id: r.id,
  name: r.name,
  detail: r.detail,
  note: r.note,
  flow: flow(r),
  amount: r.amount,
  schedule: r.schedule,
  matchText: r.matchText,
  isEstimate: r.isEstimate,
  isActive: r.isActive,
  ...present({
    category: r.categoryID,
    amountVaries: r.amountVaries,
    sizing: r.wholeBalance ? "wholeBalance" as const : r.asNeeded ? "asNeeded" as const : undefined,
    skipped: r.skipped,
    moved: r.moved,
    recordsItselfFrom: r.autoRecordFrom,
    recordedByApp: r.autoRecorded,
    runsForLife: r.runsForLife,
    tookOver: r.tookOver?.map((t) => ({ item: t.id, end: t.end })),
    rises: r.rises,
    owner: r.owner,
    keptWithBudget: r.keptWithBudget
  })
})

// ── The household ───────────────────────────────────────────────────────────────────────────────────────────────────

const recordedEntries = (f: File5): ReadonlyArray<RecordedEntry> => {
  const ids = new Set(f.categories.map((c) => c.id))
  const known: Known = (id) => (id !== undefined && ids.has(id) ? id : undefined)
  const telling: Telling = { known, isPayment: (t) => t.ruleID !== undefined && t.ruleID === f.mortgage?.paymentRuleID && t.accountID === f.mortgage.payFromAccountID && t.amount < 0 }
  const accounts = new Set(f.accounts.map((a) => a.id))
  const destinations = new Map(f.rules.flatMap((r) => (r.toAccountID && accounts.has(r.toAccountID) ? [[r.id, r.toAccountID] as const] : [])))
  const moves = findMoves(f.transactions, accounts, (t) => t.ruleID && destinations.get(t.ruleID))
  const byLeaving = new Map(moves.map((m) => [m[0].id, m]))
  const arriving = new Set(moves.map((m) => m[1].id))
  return f.transactions.filter((t) => !arriving.has(t.id)).map((t) => {
    const joined = byLeaving.get(t.id)
    return joined ? move(joined, telling) : singleSided(t, telling)
  })
}

export const translate = (f: File5): Household => {
  const rows = Map.groupBy(f.transactions, (t) => t.accountID)
  const { settings: s } = f
  return {
    version: fileVersion,
    ledger: {
      accounts: f.accounts.map(account),
      categories: f.categories.map(category(new Set(f.categories.map((c) => c.id)))),
      entries: [...f.accounts.map((a) => opening(a, rows.get(a.id) ?? [])), ...recordedEntries(f)]
    },
    scheduling: { items: f.rules.map(scheduledItem), ...present({ recordedThrough: f.autoRecordedThrough }) },
    billing: f.rules
      .filter((r) => r.bill !== undefined || r.bills !== undefined)
      .map((r) => ({ item: r.id, ...present({ template: r.bill, received: r.bills }) })),
    budget: { plans: f.categories.map(plan), ...present({ book: f.budgetBook }) },
    importing: { links: f.accounts.flatMap(bankLink), payeeRules: f.payeeRules, history: f.imports },
    purchases: present({ catalogue: f.items, receipts: f.receipts }),
    payroll: present({ main: f.payroll && withoutBonusInSalary(f.payroll), others: f.otherJobs?.map(withoutBonusInSalary) }),
    investments: {
      links: f.accounts.flatMap((a) =>
        a.wealthsimpleID === undefined ? [] : [{ account: a.id, wealthsimple: a.wealthsimpleID }]
      ),
      ...present({ wealthsimple: f.wealthsimple })
    },
    assistance: present({ mayRead: s.claudeReads, mayChange: s.claudeActs, activity: f.assistantActivity }),
    // A file from before provinces were a choice is an Alberta one.
    daysOff: { province: s.province ?? "AB", holidayOverrides: s.holidayOverrides, extraDaysOff: s.extraDaysOff },
    preferences: {
      lookAheadDays: s.lookAheadDays,
      projectionMonths: s.projectionMonths,
      ...present({
        rateScenario: s.rateScenario,
        setupPending: s.setupPending,
        nextSteps: s.nextSteps,
        budgetAccount: s.budgetAccountID,
        importFromDownloads: s.importFromDownloads
      })
    },
    ...present({ mortgage: f.mortgage, retirement: f.retirement })
  }
}
