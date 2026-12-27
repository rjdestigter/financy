import { Result } from "effect"
import { change, type Household, type HouseholdCommand, jobsOf } from "../../contexts/household/index.ts"
import { afterBill, type AfterBill, isImported, register, type RegisterRow } from "../../contexts/ledger/index.ts"
import {
  comparedWithCalculator, employmentOn, grossOf, hasQPIP, isNear, isOnlyOneTime, type Job, type PayLineKind, type PayStatement
} from "../../contexts/payroll/index.ts"
import { isIn, type ScheduledItem } from "../../contexts/scheduling/index.ts"
import { type Day, Days, type EntryId, Money, nameKey, type PartId } from "../../shared-kernel/index.ts"
import { type Dealt, type Fresh, NotDealt, together } from "../dealing.ts"
import { asLines } from "../bills/expected-bills.ts"
import { bonusOf, paysNear, regularPayFor } from "./deposits.ts"
import { depositOf, payCharges, payRoles, paysThrough } from "./job-pays.ts"
import { adding, jobFor, paysIn, unusedDeposits } from "./jobs.ts"

/*
 * Filing a pay statement with the job it's from: coming pays follow it, and its deposit is said to be the pay and what came off it. Money
 * that moved stays as it was.
 */

/** A statement as it's read, before it has a place. */
export interface StatementRead {
  readonly employer: string
  /** The scheduled item it's deposited by, by name, when somebody says so. */
  readonly deposit?: string
  readonly statement: Omit<PayStatement, "id" | "items"> & { readonly items: ReadonlyArray<Omit<PayStatement["items"][number], "id">> }
}

// ── Whose it is ─────────────────────────────────────────────────────────────────────────────────────────────────────

/** The only one whose name has the other in it, whichever is longer: "Maple Widgets" on one, "Maple Widgets Ltd." on the other. */
const likeOne = <A>(all: ReadonlyArray<A>, nameOf: (a: A) => string, name: string): A | undefined => {
  const e = nameKey(name), near = e === "" ? [] : all.filter((a) => {
    const k = nameKey(nameOf(a))
    return k !== "" && (e.includes(k) || k.includes(e))
  })
  return near.length === 1 ? near[0] : undefined
}

const depositNamed = (h: Household, { deposit, employer }: StatementRead): ScheduledItem | undefined => {
  const income = h.scheduling.items.filter((i) => i.flow.kind === "income" && i.isActive)
  return deposit === undefined ? likeOne(income, (i) => i.name, employer) : income.find((i) => nameKey(i.name) === nameKey(deposit))
}

interface Placed {
  readonly at: number
  /** What makes or completes the job first. */
  readonly before: ReadonlyArray<HouseholdCommand>
}

/** The job a statement is from: by the deposit that's named, by its employer, or by the item it's deposited by. A new one for an item no job has. */
const placeFor = (h: Household, read: StatementRead, fresh: Fresh): Result.Result<Placed, NotDealt> => {
  const jobs = jobsOf(h), item = depositNamed(h, read), unused = unusedDeposits(h)
  const paidBy = item && jobs.find((j) => j.ruleID === item.id)
  const job = (read.deposit === undefined ? undefined : paidBy) ?? jobs.find((j) => nameKey(j.employer) === nameKey(read.employer)) ?? likeOne(jobs, (j) => j.employer, read.employer) ?? paidBy
  if (!job && item && unused.includes(item)) {
    return Result.succeed({ at: jobs.length, before: [adding(h, jobFor({ employer: read.employer, periodsPerYear: paysIn(item), ruleID: item.id }), fresh)] })
  }
  const only = job ?? (jobs.length === 1 ? jobs[0] : undefined)
  if (!only) {
    return Result.fail(new NotDealt({
      message: `No job or scheduled income matches “${read.employer}”. Say which one the pay is deposited by${unused.length === 0 ? "." : `: ${unused.map((i) => i.name).join(", ")}.`}`
    }))
  }
  const at = jobs.indexOf(only), isFree = only.ruleID === undefined && item !== undefined && unused.includes(item)
  return Result.succeed({ at, before: isFree ? [{ domain: "payroll", command: { kind: "editJob", at, details: { ruleID: item.id } } }] : [] })
}

// ── Its deposit ─────────────────────────────────────────────────────────────────────────────────────────────────────

