import { provinceNames } from "../../contexts/calendar/index.ts"
import {
  employerRRSPOf, finishedBy, grossOf, inDollars, type JobPay, type PayLineKind, raiseMonthOf, steadyNet, takes, type Takes, totalOf, totalsOfYear, untaxed, whenDone, yearOf
} from "../../contexts/payroll/index.ts"
import { type Cents, Days, Money } from "../../shared-kernel/index.ts"
import { aboutDollars, fullMonth, inCents, listed, money, ofDay, pensionName, percent, wholeDollars, wholeMoney } from "./figures.ts"
import type { PayStory, ShareKind } from "./story.ts"
import { otherNames } from "./worksheet.ts"

/* A pay's story in sentences. */

export const isInQuebec = ({ it }: Pick<PayStory, "it">): boolean => it.working.employment === "QC"
const nameOf = ({ it }: PayStory): "CPP" | "QPP" => pensionName(it.working.employment)
const contributionsName = (s: Pick<PayStory, "it">): string => (isInQuebec(s) ? "QPP, EI and QPIP" : "CPP and EI")
const taken = ({ it }: PayStory, ...kinds: ReadonlyArray<PayLineKind>): Cents => totalOf(it.pay, ...kinds)

export const datedWords = ({ basedOn, it }: PayStory): string =>
  `${Days.mediumDate(it.pay.payDate)} · an estimate, from ${basedOn === undefined ? "the gross you set for this job" : `your latest pay statement (${Days.mediumDate(basedOn)})`}`

/** How it differs from the pay before. */
export const againstBefore = ({ basedOn, before, changes, it }: PayStory): string | undefined => {
  if (!before) return basedOn === undefined ? "Add a pay statement from this job to include its benefits and other deductions." : undefined
  const more = Money.subtract(it.pay.net, before.pay.net), when = `the pay before it, ${Days.mediumDate(before.pay.payDate)}${before.working ? " (also an estimate)" : ""}`
  return more === 0 ? `The same as ${when}${changes.length > 0 ? ", though not for the same reasons:" : "."}` : `${money(Money.cents(Math.abs(more)))} ${more > 0 ? "more" : "less"} than ${when}:`
}

export const keptWords = (s: PayStory): string => {
  const { pay } = s.it, rrsp = taken(s, "rrsp"), gross = money(grossOf(pay))
  return rrsp > 0 ? `You keep ${money(Money.add(pay.net, rrsp))} of your ${gross} pay: ${money(pay.net)} deposited and ${money(rrsp)} in your RRSP`
    : `Of your ${gross} pay, ${money(pay.net)} is deposited`
}

export const shareName = (s: PayStory, kind: ShareKind): string => {
  const others = otherNames(s.it), names: Readonly<Record<ShareKind, string>> = {
    net: "Deposited", rrsp: "Your RRSP", incomeTax: "Income tax", contributions: contributionsName(s), other: others.length === 1 ? others[0]! : "Other deductions"
  }
  return names[kind]
}

// ── Each deduction ──────────────────────────────────────────────────────────────────────────────────────────────────

export interface Deduction {
  readonly id: string
  readonly share: Exclude<ShareKind, "net">
  readonly name: string
  /** What it's for, in a few words. */
  readonly about: string
  readonly amount: Cents
  /** How much of the year's most is paid with this pay, from 0 to 1. */
  readonly paid: number | undefined
  readonly says: ReadonlyArray<string>
}

const paidSoFar = (s: PayStory, kind: "cpp" | "ei"): { readonly paid: Cents; readonly most: number } => {
  const { soFar, tables: { contributions: c } } = s.it.working
  return { paid: Money.add(soFar[kind], taken(s, kind)), most: kind === "cpp" ? c.most : c.eiMost }
}
const finishWords = (s: PayStory, kind: Takes): string => {
  const by = finishedBy(s.year, kind)
  return !by ? "" : by === s.it ? " This pay finishes it." : ` Your ${ofDay(by.pay.payDate)} finishes it.`
}
const countingThis = (s: PayStory, kind: "cpp" | "ei"): string => {
  const { most, paid } = paidSoFar(s, kind)
  return `Counting this pay, you've paid ${money(paid)} of this year's ${wholeDollars(most)}.${finishWords(s, kind)}`
}
const shareOfMost = (s: PayStory, kind: "cpp" | "ei"): number => {
  const { most, paid } = paidSoFar(s, kind)
  return Math.min(inDollars(paid) / most, 1)
}

