import { type Province, nameInASentence, provinceNames } from "../../contexts/calendar/index.ts"
import { type Household, jobsOf } from "../../contexts/household/index.ts"
import { findAccount, rateFor, type RateScenario } from "../../contexts/ledger/index.ts"
import { yearTables } from "../../contexts/payroll/index.ts"
import { ageOn, indexationOf, isPension, type RetirementPlan, rulesOf, savedForRetirement } from "../../contexts/retirement/index.ts"
import { type Cents, type Day, Days, Money, type ScheduledItemId } from "../../shared-kernel/index.ts"
import type { Screen } from "../arrangement.ts"
import { percent, wholeDollars } from "../pay/figures.ts"
import { depositOf } from "../pay/job-pays.ts"
import { lastDayOfWork, planAhead, yearlyGross } from "./plan-ahead.ts"
import type { PlanView } from "./plan-view.ts"
import { scenarios, whole } from "./words.ts"

/* What a plan rests on: every figure, where it comes from, and where it's changed. */

export interface BasisLine { readonly name: string; readonly text: string; readonly item?: ScheduledItemId | undefined }
export interface Basis { readonly title: string; readonly changedIn?: Screen; readonly lines: ReadonlyArray<BasisLine> }

const wholePercent = (share: number): string => `${Math.round(share * 100)}%`

const savings = (h: Household, plan: RetirementPlan): Basis => ({
  title: "Your accounts",
  lines: savedForRetirement(plan, h.ledger.accounts).map((a) => {
    const rate = (s: RateScenario) => { const r = rateFor(a, s); return r === undefined ? "—" : percent(r) }
    const grows = a.kind === "investment" ? `grows ${scenarios.map((s) => rate(s.id)).join(" / ")} a year, conservative / expected / optimistic`
      : `earns ${rateFor(a, "expected") === undefined ? "nothing" : `${rate("expected")} a year`} in every forecast`
    return { name: a.name, text: `${whole(a.known.amount)}, the balance as of ${Days.mediumDate(a.known.day)} · ${grows}` }
  })
})

const flows = (h: Household, { flows }: PlanView): Basis => {
  const called = (id: Parameters<typeof findAccount>[1] | undefined) => (id === undefined ? undefined : findAccount(h.ledger, id)?.name)
  return {
    title: "Scheduled items into and out of them until you retire", changedIn: "scheduled",
    lines: flows.length === 0 ? [{ name: "None", text: "Nothing scheduled goes in or comes out, so they only grow. Add a scheduled transfer to count regular saving." }] : flows.map((f) => {
      const isIn = f.total > 0, other = called(f.other), size = (c: Cents) => whole(Money.cents(Math.abs(c)))
      return {
        name: f.name, item: f.item,
        text: `${size(f.each)} ${isIn ? "into" : "out of"} ${called(f.account) ?? "an account"}${other === undefined ? "" : ` ${isIn ? "from" : "to"} ${other}`}, ${f.times === 1 ? "once" : `${f.times} times`}, ${Days.monthYear(f.first)} to ${Days.monthYear(f.last)}: ${size(f.total)} in all`
      }
    })
  }
}

const statementsOfAYear = 6
/** The middle of the last six statements' net pay, over a year. */
export const takeHome = (h: Household): Cents | undefined => {
  const { main } = h.payroll, nets = main?.statements.toSorted((a, b) => b.payDate - a.payDate).slice(0, statementsOfAYear).map((s) => s.net).toSorted((a, b) => a - b)
  return main && nets && nets.length > 0 ? Money.cents(nets[Math.floor(nets.length / 2)]! * main.periodsPerYear) : undefined
}

const pay = (h: Household, plan: RetirementPlan, today: Day): Basis => {
  const { main, others = [] } = h.payroll, last = lastDayOfWork(h), raise = main?.yearlyRaise, into = main?.rrspAccountID && findAccount(h.ledger, main.rrspAccountID)
  const ahead = planAhead(h, today), estimate = ahead?.benefits[0]?.estimate, rules = rulesOf(plan), net = takeHome(h)
  return {
    title: "Your pay", changedIn: "pay",
    lines: [
      ...(jobsOf(h).length === 0 ? [{ name: "Your job", text: "None is set up on Pay." }] : [{
        name: "Your job", text: last === undefined ? "Not every job has a last day, so pay carries on." : `Pay stops after your last day, ${Days.mediumDate(last)}, at ${ageOn(plan.birth, last)}.`
      }]),
      ...(main ? [
        {
          name: "Raises", text: raise === undefined ? "None: forecast pays stay at today's salary. Set a yearly raise on Pay."
            : `${percent(raise)} a year from your last pay statement on, until you retire. In today's dollars that's ${raise > plan.inflation ? "a little more each year." : raise < plan.inflation ? "a little less each year." : "the same."}`
        },
        { name: "Payroll RRSP", text: into ? `Yours and your employer's, from each pay, into ${into.name} until your last day.` : "Not counted: choose the account on Pay." }
      ] : []),
      ...(others.length === 0 ? [] : [{
        name: others.length === 1 ? "Your other job" : "Your other jobs",
        text: `${others.map((job) => {
          const schedule = depositOf(h, job)?.schedule
          return `${job.employer}${schedule ? ` from ${Days.monthYear(schedule.start)}${schedule.end.kind === "on" ? ` to ${Days.monthYear(schedule.end.day)}` : ""}` : ""}`
        }).join("; ")}. Pays are worked out on Pay, with what's taken off each one, and taxed with the rest of the year's income.`
      }]),
      ...(main ? [{ name: "Take-home pay", text: net === undefined ? "No pay statements yet." : `${whole(net)} a year (the middle of your last six statements). For comparing with what you want to live on.` }] : []),
      estimate && main && ahead
        ? {
          name: "CPP estimate",
          text: `Gross pay ${whole(yearlyGross(h, today))} a year × ${wholePercent(rules.careerPayShare)} for a career average = ${wholePercent(estimate.payShare)} of the ${wholeDollars(yearTables(Days.civil(today).year, h.daysOff.province).ceiling)} limit (YMPE), for ${estimate.years} of 39 years (working from ${rules.careerStartAge} to ${Math.min(ahead.plan.retireAge, plan.cppStartAge, 65)}) → ${wholeDollars(estimate.at65)} a year at 65. Your statement's figure is better: enter it under CPP, OAS and pensions.`
        }
        : { name: "CPP", text: plan.cppAt65 === undefined ? "None: there's no pay to estimate it from. Enter your statement's figure under CPP, OAS and pensions." : `${whole(plan.cppAt65)} a year at 65, from your statement` }
    ]
  }
}