/** What becomes of the deposit of a statement that's filed, when it's here already. */
const depositAlready = (h: Household, job: Job, s: PayStatement, { id }: Fresh): AfterBill | undefined => {
  const item = depositOf(h, job)
  if (!item || item.flow.kind !== "income") return undefined
  const { account } = item.flow, { categories } = h.ledger, ours = new Set(categories.flatMap((c) => (c.role && payRoles.has(c.role) ? [c.id] : [])))
  // Lines that someone wrote stay.
  const isOpen = ({ parts }: RegisterRow): boolean => parts.every((p) => !p.line || (p.category !== undefined && ours.has(p.category)))
  // One the app recorded can have been put at nothing by an earlier copy.
  const isPay = ({ amount, posting }: RegisterRow): boolean => amount > 0 || (amount === 0 && posting.isEstimated === true && posting.settles !== undefined)
  // The bank's own words say whether an unmatched one is the job's. What a person typed can be called anything.
  const isSaid = ({ memo, payee, posting }: RegisterRow): boolean => posting.settles !== undefined || !isImported(posting) || item.matchText.length === 0 || isIn(`${payee} ${memo}`, item.matchText)
  const near = register(h.ledger).filter((r) => r.account === account && !r.isMove && isPay(r) && isSaid(r) && isNear(s, r.day) && isOpen(r) && (r.posting.settles?.item ?? item.id) === item.id)
    .toSorted((a, b) => Math.abs(a.day - s.payDate) - Math.abs(b.day - s.payDate))
  const isWhole = (r: RegisterRow): boolean => r.amount === s.net
  const charged = { amount: Money.negate(s.net), lines: asLines(payCharges(categories, s), id) }, { category } = item
  if (isOnlyOneTime(s)) {
    const known = near.find((r) => isWhole(r) && bonusOf(job, r) === s && r.posting.settles && r.posting.settles.nominal === undefined)
    // For no payday, also one that was taken for one before anybody knew. Not the regular pay beside it, when that's as much.
    const found = near.find((r) => isWhole(r) && bonusOf(job, r) === s && (r.posting.settles?.nominal === undefined || !regularPayFor(h, job, r, s, ({ nominal }) => nominal === r.posting.settles?.nominal)))
    return afterBill(charged, { known, isEstimate: false, found }, { settles: { item: item.id }, category })
  }
  const pays = paysNear(h, job, s.payDate), nominal = pays.find((p) => p.pay === s)?.payday
  const paydayOf = (r: RegisterRow): Day | undefined => r.posting.settles?.nominal
  // Taken for another payday, but nearer to this statement than to that one, which has no statement of its own.
  const isMistaken = (r: RegisterRow): boolean => {
    const day = paydayOf(r), other = pays.find((p) => p.payday === day)
    return isWhole(r) && day !== undefined && !(other && (!other.working || Math.abs(other.pay.payDate - r.day) <= Math.abs(s.payDate - r.day)))
  }
  const its = near.filter((r) => nominal !== undefined && paydayOf(r) === nominal)
  const known = its.find(isWhole) ?? (nominal === undefined ? near.find((r) => isWhole(r) && paydayOf(r) !== undefined) : near.some(isMistaken) ? undefined : its[0])
  const by = known?.posting.settles?.nominal, isEstimate = known !== undefined && !isImported(known.posting) && by !== undefined && known.posting.isEstimated === true
  // One that's for no payday, with no bonus of as much, was for the copy that this statement took the place of.
  return afterBill(charged, { known, isEstimate, found: near.find((r) => isWhole(r) && paydayOf(r) === undefined && !bonusOf(job, r) && (!known || isImported(r.posting))) ?? near.find(isMistaken) }, {
    settles: { item: item.id, ...(nominal === undefined ? {} : { nominal }) }, category
  })
}

// ── What's said ─────────────────────────────────────────────────────────────────────────────────────────────────────