const pensionSays = (s: PayStory): ReadonlyArray<string> => {
  const { working } = s.it, name = nameOf(s), second = s.year.filter((p) => takes(p, "cpp2")), days = second.map((p) => Days.monthDay(p.pay.payDate))
  const first = taken(s, "cpp") > 0 ? countingThis(s, "cpp") : `You've paid this year's ${wholeDollars(paidSoFar(s, "cpp").most)} maximum.`
  if (second.length > 0) {
    const all = wholeMoney(Money.sum(second.map((p) => totalOf(p.pay, "cpp2")))), when = days.length <= 3 ? `${listed(days)} pay${days.length === 1 ? "" : "s"}` : `pays from ${days[0]} to ${days.at(-1)}`
    const isPast = second.every((p) => p.pay.payDate < s.it.pay.payDate), ends = finishedBy(s.year, "cpp2") ? ` Then ${name} ${isPast ? "stopped" : "stops"} until January.` : ""
    return [first, `Because you earn more than ${wholeDollars(working.tables.ceiling)} a year, a second, smaller ${name} amount ${isPast ? "followed" : "follows"}: ${all} in all, on your ${when}.${ends}`]
  }
  return finishedBy(s.year, "cpp") || working.withholding.left.cpp === 0 ? [first, `Then ${name} stops until January.`] : [first]
}

/** What comes off, each with why. Income tax is told at more length: see `taxWords`. */
export const deductionsOf = (s: PayStory): ReadonlyArray<Deduction> => {
  const { it: { pay, working: { withholding: { left } } }, lines } = s, quebec = isInQuebec(s), match = employerRRSPOf(pay)
  const shown = (when: boolean, d: Omit<Deduction, "paid"> & { readonly paid?: number }): ReadonlyArray<Deduction> => (when ? [{ paid: undefined, ...d }] : [])
  return [
    ...shown(true, { id: "incomeTax", share: "incomeTax", name: "Income tax", about: "A share of your year's tax, taken from each pay", amount: taken(s, "incomeTax"), says: [] }),
    ...shown(taken(s, "cpp", "cpp2") > 0 || left.cpp === 0, {
      id: "cpp", share: "contributions", name: nameOf(s), about: `Builds your ${quebec ? "Quebec Pension Plan retirement pension" : "government pension for retirement"}`,
      amount: taken(s, "cpp", "cpp2"), paid: shareOfMost(s, "cpp"), says: pensionSays(s)
    }),
    ...shown(taken(s, "ei") > 0 || left.ei === 0, {
      id: "ei", share: "contributions", name: "EI", about: `Pays you if you lose your job, or during sick or caregiving leave${quebec ? "" : ", or parental leave"}`, amount: taken(s, "ei"), paid: shareOfMost(s, "ei"),
      says: [taken(s, "ei") > 0 ? countingThis(s, "ei") : `You've paid this year's ${wholeDollars(paidSoFar(s, "ei").most)} maximum, so none comes off until January.`]
    }),
    ...shown(taken(s, "qpip") > 0, {
      id: "qpip", share: "contributions", name: "QPIP", about: "Quebec's parental insurance: pays you during parental leave", amount: taken(s, "qpip"), says: ["The same as on your statements; it isn't worked out here."]
    }),
    ...shown(taken(s, "rrsp") > 0, {
      id: "rrsp", share: "rrsp", name: pay.items.find((i) => i.kind === "rrsp" && i.amount > 0)?.name ?? "RRSP", about: "Your retirement savings. It stays yours", amount: taken(s, "rrsp"),
      says: [
        `No tax comes off it now; you pay tax when you take it out.${s.rrspSaves > 0 ? ` That lowers this pay's tax by about ${money(s.rrspSaves)}.` : ""}`,
        ...(match > 0 ? [`Your employer adds ${money(match)} on top, which doesn't come out of your pay.`] : [])
      ]
    }),
    ...lines.filter((l) => l.kind === "deduction" && l.amount > 0).map((l, i): Deduction => {
      const on = s.it.working.pattern[0]
      return { id: `other-${i}`, share: "other", name: l.name, about: "Taken off on your pay statements", amount: l.amount, paid: undefined, says: on ? [`The same amount as on your ${Days.mediumDate(on.payDate)} statement.`] : [] }
    })
  ]
}

// ── Income tax ──────────────────────────────────────────────────────────────────────────────────────────────────────

