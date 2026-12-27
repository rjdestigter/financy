import { type Contribution, inDollars, toCents } from "../../contexts/payroll/index.ts"
import { dollars, money, ofDay, percent, wholeDollars } from "./figures.ts"

/* The sums behind one pay's CPP, CPP2 or EI. */

export interface Row {
  readonly label: string
  readonly figure: string
  /** One the others lead up to. */
  readonly isResult?: boolean
}
export interface ContributionBox {
  /** Said in place of sums where there are none. */
  readonly instead: string | undefined
  readonly rows: ReadonlyArray<Row>
  /** Said when the sums can't be shown to the cent. */
  readonly inexact: string | undefined
  readonly year: string
  readonly about: string
}

const toPlaces = (x: number, places: number): number => Math.round(x * 10 ** places) / 10 ** places
const withPlaces = (d: number, places: number): string => `$${d.toLocaleString("en-CA", { minimumFractionDigits: places, maximumFractionDigits: places })}`

/** Payroll keeps the exemption to the fraction of a cent. How many places it takes to give the amount as it's shown; undefined when more than four. */
const placesFor = ({ amount, how, less, on, parts, rate, uncapped }: Contribution): number | undefined => {
  const gives = how === "whole" ? amount : toCents(uncapped)
  return [2, 3, 4].find((k) => {
    const counted = toPlaces(on - toPlaces(less, k), k)
    return toCents(counted * rate) === gives && (how !== "whole" || !parts || toCents(counted * parts.baseRate) === parts.base)
  })
}

const noneWords = (c: Contribution, name: string): string => {
  if (c.uncapped > 0) return `${name} on this pay comes to less than half a cent, so it takes none.`
  const starts = c.startsOn === undefined ? undefined : `your ${ofDay(c.startsOn)}.`
  switch (c.kind) {
    case "cpp": return `Your pay and taxable benefits, ${dollars(c.on)}, are under the ${dollars(c.less)} of each pay ${name} skips (the first ${wholeDollars(c.yearsExemption)} a year), so this pay takes none.`
    case "cpp2": return c.isPastFloor
      ? `Your pay this year is already past ${wholeDollars(c.floor)}, but this pay has no pay for ${name} to count, so none.${starts ? ` It goes on with ${starts}` : ""}`
      : `${name} is on your year's pay between ${wholeDollars(c.floor)} and ${wholeDollars(c.ceiling)}, and your pay this year hasn't passed ${wholeDollars(c.floor)} yet${starts ? `. It starts with ${starts}` : ", so none this year."}`
    case "ei": return "No insurable pay this pay, so none."
  }
}

const countedRows = (c: Contribution, name: string, places: number): ReadonlyArray<Row> => {
  switch (c.kind) {
    case "cpp": return [
      { label: "Pay and taxable benefits", figure: dollars(c.on) },
      { label: `− The first ${wholeDollars(c.yearsExemption)} a year doesn't count: ${wholeDollars(c.yearsExemption)} ÷ ${c.periods} pays`, figure: `−${withPlaces(c.less, places)}` },
      { label: `Counts for ${name}`, figure: withPlaces(c.on - c.less, places), isResult: true }
    ]
    case "cpp2": return [{ label: `What this pay brings your year's pay past ${wholeDollars(c.floor)}`, figure: dollars(c.on), isResult: true }]
    case "ei": return [{ label: "Pay and insurable benefits", figure: dollars(c.on), isResult: true }]
  }
}