/** "The pay calculator agrees with its income tax, CPP and EI to the cent.", and what it can't say. */
export const calculatorWords = (h: Household, job: Job, s: PayStatement): string => {
  const at = employmentOn(s, job, h.daysOff.province), isQuebec = at === "QC", pension = isQuebec ? "QPP" : "CPP", money = Money.formatMoney
  const names: Partial<Record<PayLineKind, string>> = { incomeTax: "Income tax", cpp: pension, cpp2: `${pension}2`, ei: "EI" }
  const before = paysThrough(h, job, s.payDate).map((p) => p.pay)
  const differs = comparedWithCalculator(s, job, before.length > 0 ? before : job.statements, h.daysOff.province).filter((c) => c.stated !== c.calculated)
  return [
    differs.length === 0 ? `The pay calculator agrees with its ${isQuebec ? "" : "income tax, "}${pension} and EI to the cent.`
      : `The pay calculator differs: ${differs.map((c) => `${names[c.kind]} ${money(c.stated)} on the statement, ${money(c.calculated)} calculated`).join("; ")}.`,
    ...(isQuebec ? ["Income tax wasn't compared: the calculator doesn't have the rates and credits in Quebec yet."] : []),
    ...(hasQPIP(s) ? ["QPIP wasn't compared: it isn't worked out yet."] : [])
  ].join(" ")
}

/** What became of a deposit. An assistant that may not read the household hears it without what was deposited. */
const depositWords = (after: AfterBill | undefined, s: PayStatement, item: ScheduledItem | undefined): { readonly full: string; readonly withoutAmounts: string } => {
  const net = Money.formatMoney(s.net), same = (text: string) => ({ full: text, withoutAmounts: text }), left = "so it's left as it is."
  if (after === undefined) return same(`Its deposit isn't here yet (${item?.name ?? "the pay"}, ${net}). It's split when it's imported.`)
  if (after.kind === "kept") return same("What you wrote for its deposit is left as it is.")
  if (after.kind !== "other") return same("Its deposit is split into pay and deductions.")
  const deposit = `The ${Days.mediumDate(after.row.day)} deposit was`
  return { full: `${deposit} ${Money.formatMoney(after.row.amount)}, not ${net}, ${left}`, withoutAmounts: `${deposit} not ${net}, ${left}` }
}

export interface FiledStatement {
  readonly command: HouseholdCommand
  readonly statement: PayStatement
  /** The household and the job with it filed. */
  readonly household: Household
  readonly job: Job
  readonly isReplaced: boolean
  readonly deposit: ReturnType<typeof depositWords>
}
/** What filing a statement with its job does. One for the same day takes its earlier copy's place. */
export const filingStatement = (h: Household, read: StatementRead, fresh: Fresh): Result.Result<FiledStatement, NotDealt> => Result.gen(function*() {
  const refused = Result.mapError(({ message }: { readonly message: string }) => new NotDealt({ message }))
  if (read.employer.trim() === "") return yield* Result.fail(new NotDealt({ message: "The statement doesn't say who the employer is." }))
  const { at, before } = yield* placeFor(h, read, fresh)
  const filed: PayStatement = { ...read.statement, id: fresh.id() as PartId, items: read.statement.items.map((i) => ({ ...i, id: fresh.id() as PartId })) }
  const isReplaced = jobsOf(h)[at]?.statements.some((s) => s.payDate === filed.payDate) === true
  const filing: ReadonlyArray<HouseholdCommand> = [...before, { domain: "payroll", command: { kind: "fileStatement", at, statement: filed } }]
  const now = yield* refused(change(h, together(filing))), jobNow = jobsOf(now)[at]!
  const after = depositAlready(now, jobNow, jobNow.statements.find((x) => x.payDate === filed.payDate)!, fresh)
  const command = after && "split" in after && after.split
    ? together([...filing, { domain: "ledger", command: { kind: "billRow", ...after.split, adjustments: [1, 2, 3].map(() => fresh.id() as EntryId) } }]) : together(filing)
  const household = yield* refused(change(h, command)), job = jobsOf(household)[at]!, statement = job.statements.find((x) => x.payDate === filed.payDate)!
  return { command, statement, household, job, isReplaced, deposit: depositWords(after, statement, depositOf(household, job)) }
})

/** "Filed the pay statement for Nov 30, 2026: $4,000.00 gross, $3,155.00 deposited." */
export const filedWords = ({ isReplaced, statement: s }: FiledStatement): string =>
  `Filed the pay statement for ${Days.mediumDate(s.payDate)}: ${Money.formatMoney(grossOf(s))} gross, ${Money.formatMoney(s.net)} deposited${isReplaced ? ", replacing the copy with that date" : ""}.`

export const fileStatement = (h: Household, read: StatementRead, fresh: Fresh): Result.Result<Dealt, NotDealt> =>
  Result.map(filingStatement(h, read, fresh), (filed) => ({ command: filed.command, says: [filedWords(filed), filed.deposit.full, calculatorWords(filed.household, filed.job, filed.statement)].join(" ") }))
