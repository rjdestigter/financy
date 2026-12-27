import { Array as Arr } from "effect"
import { type Cents, type Day, Days, Money, nameKey } from "../../shared-kernel/index.ts"
import type { BusinessCalendar, Province } from "../calendar/index.ts"
import { itemOccurrences, type PaymentMove, type PaymentOn, type Schedule } from "../scheduling/index.ts"
import { inDollars, toCents } from "./income-tax.ts"
import { employmentIn, type ExpectedSalary, expectedSalary, type Job, paydayStatement, regularPaydays } from "./job.ts"
import {
  benefitsOf, grossOf, isEmployerRRSP, isMonthEnd, isOneTime, isOnlyOneTime, lineOrder, netOf, type Pay, type PayLine,
  type PayLineKind, type PayStatement, totalOf
} from "./pay.ts"
import { type PayTables, withholdingTables } from "./tables/index.ts"
import { newYear, taxedPart, withhold, type Withholding, type YearSoFar } from "./withholding.ts"

/** Where a job's pays are deposited, and when. */
export interface PaidBy {
  readonly schedule: Schedule
  readonly calendar: BusinessCalendar
  /** Where the household is. */
  readonly home: Province
  /** Paydays that were moved by hand, before the item was a job's. */
  readonly moved?: ReadonlyArray<PaymentMove>
  /** Whether a payday's pay isn't coming. */
  readonly isSkipped?: (payday: PaymentOn) => boolean
  /** Nothing is deposited any more: only what the statements say was paid, and the paydays between them. */
  readonly isPaused?: boolean
}

/** How a pay with no statement was worked out. */
export interface PayWorking {
  readonly salary: ExpectedSalary
  /** The statements its deductions and benefits come from, newest first. */
  readonly pattern: ReadonlyArray<PayStatement>
  readonly soFar: YearSoFar
  readonly withholding: Withholding
  /** Where the job is, whose CPP and EI these are. */
  readonly employment: Province
  readonly tables: PayTables
}

/** One of a job's pays. */
export interface JobPay {
  readonly pay: Pay
  /** The day the schedule has it on, before any move. Missing for a statement between paydays: a bonus on its own, say. */
  readonly payday: Day | undefined
  /** 2 for the second pay on one day of the schedule: the 30th and the last day, in a month of 30. */
  readonly turn: number
  /** Missing when the pay is from its statement. */
  readonly working: PayWorking | undefined
  /** It isn't coming, so nothing after it or in its year counts it. This is what it would have been. */
  readonly isSkipped?: true
}

// ── The year so far ─────────────────────────────────────────────────────────────────────────────────────────────────

/** A statement's own year-to-date figure when every line of the kind has one, so earlier statements needn't be there. */
const toDate = ({ items }: Pay, before: Cents, ...kinds: ReadonlyArray<PayLineKind>): Cents => {
  const lines = items.filter((i) => kinds.includes(i.kind))
  const printed = lines.flatMap((i) => (i.yearToDate === undefined ? [] : [i.yearToDate]))
  return lines.length > 0 && printed.length === lines.length ? Money.sum(printed) : Money.add(before, totalOf({ items }, ...kinds))
}

export const afterPay = (soFar: YearSoFar, pay: Pay): YearSoFar => ({
  cpp: toDate(pay, soFar.cpp, "cpp"),
  cpp2: toDate(pay, soFar.cpp2, "cpp2"),
  ei: toDate(pay, soFar.ei, "ei"),
  pensionable: toDate(pay, soFar.pensionable, "earning", "benefit")
})

// ── One pay ahead ───────────────────────────────────────────────────────────────────────────────────────────────────

/** What a job's statements say of the pays to come, found once for all of them. */
interface Past {
  /** With regular pay, newest first. */
  readonly regular: ReadonlyArray<PayStatement>
  /** The ones that say what QPIP is by then, newest first. A bonus on its own does only when it has none. */
  readonly onQPIP: ReadonlyArray<PayStatement>
  readonly paydays: ReadonlyArray<Day>
}

const pastOf = (job: Job): Past => {
  const newest = job.statements.toSorted((a, b) => b.payDate - a.payDate)
  return {
    regular: newest.filter((s) => !isOnlyOneTime(s)),
    onQPIP: newest.filter((s) => !isOnlyOneTime(s) || totalOf(s, "qpip") === 0),
    paydays: regularPaydays(job)
  }
}

