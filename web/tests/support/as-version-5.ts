import type { Household } from "../../src/contexts/household/index.ts"
import { register, type RegisterRow } from "../../src/contexts/ledger/index.ts"
import type { File5 } from "../../src/infrastructure/version-5/index.ts"

/*
 * A household said back in version 5's words. The app never does this: it's how the checks show that bringing a file
 * over loses nothing.
 */

type Transaction5 = File5["transactions"][number]

const clean = <T>(o: object): T => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined)) as T

const transaction = (r: RegisterRow, pairs: ReadonlyMap<string, string>): Transaction5 => {
  const p = r.posting
  const lines = r.parts.flatMap((part) => part.line === undefined ? [] : [clean({
    id: part.line.id,
    name: part.line.name,
    amount: r.amount < 0 ? -part.amount : part.amount,
    categoryID: part.line.followsPayment ? undefined : part.category,
    quantity: part.line.quantity,
    unit: part.line.unit,
    billLineID: part.line.billLine,
    itemID: part.line.item
  })])
  return clean({
    id: r.row, accountID: r.account, date: r.day, payee: r.payee, amount: r.amount, categoryID: r.category,
    isTransfer: r.isMove, ruleID: p.settles?.item, fulfills: p.settles?.nominal, memo: r.memo,
    bankBalance: p.bank?.balance, foreignAmount: p.bank?.foreignAmount, needsReview: p.needsReview ?? false,
    awaitingReview: p.awaitingReview, importHash: p.bank?.fingerprint, bankDescription: p.bank?.description,
    recordedAt: p.recordedAt, pairID: pairs.get(r.row), lines: lines.length ? lines : undefined, receiptID: p.receipt
  })
}

/** `linked`: the link each row had in the original file, since the ledger joins more sides than that. */
export const asVersion5 = (h: Household, linked: ReadonlyMap<string, string>): File5 => {
  const rows = register(h.ledger)
  const pairs = new Map(
    [...Map.groupBy(rows, (r) => r.entry).values()].flatMap(([a, b]): Array<[string, string]> =>
      // Only a pair that's one entry now says its link back.
      a && b && linked.has(a.row) ? [[a.row, linked.get(a.row)!], [b.row, linked.get(a.row)!]] : [])
  )
  const top = (id: string) => {
    let c = h.ledger.categories.find((x) => x.id === id)
    while (c?.kind === "inside") { const up = c.parent; c = h.ledger.categories.find((x) => x.id === up) }
    return c
  }
  const p = h.preferences
  return clean({
    version: 5,
    accounts: h.ledger.accounts.map((a) => {
      const link = h.importing.links.find((l) => l.account === a.id)
      return clean({
        id: a.id, name: a.name, kind: a.kind, balance: a.known.amount, balanceDate: a.known.day,
        balanceSetAt: a.known.setAt, lowBalanceAlert: a.lowBalanceAlert, includeInCash: a.includeInCash,
        cardHabit: a.cardHabit, paidFrom: a.paidFrom, importKey: link?.importKey, cardNumbers: link?.cardNumbers,
        csvMapping: link?.csv, downloadPage: link?.downloadPage, interestRate: a.rates?.expected,
        interestRateLow: a.rates?.conservative, interestRateHigh: a.rates?.optimistic, registration: a.registration,
        owner: a.owner, waitingForBalance: a.waitingForBalance,
        wealthsimpleID: h.investments.links.find((l) => l.account === a.id)?.wealthsimple,
        movedCardPayments: a.movedPayments?.map((m) =>
          m.kind === "statement" ? { statement: m.closing, to: m.to } : { rule: m.item, charge: m.nominal, to: m.to })
      })
    }),
    transactions: rows.map((r) => transaction(r, pairs)),
    categories: h.ledger.categories.map((c) => {
      const plan = h.budget.plans.find((x) => x.category === c.id)
      const tone = top(c.id)
      return clean({
        id: c.id, name: c.name, group: tone?.name, parentID: c.kind === "inside" ? c.parent : undefined,
        monthlyBudget: plan?.monthly, isIncome: tone?.kind === "top" && tone.isIncome,
        isIrregular: tone?.kind === "top" && tone.isIrregular, colorKey: tone?.kind === "top" ? tone.colorKey : "",
        archived: c.archived, role: c.role, budgetKind: plan?.placement, budgetKindSince: plan?.placementSince,
        monthPlans: plan?.only, planSince: plan?.since, planHistory: plan?.history, potStart: plan?.potStart,
        potOpening: plan?.potOpening
      })
    }),
    rules: h.scheduling.items.map((i) => {
      const biller = h.billing.find((b) => b.item === i.id)
      return clean({
        id: i.id, name: i.name, detail: i.detail, note: i.note, direction: i.flow.kind, amount: i.amount,
        schedule: i.schedule, accountID: i.flow.kind === "transfer" ? i.flow.from : i.flow.account,
        toAccountID: i.flow.kind === "transfer" ? i.flow.to : undefined, categoryID: i.category, matchText: i.matchText,
        isEstimate: i.isEstimate, isActive: i.isActive, amountVaries: i.amountVaries, skipped: i.skipped, moved: i.moved,
        autoRecordFrom: i.recordsItselfFrom, autoRecorded: i.recordedByApp,
        asNeeded: i.sizing === "asNeeded" || undefined, wholeBalance: i.sizing === "wholeBalance" || undefined,
        runsForLife: i.runsForLife, tookOver: i.tookOver?.map((t) => ({ id: t.item, end: t.end })), rises: i.rises,
        owner: i.owner, keptWithBudget: i.keptWithBudget, bill: biller?.template, bills: biller?.received
      })
    }),
    payeeRules: h.importing.payeeRules,
    mortgage: h.mortgage,
    settings: clean({
      ...h.daysOff, lookAheadDays: p.lookAheadDays, projectionMonths: p.projectionMonths, rateScenario: p.rateScenario,
      claudeReads: h.assistance.mayRead, claudeActs: h.assistance.mayChange, setupPending: p.setupPending,
      nextSteps: p.nextSteps, budgetAccountID: p.budgetAccount, importFromDownloads: p.importFromDownloads
    }),
    imports: h.importing.history,
    items: h.purchases.catalogue,
    receipts: h.purchases.receipts,
    payroll: h.payroll.main,
    otherJobs: h.payroll.others,
    wealthsimple: h.investments.wealthsimple,
    retirement: h.retirement,
    budgetBook: h.budget.book,
    autoRecordedThrough: h.scheduling.recordedThrough,
    assistantActivity: h.assistance.activity
  })
}
