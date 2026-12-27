import { type Province, provinceNames } from "../../contexts/calendar/index.ts"
import { type Household, jobsOf } from "../../contexts/household/index.ts"
import type { TaxFigures } from "../../contexts/investments/index.ts"
import { type Job, jobsIn, type YearEnd } from "../../contexts/payroll/index.ts"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { startOf } from "./coming.ts"
import { wholeMoney } from "./figures.ts"

/* The year's tax, line by line. */

export interface TaxRow {
  readonly name: string
  readonly amount: Cents
  /** Where it's from. A line without one is what those above come to. */
  readonly note?: string
}

export const taxRows = (e: YearEnd, held?: TaxFigures): ReadonlyArray<TaxRow> => {
  const fromHeld = held ? Money.add(held.interest, held.dividends) : Money.zero
  const several = e.jobs > 1, by = provinceNames[e.taxedBy], count = (n: number, what: string): string => `${n} ${what}${n === 1 ? "" : "s"}`
  return [
    { name: "Employment income", amount: e.employment, note: `Pay and taxable benefits${several ? ` from ${e.jobs} jobs` : ""}: ${count(e.fromStatements, "statement")}, ${count(e.workedOut, "pay")} forecast` },
    ...(held ? [{ name: "Wealthsimple income", amount: fromHeld, note: `Interest ${Money.formatMoney(held.interest)} and dividends ${Money.formatMoney(held.dividends)} outside registered accounts, so far` }] : []),
    { name: "Other income", amount: Money.subtract(e.otherIncome, fromHeld), note: `${held ? "Outside" : "Interest and other income outside"} ${several ? "your jobs" : "this job"}${held ? " and Wealthsimple" : ""}, set below` },
    { name: "RRSP deduction", amount: Money.negate(e.rrsp), note: held ? `Through payroll, ${Money.formatMoney(held.rrspContributions)} deposited at Wealthsimple, and other, set below` : "Through payroll (yours and your employer's) and on your own" },
    { name: "Enhanced CPP and CPP2", amount: Money.negate(e.enhanced), note: "Deducted from income" },
    { name: "Taxable income", amount: e.taxable }, { name: "Federal tax", amount: e.federal }, { name: `${by} tax`, amount: e.provincial },
    { name: "Tax for the year", amount: Money.add(e.federal, e.provincial) }, { name: "Taken off your pay", amount: e.withheld },
    ...(e.overpaid > 0 ? [{ name: "CPP and EI over the maximum", amount: e.overpaid, note: "Each employer took them as if it were your only job; what's over the year's maximum comes back" }] : [])
  ]
}

const extras: { readonly [K in Province]?: string } = {
  AB: ", and Alberta's supplemental credit", BC: ", and British Columbia's tax reduction for lower incomes",
  ON: ", Ontario's surtax and health premium, and its tax reduction for lower incomes", MB: ", with Manitoba's basic amount phasing out from $200,000"
}
export const taxExtras = (p: Province): string => extras[p] ?? ""
export const countedWords = ({ taxedBy }: YearEnd): string =>
  `Federal and ${provinceNames[taxedBy]} tax with the basic personal amounts, CPP, EI and Canada employment credits${taxExtras(taxedBy)}. Other credits (donations, medical, tuition) aren't counted, so a real return may come out a little better.`

/** The two fields for what isn't in any pay, and that Wealthsimple doesn't say. */
export const outsideWords = (year: number, isConnected: boolean) => isConnected ? {
  income: { label: "Other income outside Wealthsimple", hint: "Interest elsewhere, say, or side income. Wealthsimple's is counted above." },
  rrsp: { label: "Other RRSP contributions", hint: `Beyond payroll and Wealthsimple deposits in ${year}, including any made in the first 60 days of ${year + 1} for ${year}.` }
} : {
  income: { label: "Other income for the year", hint: "Interest, dividends, side income. Last year's return is a good guide." },
  rrsp: { label: "RRSP contributions on your own", hint: "Beyond payroll, made for this tax year (including the first 60 days of next year)." }
}

/** What's left of the RRSP limit that was typed for the year. */
export const roomLeftWords = (h: Household, e: YearEnd): { readonly text: string; readonly isOver: boolean } | undefined => {
  const [main] = jobsIn(h.payroll)
  if (main?.rrspRoom === undefined || main.rrspRoomYear !== e.year) return undefined
  const left = Money.subtract(main.rrspRoom, e.rrsp)
  return { isOver: left < 0, text: `RRSP room for ${e.year}: ${wholeMoney(main.rrspRoom)} from your notice of assessment; ${wholeMoney(left)} left after these contributions.` }
}

/** This year and the next, or from when a job starts. */
export const taxYears = (h: Household, job: Job, today: Day): readonly [number, number] => {
  const { year } = Days.civil(startOf(h, job, today) ?? today)
  return [year, year + 1]
}
export const taxSubtitle = (h: Household, job: Job, today: Day): string => {
  const starts = startOf(h, job, today)
  return `${starts === undefined ? "" : `From ${Days.civil(starts).year}, when this job starts. `}${jobsOf(h).length > 1
    ? "What you'll owe on the year's income from all your jobs, against what each one takes off your pay." : "What you'll owe on the year's income, against what's taken off your pay."}`
}

/** What a pay from an employer in Quebec is worked out by. */
export const quebecRules = "Income tax is worked out with Alberta's rules for now: Quebec's own tax return isn't built yet, so your real tax will differ, and by more than in other provinces. QPP and EI come off at Quebec's rates; QPIP as on your statements."
/** Said at the top in Quebec. */
export const quebecNotice = (h: Household): string | undefined => (h.daysOff.province === "QC" ? quebecRules : undefined)
export const notAdvice = "This is an estimate, not tax or financial advice."