/** The statements a coming pay is like: those of the same half of the month, if there are any. */
const patternFor = ({ regular }: Past, payDate: Day): ReadonlyArray<PayStatement> => {
  const same = regular.filter((s) => isMonthEnd(s.payDate) === isMonthEnd(payDate))
  return same.length > 0 ? same : regular
}

const premiums = (s: PayStatement): ReadonlyArray<PayLine> =>
  s.items.filter((i) => i.kind === "qpip" && i.amount > 0).map(({ amount, kind, name }) => ({ amount, kind, name }))

/**
 * QPIP isn't worked out, so it's what the newest statement of the pay's year by then has. It stops once the year's most is
 * paid, so none on that one means none until January, when it's back at what the job last took.
 */
const carriedQPIP = ({ onQPIP }: Past, payDate: Day): ReadonlyArray<PayLine> => {
  const { year } = Days.civil(payDate), last = onQPIP.find((s) => s.payDate <= payDate && Days.civil(s.payDate).year === year)
  return last ? premiums(last) : onQPIP.map(premiums).find((lines) => lines.length > 0) ?? []
}

const lineIf = (name: string, kind: PayLineKind, amount: Cents): ReadonlyArray<PayLine> => amount > 0 ? [{ name, kind, amount }] : []

/** The same amounts as on the last pay like it. A benefit has to be on the last two, for one may have been a gift. */
const copied = ([last, before]: ReadonlyArray<PayStatement>): ReadonlyArray<PayLine> =>
  (last?.items ?? []).filter((i) => i.amount > 0 && (i.kind === "deduction"
    || (i.kind === "benefit" && !isEmployerRRSP(i) && (!before || before.items.some((b) => b.kind === "benefit" && b.amount > 0 && nameKey(b.name) === nameKey(i.name))))))
    .map(({ amount, kind, name }) => ({ amount, kind, name }))

/** Less of what's taken by choice, for a pay that doesn't stretch to it: of the RRSP first, then of other deductions. */
const without = (items: ReadonlyArray<PayLine>, short: Cents): ReadonlyArray<PayLine> => {
  const [left, rrsp] = Arr.mapAccum(items, short, (still, line) => {
    const less = line.kind === "rrsp" ? Money.cents(Math.min(still, line.amount)) : Money.zero
    return [Money.subtract(still, less), { ...line, amount: Money.subtract(line.amount, less) }]
  })
  return Arr.mapAccum(rrsp, left, (still, line) => {
    const less = line.kind === "deduction" ? Money.cents(Math.min(still, line.amount)) : Money.zero
    return [Money.subtract(still, less), { ...line, amount: Money.subtract(line.amount, less) }]
  })[1].filter((line) => line.amount > 0)
}

/**
 * A pay's lines with what's withheld on them. No pay takes money out of the account, so where there's too little for all of
 * it, less goes into the RRSP. That can bring some income tax back, so it's worked out again until it fits.
 */
const withheldFrom = (
  known: ReadonlyArray<PayLine>, withheld: (lines: ReadonlyArray<PayLine>) => Withholding, linesOf: (w: Withholding) => ReadonlyArray<PayLine>
): { readonly items: ReadonlyArray<PayLine>; readonly withholding: Withholding } => {
  const withholding = withheld(known), items = [...known, ...linesOf(withholding)].toSorted((a, b) => lineOrder.indexOf(a.kind) - lineOrder.indexOf(b.kind)), net = netOf({ items })
  const less = net < 0 ? without(known, Money.negate(net)) : known
  return totalOf({ items: less }, "rrsp", "deduction") === totalOf({ items: known }, "rrsp", "deduction") ? { items, withholding } : withheldFrom(less, withheld, linesOf)
}

