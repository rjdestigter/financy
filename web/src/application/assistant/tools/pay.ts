import { type Household, jobsOf } from "../../../contexts/household/index.ts"
import {
  benefitsOf, deductionsOf, employmentIn, grossOf, grossOn, type Job, type Pay, type PayLineKind, type PayStatement, raiseMonthOf, raisesOf, regularGross, replacedRaise
} from "../../../contexts/payroll/index.ts"
import { recurrenceLabel } from "../../../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, Money } from "../../../shared-kernel/index.ts"
import { columnsOf, type ComingPay, comingPays, listedAtFirst, startOf } from "../../pay/coming.ts"
import { pensionName } from "../../pay/figures.ts"
import { depositOf } from "../../pay/job-pays.ts"
import { shiftWords } from "../how-often.ts"
import { type Asked, dollars, nothing, shows, tool } from "../tool.ts"
import { accountName, formatMoney, iso } from "../words.ts"

/* Each job's pay, as the Pay screen shows it. */

const percent = (rate: number, places: number): number => Number((rate * 100).toFixed(places))
const yearOf = (d: Day): number => Days.civil(d).year

const kindWords: Readonly<Record<PayLineKind, string>> = {
  earning: "Pay", incomeTax: "Income tax", cpp: "CPP", cpp2: "CPP2", ei: "EI", qpip: "QPIP", rrsp: "RRSP", deduction: "Deduction", benefit: "Taxable benefit"
}

const columns = (pay: Pay) => {
  const { gross, incomeTax, insurance, net, other, pension } = columnsOf(pay)
  return { gross: dollars(gross), incomeTax: dollars(incomeTax), pension: dollars(pension), ei: dollars(insurance), other: dollars(other), net: dollars(net) }
}

const paySchedule = (h: Household, job: Job, today: Day) => {
  const deposit = depositOf(h, job), starts = startOf(h, job, today)
  return {
    paysAYear: job.periodsPerYear,
    ...(deposit?.flow.kind !== "income" ? { note: "No scheduled item deposits this pay yet, so no pays are forecast. The person picks one on the Pay screen." } : {
      depositedBy: deposit.name, into: accountName(h, deposit.flow.account), howOften: `${recurrenceLabel(deposit.schedule.recurrence)}.${shiftWords(deposit.schedule)}`,
      lastDay: deposit.schedule.end.kind === "on" ? iso(deposit.schedule.end.day) : undefined
    }),
    startsOn: starts === undefined ? undefined : iso(starts)
  }
}

/** The newest one, line by line. */
const statement = (s: PayStatement) => {
  const benefits = benefitsOf(s)
  return {
    ...columns(s), payDate: iso(s.payDate), periodFrom: s.from === undefined ? undefined : iso(s.from), periodTo: s.to === undefined ? undefined : iso(s.to),
    takenOff: dollars(deductionsOf(s)), taxableBenefits: benefits === 0 ? undefined : dollars(benefits),
    lines: s.items.filter((i) => i.amount !== 0 || i.yearToDate !== undefined).map((i) => ({
      name: i.name, kind: kindWords[i.kind], amount: dollars(i.amount), yearToDate: i.yearToDate === undefined ? undefined : dollars(i.yearToDate), hours: i.hours
    })),
    note: s.note || undefined
  }
}

/** The first pay ahead with more regular pay than the one before it: where the forecast has the next raise. */
const nextRaise = (job: Job, coming: ReadonlyArray<ComingPay>, today: Day) => {
  const last = job.statements.filter((s) => s.payDate < (coming[0]?.payday ?? Days.addDays(today, 1)) && regularGross(s) > 0).toSorted((a, b) => b.payDate - a.payDate)[0]
  const regular = [last ? regularGross(last) : grossOn(job, today), ...coming.map((c) => regularGross(c.pay))]
  return coming.find((_, i) => regular[i + 1]! > regular[i]!)
}

