import { businessCalendar } from "../contexts/calendar/index.ts"
import type { Household } from "../contexts/household/index.ts"
import {
  type Account, type AccountKind, balancesOn, categoryPath, findAccount, settledCount, statement, type StatementLine
} from "../contexts/ledger/index.ts"
import { directionIn, expectedPayments, type ExpectedPayment } from "../contexts/scheduling/index.ts"
import { type AccountId, type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"

/* What the window shows of the accounts. Worked out from the household each time; nothing here is saved. */

export interface AccountGroup {
  readonly name: string
  /** What's owed is shown as a positive total. */
  readonly total: Cents
  readonly accounts: ReadonlyArray<{ readonly account: Account; readonly balance: Cents }>
}

const groups: ReadonlyArray<{ name: string; owed: boolean; kinds: ReadonlyArray<AccountKind> }> = [
  { name: "Cash", owed: false, kinds: ["chequing", "savings", "cash"] },
  { name: "Investments", owed: false, kinds: ["investment"] },
  { name: "Home & assets", owed: false, kinds: ["asset"] },
  { name: "Credit cards owed", owed: true, kinds: ["creditCard"] },
  { name: "Loans owed", owed: true, kinds: ["mortgage", "loan"] }
]

export const accountGroups = (h: Household, today: Day): ReadonlyArray<AccountGroup> => {
  const balances = balancesOn(h.ledger, today)
  return groups.flatMap(({ kinds, name, owed }) => {
    const accounts = h.ledger.accounts
      .filter((a) => kinds.includes(a.kind))
      .map((account) => ({ account, balance: balances.get(account.id) ?? Money.zero }))
    const total = Money.sum(accounts.map((a) => a.balance))
    return accounts.length === 0 ? [] : [{ name, total: owed ? Money.negate(total) : total, accounts }]
  })
}

export interface ComingUp {
  readonly payment: ExpectedPayment
  /** Signed for this account, or why there's none yet: it's worked out on its day, or from the household's pay. */
  readonly amount: Cents | "asNeeded" | "fromPay"
}

export interface AccountView {
  readonly account: Account
  readonly balance: Cents
  /** Newest first, up to today. */
  readonly past: ReadonlyArray<StatementLine>
  /** Scheduled payments, soonest first. */
  readonly comingUp: ReadonlyArray<ComingUp>
  readonly categoryName: (id: Parameters<ReturnType<typeof categoryPath>>[0]) => string
}

/** How far ahead scheduled payments are listed. */
export const daysAhead = 60
/** Prices go up this much a year unless the household's plan says otherwise. */
const usualInflation = 0.021

export const accountView = (h: Household, id: AccountId, today: Day): AccountView | undefined => {
  const account = findAccount(h.ledger, id)
  if (!account) return undefined
  const expecting = {
    from: today,
    through: Days.addDays(today, daysAhead),
    calendar: businessCalendar(h.daysOff),
    settled: settledCount(h.ledger),
    inflation: h.retirement?.inflation ?? usualInflation
  }
  // Pay sets what these come to; the item's own amount isn't used while it does.
  const paidByJob = new Set([h.payroll.main, ...(h.payroll.others ?? [])].map((job) => job?.ruleID))
  // The mortgage's payments are worked out from its terms, which this doesn't do yet.
  const ofMortgage = new Set([h.mortgage?.paymentRuleID, ...(h.mortgage?.extras ?? []).map((e) => e.id)])
  return {
    account,
    balance: balancesOn(h.ledger, today).get(id) ?? Money.zero,
    past: statement(h.ledger, id).filter((l) => l.day <= today).toReversed(),
    comingUp: h.scheduling.items
      .filter((item) => !ofMortgage.has(item.id))
      .flatMap((item): ReadonlyArray<ComingUp> => {
        const way = directionIn(item, id)
        return way === undefined ? [] : expectedPayments(item, expecting).map((payment) => ({
          payment,
          amount: paidByJob.has(item.id)
            ? "fromPay"
            : payment.amount === undefined
            ? "asNeeded"
            : way === "in" ? payment.amount : Money.negate(payment.amount)
        }))
      })
      .toSorted((a, b) => a.payment.day - b.payment.day),
    categoryName: categoryPath(h.ledger.categories)
  }
}