const payAhead = (job: Job, past: Past, { home, schedule }: PaidBy, payDate: Day, soFar: YearSoFar): { readonly pay: Pay; readonly working: PayWorking } => {
  const pattern = patternFor(past, payDate), like = pattern[0]?.items ?? []
  const named = (usual: string, is: (line: PayLine) => boolean): string => like.find(is)?.name ?? usual
  const ofKind = (kind: PayLineKind) => (line: PayLine): boolean => line.kind === kind
  const salary = expectedSalary(job, payDate, schedule.start, past.paydays), gross = inDollars(salary.gross)
  const known: ReadonlyArray<PayLine> = [
    { name: named("Regular", (i) => i.kind === "earning" && !isOneTime(i)), kind: "earning", amount: salary.gross },
    ...lineIf(named("RRSP", ofKind("rrsp")), "rrsp", toCents(gross * job.rrspRate)),
    ...copied(pattern),
    ...carriedQPIP(past, payDate),
    ...lineIf(named("Employer RRSP", isEmployerRRSP), "benefit", toCents(gross * job.employerRRSPRate))
  ]
  const employment = employmentIn(job, home), tables = withholdingTables(payDate, employment)
  const { items, withholding } = withheldFrom(known, (lines) => withhold(taxedPart({ items: lines }), soFar, job.periodsPerYear, tables), (withholding) => [
    ...lineIf(named("Income tax", ofKind("incomeTax")), "incomeTax", withholding.incomeTax),
    ...lineIf(named("CPP", ofKind("cpp")), "cpp", withholding.cpp),
    ...lineIf(named("CPP2", ofKind("cpp2")), "cpp2", withholding.cpp2),
    ...lineIf(named("EI", ofKind("ei")), "ei", withholding.ei)
  ])
  return { pay: { payDate, items, net: netOf({ items }) }, working: { salary, pattern, soFar, withholding, employment, tables } }
}

// ── Every pay ───────────────────────────────────────────────────────────────────────────────────────────────────────

interface DayPaid {
  readonly day: Day
  readonly payday: Day | undefined
  readonly turn: number
  readonly statement: PayStatement | undefined
  readonly isSkipped: boolean
}

/** Each payday with its statement, and the statements that are no payday's on days of their own, in order. */
const daysPaid = (job: Job, { calendar, isPaused = false, isSkipped, moved = [], schedule }: PaidBy, from: Day, through: Day): ReadonlyArray<DayPaid> => {
  const [taken, paydays] = Arr.mapAccum(itemOccurrences({ schedule, moved }, from, through, calendar), new Set<PayStatement>() as ReadonlySet<PayStatement>, (used, o) => {
    const statement = paydayStatement(job, o.actual, used)
    return [statement ? new Set([...used, statement]) : used, { day: statement?.payDate ?? o.actual, payday: o.nominal, turn: o.turn, statement, isSkipped: !statement && isSkipped?.(o) === true }]
  })
  const between = job.statements.filter((s) => !taken.has(s) && s.payDate <= through).map((s) => ({ day: s.payDate, payday: undefined, turn: 1, statement: s, isSkipped: false }))
  const last = isPaused ? job.statements.reduce((d, s) => Math.max(d, s.payDate), -Infinity) : Infinity
  return [...paydays.filter((p) => p.day <= last), ...between].toSorted((a, b) => a.day - b.day)
}

/**
 * Every pay of a job from the January of its first statement, or of its start, through a day: its statement where there is
 * one, else worked out. They're worked out in order, because CPP and EI follow from everything paid before in the year, and
 * that has the paydays before a statement in it too. One that's skipped is marked, and nothing after it follows from it.
 */
export const paysOf = (job: Job, by: PaidBy, through: Day): ReadonlyArray<JobPay> => {
  if (job.statements.length === 0 && job.salary.length === 0) return []
  const firstYear = Math.min(...(job.statements.length > 0 ? job.statements.map((s) => s.payDate) : [by.schedule.start]).map((d) => Days.civil(d).year))
  const past = pastOf(job)
  return Arr.mapAccum(daysPaid(job, by, Days.day(firstYear, 1, 1), through), { year: firstYear, soFar: newYear }, (at, { day, isSkipped, payday, statement, turn }) => {
    const { year } = Days.civil(day), soFar = year === at.year ? at.soFar : newYear
    // A job with only a bonus on its statements has no salary to go by.
    if (!statement && job.salary.length === 0) return [{ year, soFar }, undefined]
    const { pay, working } = statement ? { pay: statement, working: undefined } : payAhead(job, past, by, day, soFar)
    return isSkipped ? [{ year, soFar }, { pay, payday, turn, working, isSkipped }] : [{ year, soFar: afterPay(soFar, pay) }, { pay, payday, turn, working }]
  })[1].filter((p) => p !== undefined)
}

export const yearOf = ({ pay }: Pick<JobPay, "pay">): number => Days.civil(pay.payDate).year

/** A year's pay as its tax has it: pay and what was taxed as pay. */
export const employmentOf = (pay: Pay): Cents => Money.add(grossOf(pay), benefitsOf(pay))
