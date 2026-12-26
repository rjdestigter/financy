import { provinceNames } from "../../contexts/calendar/index.ts"
import {
  type AmongOthers, contribution, type ContributionKind, exactFactor, exactPercentage, grossOf, inDollars, isEmployerRRSP, isMonthEnd, type Job, lineOrder,
  type PayAhead, type PayLine, raiseMonthOf, raisesOf, regularGross, toCents
} from "../../contexts/payroll/index.ts"
import { type Cents, Days, Money, nameKey } from "../../shared-kernel/index.ts"
import { fullMonth, money, pensionName, wholeDollars } from "./figures.ts"

/* How each line of a pay ahead was worked out: where it's from, and its sum where that's true to the cent as it's shown. */

export interface Sum {
  readonly of: Cents
  /** Taken off that first. */
  readonly less?: Cents
  /** "5.95%", or "1.025²" for a raise that came twice. */
  readonly rate: string
}
export interface WorkedLine extends PayLine {
  readonly note: string
  readonly sum: Sum | undefined
}

const raisedTo = (n: number): string => (n === 1 ? "" : [...String(n)].map((d) => "⁰¹²³⁴⁵⁶⁷⁸⁹"[Number(d)]).join(""))

const atRate = (rate: number, of: Cents, gives: Cents, less?: Cents): Sum | undefined => {
  const percentage = exactPercentage(rate, less === undefined ? of : Money.subtract(of, less), gives)
  return percentage === undefined ? undefined : { of, ...(less === undefined ? {} : { less }), rate: `${percentage}%` }
}

type Said = Pick<WorkedLine, "note" | "sum">
const only = (note: string): Said => ({ note, sum: undefined })

const earning = (job: Job, { working: { salary } }: PayAhead, line: PayLine): Said => {
  const { base, from, raises } = salary, month = fullMonth(raiseMonthOf(job))
  const source = job.statements.length === 0 ? "the gross set for this job"
    : from === undefined ? "salary"
    : job.statements.some((s) => s.payDate === from && regularGross(s) > 0) ? `salary on your ${Days.mediumDate(from)} statement`
    : raisesOf(job).some((r) => r.from === from) ? `the raise you recorded from ${Days.mediumDate(from)}` : `salary from ${Days.mediumDate(from)}`
  if (raises === 0) return only(source)
  const factor = exactFactor(job.yearlyRaise ?? 0, raises, base, line.amount)
  return { note: `${source}, raised ${raises === 1 ? "in" : "each"} ${month}`, sum: factor === undefined ? undefined : { of: base, rate: `${factor}${raisedTo(raises)}` } }
}

const contributed = ({ pay, working: { withholding: w, tables: t } }: PayAhead, { amount }: PayLine, kind: ContributionKind): Said => {
  const c = t.contributions, most = { cpp: c.most, cpp2: c.secondMost, ei: c.eiMost }[kind]
  const uncapped = { cpp: w.cppUncapped, cpp2: w.pastCeiling * c.secondRate, ei: w.insurable * c.eiRate }[kind]
  if (amount === 0 && w.left[kind] === 0) return only(`this year's ${wholeDollars(most)} maximum is paid`)
  if (toCents(uncapped) > amount) return only(`the rest of this year's ${wholeDollars(most)} maximum`)
  const gross = inDollars(grossOf(pay))
  switch (kind) {
    case "cpp": return amount === 0 ? only(`under the ${money(toCents(w.exemption))} exemption a pay, so none`) : {
      note: `${w.pensionable > gross + 0.004 ? "pay and benefits" : "pay"}, less the exemption`, sum: atRate(c.rate, toCents(w.pensionable), amount, toCents(w.exemption))
    }
    case "cpp2": return { note: `this year's pay past ${wholeDollars(t.ceiling)}`, sum: atRate(c.secondRate, toCents(w.pastCeiling), amount) }
    case "ei": return { note: w.insurable > gross + 0.004 ? "pay and insurable benefits" : "pay", sum: atRate(c.eiRate, toCents(w.insurable), amount) }
  }
}

const workedOut = (job: Job, it: PayAhead, line: PayLine): Said => {
  const { pay, working: { employment, pattern: [last, before], tables } } = it, gross = grossOf(pay), by = provinceNames[tables.taxedBy]
  switch (line.kind) {
    case "earning": return earning(job, it, line)
    case "incomeTax": return only(employment === tables.taxedBy ? `federal and ${by}` : `federal and ${by}'s: ${provinceNames[employment]}'s own aren't built yet`)
    case "cpp": case "cpp2": case "ei": return contributed(it, line, line.kind)
    case "qpip": return only("carried from your statements, not worked out")
    case "rrsp": return { note: job.statements.length === 0 ? "the rate set for this job" : "the rate on your statements", sum: atRate(job.rrspRate, gross, line.amount) }
    case "deduction": {
      if (!last) return only("")
      const day = Days.mediumDate(last.payDate), isLate = isMonthEnd(pay.payDate)
      return only(isMonthEnd(last.payDate) === isLate ? `as on your last ${isLate ? "month-end" : "mid-month"} statement, ${day}` : `as on your newest statement, ${day}`)
    }
    case "benefit":
      if (isEmployerRRSP(line)) return { note: "your employer's match", sum: atRate(job.employerRRSPRate, gross, line.amount) }
      return only(before ? "as on your last two statements" : last ? `as on your ${Days.mediumDate(last.payDate)} statement` : "")
  }
}

/** The pay's lines in order. Income tax, CPP and EI are there at nothing too, as why is the point. */
export const worksheet = (job: Job, among: AmongOthers): ReadonlyArray<WorkedLine> => {
  const { it } = among, { pay, working: { employment, pattern, withholding: w } } = it, name = pensionName(employment), second = contribution(among, "cpp2")
  const none = (kind: "incomeTax" | ContributionKind, usual: string): ReadonlyArray<PayLine> =>
    pay.items.some((i) => i.kind === kind) ? [] : [{ name: pattern[0]?.items.find((i) => i.kind === kind)?.name ?? usual, kind, amount: Money.zero }]
  const lines = [...pay.items, ...none("incomeTax", "Income tax"), ...none("cpp", name), ...(w.left.cpp2 === 0 ? none("cpp2", `${name}2`) : []), ...none("ei", "EI")]
  // Before it starts, its line says when.
  const waits = second.startsOn !== undefined && !lines.some((l) => l.kind === "cpp2")
  return [
    ...lines.map((line) => ({ ...line, ...workedOut(job, it, line) })),
    ...(waits ? [{ name: `${name}2`, kind: "cpp2", amount: Money.zero, ...only(second.isPastFloor ? "none this pay" : "not yet this year") } as const] : [])
  ].toSorted((a, b) => lineOrder.indexOf(a.kind) - lineOrder.indexOf(b.kind))
}

/** The names of what's taken off besides tax and what the law asks for. */
export const otherNames = ({ pay }: PayAhead): ReadonlyArray<string> =>
  [...new Map(pay.items.filter((i) => i.kind === "deduction" && i.amount > 0).map((i) => [nameKey(i.name), i.name])).values()]