const pensions = ({ pensions }: RetirementPlan): Basis => ({
  title: "Pensions and other income",
  lines: pensions.length === 0 ? [{ name: "None", text: "Add a workplace pension under Your plan." }] : pensions.map((p) => {
    const share = indexationOf(p)
    return {
      name: p.name,
      text: `${whole(p.annual)} a year from ${p.fromAge}, ${share >= 1 ? "rising with inflation" : share > 0 ? `rising by ${wholePercent(share)} of inflation` : "not indexed"}, ${p.taxable ? (isPension(p) ? "taxed as a pension" : "taxed, not a pension") : "not taxed"}${p.source === undefined ? "" : `. ${p.source}`}`
    }
  })
})

const provincesBenefit: Partial<Record<Province, string>> = { AB: "the Alberta Seniors Benefit", ON: "Ontario's GAINS", SK: "Saskatchewan's Seniors Income Plan" }

const builtIn = (h: Household, plan: RetirementPlan, { scenario, years }: PlanView, today: Day): Basis => {
  const { province } = h.daysOff, { year } = Days.civil(today), taxed = yearTables(year, province).taxedBy, benefit = provincesBenefit[province], lastWork = years.findLast((y) => y.work > 0)
  return {
    title: "Built into the app",
    lines: [
      {
        name: "Tax",
        text: `Federal and ${provinceNames[taxed]} brackets and credits for ${year}, from the payroll tables, with the age amount (65+) and the pension income amount. TFSA withdrawals aren't taxed; RRSP, RRIF, LIF and FHSA withdrawals are; a quarter of other withdrawals counts, for the growth in them.${plan.partner === undefined ? "" : ` You and ${plan.partner.name.trim() || "your partner"} each have your own return${plan.splitPension === false ? "" : ", with pension income split between you when it lowers your tax together"}.`}`
      },
      { name: "CPP rules", text: "0.6% less for each month started before 65 (from 60), 0.7% more for each month after (to 70); 39 of 47 contributory years count." },
      { name: "OAS rules", text: "A 40th of the full amount for each year in Canada after 18; 0.6% more for each month started after 65 (to 70); 10% more from 75; paid back at 15% of income over the threshold." },
      {
        name: "GIS and seniors' benefits",
        text: `The Guaranteed Income Supplement at the October to December 2026 rates, for anyone getting OAS, by the year before's income less OAS and part of any pay (a couple's together). ${benefit === undefined ? `A benefit for seniors in ${nameInASentence(province)} isn't built in yet.` : `Also ${benefit}, by the same income.`} None of it is taxed. The Allowance, for a partner aged 60 to 64, isn't included.`
      },
      {
        name: "One forecast",
        text: `Every year on this screen is read from the same forecast as Cash flow and the calendar, run to ${plan.lifeExpectancy}: your income and expenses until their end dates, the transfers you've scheduled, CPP, OAS and pensions by age, and selling the home. Savings grow at each account's ${scenario} rate the whole way. Amounts are turned into today's dollars at ${percent(plan.inflation)} inflation.`
      },
      { name: "Work income", text: `Pay and other scheduled income, before tax, until each item's end date${lastWork ? (lastWork === years.at(-1) ? ". Some of it has no end date, so it carries on." : `; the last is in the year you're ${lastWork.age}.`) : "."}` },
      { name: "Not included", text: "TFSA and RRSP contribution room, and the tax on RRSP withdrawals before 65 beyond the brackets." }
    ]
  }
}

export const basisOf = (h: Household, plan: RetirementPlan, view: PlanView, today: Day): ReadonlyArray<Basis> => [
  savings(h, plan), flows(h, view), pay(h, plan, today), pensions(plan), builtIn(h, plan, view, today)
]

export const estimates = "Financy's forecasts, tax figures and retirement plan are estimates, worked out from what you've entered and imported. They aren't tax, legal or financial advice. Check anything that matters against your own statements and the CRA's figures, or with a professional, before you act on it."

// ── To check ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** Income put into the account a job's contributions already go to: it may be the same money twice. */
export const countedTwice = (h: Household): ReadonlyArray<{ readonly item: ScheduledItemId; readonly name: string; readonly into: string }> => {
  const jobs = jobsOf(h), into = new Set(jobs.map((j) => j.rrspAccountID)), pays = new Set(jobs.map((j) => j.ruleID))
  return h.scheduling.items.flatMap(({ flow, id, isActive, name }) => isActive && flow.kind === "income" && into.has(flow.account) && !pays.has(id)
    ? [{ item: id, name, into: findAccount(h.ledger, flow.account)?.name ?? "an account" }] : [])
}