/** What the year's tax is on, and why it's this much each pay. Nothing for a job in Quebec, whose tax would be told wrong. */
export const taxWords = (s: PayStory): string => {
  const { pay, working: { withholding: w } } = s.it, less = untaxed(s.it), rrsp = inDollars(totalOf(pay, "rrsp")) * w.periods, isAll = Math.abs(less) < 50
  const why = isAll ? ""
    : less > 0 ? ` About ${aboutDollars(less)} of it doesn't count for income tax, mostly ${rrsp > less / 2 ? "your RRSP" : `part of your ${nameOf(s)}`}.`
    : ` Benefits your employer pays for you add about ${aboutDollars(-less)} to it for income tax.`
  const taxed = isAll ? "that" : less > 0 ? "the rest" : "all of it"
  return `Your pay comes to about ${aboutDollars(inDollars(grossOf(pay)) * w.periods)} a year.${why} Tax on ${taxed}, ${wholeDollars(w.taxable)}, comes to ${wholeDollars(w.federal + w.provincial)} a year at this rate. Each of your ${w.periods} pays takes an equal share: ${money(totalOf(pay, "incomeTax"))}.`
}

/** What the steps show, under them. */
export const stepsWords = (s: PayStory): ReadonlyArray<string> => {
  const first = s.steps[0], last = s.steps.at(-1)
  if (!first || !last || s.steps.length < 2) return []
  const free = first.rate === 0 ? ` Your first ${wholeDollars(first.to)} pays none: most of that is an amount nearly everyone gets, and the CPP and EI you pay add the rest.` : ""
  return [
    `The more you earn in a year, the more tax each extra dollar pays.${free} Your last ${wholeDollars(last.to - last.from)} pays ${inCents(last.rate)} a dollar.`,
    ...(s.hundredMoreCosts < 10_000
      ? [`On average, ${money(s.shares.incomeTax)} of every $100 you earn goes to income tax. But your last dollars pay ${inCents(last.rate)} each, so putting $100 more into your RRSP lowers this pay by only ${money(s.hundredMoreCosts)}.`] : [])
  ]
}

export const quebecTaxWords = ({ it }: PayStory): string =>
  `Quebec's own income tax rules aren't built in yet. This uses ${provinceNames[it.working.tables.taxedBy]}'s, so the tax here will be off.`

// ── The year ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** What stops and starts, and when. */
export const yearsEvents = (s: PayStory): string => {
  const { next, year } = s, name = nameOf(s), on = (p: JobPay): string => Days.monthDay(p.pay.payDate)
  const ei = finishedBy(year, "ei"), cpp = finishedBy(year, "cpp"), second = year.filter((p) => takes(p, "cpp2")), [from] = whenDone(year), net = steadyNet(year)
  const events = [
    ...(ei ? [`EI done ${on(ei)}`] : []), ...(cpp ? [`${name} done ${on(cpp)}`] : []),
    ...(second[0] ? [`second ${name} amount ${on(second[0])}${second.length > 1 ? ` to ${on(second.at(-1)!)}` : ""}`] : []),
    ...(from && net !== undefined ? [`from ${on(from)}: ${money(net)} a pay`] : [])
  ]
  return [...events, ...(next && events.length > 0 ? ["all of it starts again in January"] : [])].join(" · ")
}

export const yearsWords = ({ it, year }: PayStory): string => {
  const { gross, net, rrsp } = totalsOfYear(year)
  return `In ${yearOf(it)} this job pays you ${wholeMoney(gross)} and you keep ${wholeMoney(Money.add(net, rrsp))}${rrsp > 0 ? `: ${wholeMoney(net)} deposited and ${wholeMoney(rrsp)} in your RRSP.` : "."}`
}

export const howSure = (s: PayStory): string => {
  const { basedOn, it, job } = s, hasRRSP = taken(s, "rrsp") > 0, raise = job.yearlyRaise ?? 0
  const source = basedOn === undefined ? (hasRRSP ? "your pay and RRSP are what you set" : "your pay is the gross you set")
    : `${listed(["your salary", ...(hasRRSP ? ["RRSP"] : []), ...otherNames(it).toSorted((a, b) => a.localeCompare(b))])} come${hasRRSP || otherNames(it).length > 0 ? "" : "s"} from your pay statements`
  return `How sure is this? Income tax, ${isInQuebec(s) ? "QPP" : "CPP"} and EI are worked out from ${yearOf(it)}'s government rates; ${source}${
    raise === 0 ? "" : `; the ${percent(raise)} raise each ${fullMonth(raiseMonthOf(job))} is what you set`}. Your real pay can differ by a few dollars.`
}

/** Where the next year's rates aren't out yet. */
export const ratesWords = ({ it }: PayStory): string | undefined =>
  it.working.tables.isCarriedForward ? `${yearOf(it)}'s tax rates aren't published yet; this uses the latest ones.` : undefined

export const wasPaidFor = (p: JobPay): string => `${Days.mediumDate(p.pay.payDate)}: ${money(p.pay.net)}${p.working ? "" : ", from its statement"}`