const sums = (c: Contribution, name: string, places: number): ReadonlyArray<Row> => {
  const { amount, how, parts, rate } = c, isRest = how === "rest"
  return [
    ...countedRows(c, name, places),
    ...(isRest ? [
      { label: `× ${percent(rate)} would be`, figure: dollars(c.uncapped) },
      { label: `But only ${dollars(c.left)} was left of the year's ${wholeDollars(c.most)} maximum`, figure: money(amount), isResult: true }
    ] : []),
    // The enhanced part is what's left once the base part is rounded, so it's no sum of its own.
    ...(parts ? [
      { label: isRest ? "Of that, the base part: your pension" : `× ${percent(parts.baseRate)} base part: your pension`, figure: money(parts.base) },
      { label: isRest ? "Of that, the enhanced part (the rest): a bigger pension later" : `Enhanced part (${percent(parts.enhancedRate)}, the rest): a bigger pension later`, figure: money(parts.enhanced) }
    ] : []),
    ...(isRest ? [] : [{
      label: c.kind === "ei" ? `× ${percent(rate)}, or ${dollars(rate * 100)} of every $100` : c.kind === "cpp2" ? `× ${percent(rate)}: ${name} this pay` : `${name} this pay (${percent(rate)})`, figure: money(amount), isResult: true
    }])
  ]
}

/** The year against its most, in words. */
const yearWords = ({ before: { onStatements, workedOut }, most, ofYear, payDate, reached }: Contribution): string => {
  const paid = onStatements + workedOut, some = (d: number): boolean => d > 0.5, max = wholeDollars(most)
  const from = some(onStatements) && some(workedOut) ? ` (${wholeDollars(onStatements)} on your statements, ${wholeDollars(workedOut)} in forecast pays)` : some(onStatements) ? " on your statements" : some(paid) ? " in forecast pays" : ""
  const so = some(paid) ? `${wholeDollars(paid)} paid this year before this pay${from}` : "Nothing paid yet this year"
  return so + (reached === undefined ? `; the year's pays come to ${wholeDollars(ofYear)} of the ${max} maximum.`
    : reached === payDate ? `; this pay reaches the year's ${max} maximum.` : reached > payDate ? `; the year's ${max} maximum is reached with your ${ofDay(reached)}.` : ".")
}

const aboutWords = (c: Contribution, name: string, isQuebec: boolean): string => {
  const to = wholeDollars(c.ceiling), most = wholeDollars(c.most)
  switch (c.kind) {
    case "cpp": return `${name} is on pay up to ${to} a year, up to ${most}. For income tax, the base part lowers your tax as a credit and the enhanced part comes off your taxable pay.`
    case "cpp2": return `${name} is a second, smaller contribution on pay between ${wholeDollars(c.floor)} and ${to} a year, up to ${most}, for a bigger pension later. It comes off your taxable pay.`
    case "ei": return `EI is on the first ${to} of pay a year, up to ${most}. It pays you if you lose your job, or during sick${isQuebec ? " or caregiving leave; in Quebec, parental leave is paid by QPIP instead" : ", caregiving or parental leave"}. What you pay lowers your income tax as a credit.`
  }
}

export const contributionBox = (c: Contribution, isQuebec: boolean): ContributionBox => {
  const pension = isQuebec ? "QPP" : "CPP", name = { cpp: pension, cpp2: `${pension}2`, ei: "EI" }[c.kind], places = placesFor(c)
  const instead = c.how === "done"
    ? `You paid this year's ${wholeDollars(c.most)} maximum${c.reached === undefined ? "" : ` with your ${ofDay(c.reached)}`}, so this pay takes none. It starts again with your first pay in January.`
    : c.how === "nothing" ? noneWords(c, name) : undefined
  return {
    instead, rows: instead === undefined ? sums(c, name, places ?? 2) : [],
    inexact: instead === undefined && c.kind === "cpp" && places === undefined ? "Payroll works this to a fraction of a cent, so the sums below can be a cent off what's taken." : undefined,
    year: yearWords(c), about: aboutWords(c, name, isQuebec)
  }
}

/** The year's bar: statements, pays worked out before this one, this one, and those after it. Each is a share of the most. */
export const barOf = ({ amount, before, most, ofYear }: Contribution): ReadonlyArray<number> => {
  const now = inDollars(amount), after = Math.max(0, ofYear - before.onStatements - before.workedOut - now)
  return [before.onStatements, before.workedOut, now, after].map((d) => Math.min(d, most) / most)
}
