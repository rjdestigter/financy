import { provinceNames } from "../../contexts/calendar/index.ts"
import { type Household, jobsOf } from "../../contexts/household/index.ts"
import {
  benefitsOf, contribution, type ContributionKind, employerRRSPOf, isDeduction, nextDollar, onBrackets, type PayLineKind, type ProvincialTax, totalOf, yearOf
} from "../../contexts/payroll/index.ts"
import { barOf, type ContributionBox, contributionBox } from "./contribution-words.ts"
import { dollars, percent, wholeDollars } from "./figures.ts"
import type { PayStory } from "./story.ts"
import { isInQuebec } from "./story-words.ts"
import type { WorkedLine } from "./worksheet.ts"
import { taxExtras } from "./year-tax-words.ts"

/* Every line of a pay worked out to the cent, as the worksheet lays it out. */

export interface MathGroup {
  readonly name: string
  readonly lines: ReadonlyArray<WorkedLine>
}
export const mathGroups = ({ lines }: PayStory): ReadonlyArray<MathGroup> => [
  { name: "Pay", lines: lines.filter((l) => l.kind === "earning") },
  { name: "Taxable benefits, not paid to you", lines: lines.filter((l) => l.kind === "benefit") },
  { name: "Taken off", lines: lines.filter((l) => isDeduction(l.kind)) }
].filter((g) => g.lines.length > 0)

const isContribution = (kind: PayLineKind): kind is ContributionKind => kind === "cpp" || kind === "cpp2" || kind === "ei"
export interface Box extends ContributionBox {
  readonly bar: ReadonlyArray<number>
}
/** The box under CPP, CPP2 and EI, which has their sums. */
export const boxOf = (s: PayStory, kind: PayLineKind): Box | undefined => {
  if (!isContribution(kind)) return undefined
  const c = contribution(s, kind)
  return { ...contributionBox(c, isInQuebec(s)), bar: barOf(c) }
}

// ── Income tax ──────────────────────────────────────────────────────────────────────────────────────────────────────

export interface TaxMath {
  /** From the pay down to what of it is taxed. */
  readonly steps: ReadonlyArray<{ readonly label: string; readonly amount: string }>
  readonly taxable: { readonly aPay: string; readonly times: string; readonly aYear: string }
  readonly taxes: ReadonlyArray<{ readonly label: string; readonly aYear: string; readonly aPay: string }>
  readonly says: string
}

/** Rules of its own beside brackets and credits. */
const hasOwnRules = (p: ProvincialTax): boolean => p.surtax !== undefined || p.hasHealthPremium === true || p.reduction !== undefined

export const taxMath = ({ it }: PayStory): TaxMath => {
  const { pay, working: { tables, withholding: w } } = it, by = provinceNames[tables.taxedBy], next = nextDollar(it), tax = w.federal + w.provincial
  const [cpp, cpp2] = [totalOf(pay, "cpp") > 0, totalOf(pay, "cpp2") > 0], some = (d: number): boolean => d > 0.004
  const part = (name: string, onItsBrackets: number, aYear: number, own: boolean) => ({
    label: `${name}: about ${wholeDollars(onItsBrackets)} on the brackets, ${own ? `then credits and ${name}'s own rules, below` : "less credits"}`, aYear: dollars(aYear), aPay: dollars(aYear / w.periods)
  })
  return {
    steps: [
      { label: benefitsOf(pay) > 0 ? "Pay and taxable benefits" : "Pay", amount: dollars(w.pensionable) },
      ...(some(w.rrsp) ? [{ label: `− RRSP${employerRRSPOf(pay) > 0 ? ", yours and the match" : ""}`, amount: dollars(w.rrsp) }] : []),
      ...(some(w.enhanced) ? [{ label: cpp && cpp2 ? "− Enhanced part of CPP, and CPP2" : cpp ? "− Enhanced part of CPP" : "− CPP2", amount: dollars(w.enhanced) }] : [])
    ],
    taxable: { aPay: dollars(w.taxable / w.periods), times: `${w.periods} pays`, aYear: `${wholeDollars(w.taxable)} a year` },
    taxes: [
      part("Federal", onBrackets(tables.federal.brackets, w.taxable), w.federal, false),
      part(by, onBrackets(tables.provincial.brackets, w.taxable), w.provincial, hasOwnRules(tables.provincial))
    ],
    says: `The next dollar of taxable income is taxed at ${percent(next.federal + next.provincial)} (${percent(next.federal)} federal, ${percent(next.provincial)} ${by}), credits and ${by}'s own rules included; on average it's ${
      percent(w.taxable > 0 ? tax / w.taxable : 0)}. Credits: the basic personal amount, CPP, EI and the Canada employment amount${taxExtras(tables.taxedBy)}.`
  }
}

/** Under the worksheet. */
export const mathNotes = (h: Household, { it }: PayStory): ReadonlyArray<string> => {
  const { pay, working: { withholding: { left } } } = it
  return [
    ...(jobsOf(h).length > 1 ? ["Each of your jobs takes its own CPP and EI, up to each maximum. What's taken past the year's maximum for all of them together comes back when you file your taxes."] : []),
    ...(left.cpp === 0 ? [`With CPP done for the year, its enhanced part no longer comes off taxable income${totalOf(pay, "cpp2") > 0 ? "; CPP2, which comes in after it, does." : ", so income tax goes up a little."}`] : []),
    "An estimate: income tax is worked out as if every pay this year were like this one, the way payroll does it."
  ]
}
/** A year whose tables aren't out. */
export const carriedWords = (year: number, isCarried: boolean): string | undefined => (isCarried ? `${year}'s tax tables aren't published yet; this uses the latest ones.` : undefined)
export const storysCarriedWords = ({ it }: PayStory): string | undefined => carriedWords(yearOf(it), it.working.tables.isCarriedForward)