const raises = (job: Job, coming: ReadonlyArray<ComingPay>, today: Day) => {
  const recorded = raisesOf(job), next = nextRaise(job, coming, today), replaced = replacedRaise(job), yearly = job.yearlyRaise
  const more = (gross: Cents, from: Day) => { const before = grossOn(job, Days.addDays(from, -1)); return before > 0 ? percent(gross / before - 1, 1) : undefined }
  if (recorded.length === 0 && !yearly && !replaced && !next) return { note: "No raise recorded and none expected each year." }
  return {
    recorded: recorded.length === 0 ? undefined : recorded.map(({ from, gross }) => ({ from: iso(from), grossAPay: dollars(gross), percentMore: more(gross, from) })),
    eachYear: yearly ? { percent: percent(yearly, 2), month: raiseMonthOf(job) } : undefined,
    replacedByStatement: replaced && `The ${iso(replaced.statement.payDate)} statement shows ${formatMoney(regularGross(replaced.statement))} a pay, not the ${formatMoney(replaced.raise.gross)} raise recorded from ${iso(replaced.raise.from)}. Coming pays follow the statement.`,
    nextInForecast: next && { date: iso(next.pay.payDate), grossAPay: dollars(regularGross(next.pay)) }
  }
}

export const jobPay = (h: Household, job: Job, today: Day) => {
  const coming = comingPays(h, job, today), gross = coming[0] ? grossOf(coming[0].pay) : grossOn(job, today), newest = job.statements.toSorted((a, b) => b.payDate - a.payDate)[0]
  const thisYear = job.statements.filter((s) => yearOf(s.payDate) === yearOf(today))
  return {
    employer: job.employer, paySchedule: paySchedule(h, job, today), pensionPlan: pensionName(employmentIn(job, h.daysOff.province)),
    grossAPay: dollars(gross), grossAYear: dollars(Money.cents(gross * job.periodsPerYear)), workedOutFrom: newest ? "its pay statements" : "the gross pay set for the job",
    nextPays: coming.slice(0, listedAtFirst).map((c) => ({ ...columns(c.pay), date: iso(c.pay.payDate), note: c.note })),
    rrspFromEachPay: job.rrspRate + job.employerRRSPRate > 0 ? { yoursPercent: percent(job.rrspRate, 2), employerMatchPercent: percent(job.employerRRSPRate, 2) } : undefined,
    depositedThisYear: thisYear.length > 0 ? { total: dollars(Money.sum(thisYear.map((s) => s.net))), statements: thisYear.length } : undefined,
    latestStatement: newest ? statement(newest) : null, statements: job.statements.length || undefined,
    statementsNote: newest ? undefined : "No pay statements for this job yet: its pays are worked out from the gross pay set for it. An assistant can add them (PDFs from the payroll portal) with add_pay_statement.",
    raises: raises(job, coming, today)
  }
}

const pay = ({ household: h, today }: Asked) => {
  const jobs = jobsOf(h)
  return shows(jobs.length === 0 ? {
    today: iso(today), jobs: [],
    note: "No job set up yet. The person adds one on Financy's Pay screen, or an assistant adds their pay statements with add_pay_statement and the job is set up from them."
  } : {
    today: iso(today), jobs: jobs.map((job) => jobPay(h, job, today)), notes: [
      "Pays after today are the app's estimate, worked out the way payroll does it with this year's tax tables (later years use the latest ones). Statements are as printed.",
      "On a statement every amount is positive as printed, also what's taken off; only pay taken back (unpaid leave) is negative. Taxable benefits aren't paid to the person: they're taxed as income.",
      "The person changes a job, its raises and its statements on Financy's Pay screen; an assistant adds a statement with add_pay_statement and a raise with record_raise."
    ]
  })
}

export const seeingPay = { get_pay: tool("Each job's pay as the app's Pay screen shows it, to answer \"when do I get paid next?\", \"what was taken off my last pay?\" or \"is a raise coming?\": when pay comes and into which account, the gross a pay and a year, the next pays with what's taken off each (income tax, CPP or QPP, EI and the rest) and what's deposited, the newest pay statement line by line (gross, each deduction and taxable benefit, net), what was deposited this year, and any raise recorded or expected each year.", nothing, (_, asked) => pay(asked)) }
