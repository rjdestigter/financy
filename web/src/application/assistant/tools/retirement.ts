import type { PlanYear } from "../../../contexts/forecast/index.ts"
import type { Household } from "../../../contexts/household/index.ts"
import { findAccount } from "../../../contexts/ledger/index.ts"
import {
  ageOn, type Benefits, birthday, everydayAccountOf, extraAccountOf, indexationOf, isPension, type PlanIncome, retireDay, type RetirementPlan, savedForRetirement, topUpAccounts
} from "../../../contexts/retirement/index.ts"
import { type AccountId, type Cents, type Day, Money } from "../../../shared-kernel/index.ts"
import { isTakeHomePay } from "../../pay/take-home.ts"
import { takeHome } from "../../retirement/based-on.ts"
import { lastDayOfWork, planAhead } from "../../retirement/plan-ahead.ts"
import { allMoney, planView, type PlanView } from "../../retirement/plan-view.ts"
import { openEndedJobs } from "../../retirement/trying.ts"
import { answerLine, answerNote, comesIn, gapWords, scenarios } from "../../retirement/words.ts"
import { type Asked, dollars, nothing, shows, tool } from "../tool.ts"
import { accountName, iso, isoMonth } from "../words.ts"

/* The retirement plan, as the Plan screen shows it, with each set of returns. */

const inDollars = (perYear: number): number => Math.round(perYear)

/** Whether the money lasts. */
const lasts = (v: PlanView) => ({
  rates: v.scenario, lasts: v.runsOut === undefined, leftAtEnd: dollars(v.leftAtEnd),
  ...(v.runsOut === undefined ? {} : { runsOutAt: v.runsOutAt, runsOutIn: isoMonth(v.runsOut), moneyBackAt: v.backAt })
})

const income = (i: PlanIncome) => ({
  name: i.name, perYear: dollars(i.annual), fromAge: i.fromAge, toAge: i.toAge, risesWithInflation: indexationOf(i), taxed: i.taxable, countsAsPension: isPension(i), source: i.source
})

const savedAccounts = (h: Household, plan: RetirementPlan, { saved }: PlanView) => savedForRetirement(plan, h.ledger.accounts).map((a) => {
  const s = saved.find((x) => x.account === a.id)
  return {
    name: a.name, registration: a.registration?.toUpperCase(), balanceAsOf: iso(a.known.day), balance: dollars(a.known.amount),
    ...(s ? {
      today: dollars(s.now), yearlyRate: s.rate, goingInUntilRetired: dollars(s.goingIn), takenOutUntilRetired: dollars(s.takenOut), growthUntilRetired: dollars(s.growth),
      atRetirementAsScheduled: dollars(s.then), atRetirement: dollars(s.thenInTodays)
    } : {})
  }
})

const homeSale = (h: Household, plan: RetirementPlan, { sale }: PlanView) => sale && plan.homeSale && {
  home: accountName(h, plan.homeSale.homeAccountID), date: iso(sale.day), age: ageOn(plan.birth, sale.day), price: dollars(sale.price), sellingCosts: dollars(sale.costs), mortgageLeft: dollars(sale.owed),
  proceeds: dollars(sale.proceeds), proceedsInTodaysDollars: dollars(sale.proceedsToday), into: sale.into && accountName(h, sale.into),
  rentMonthly: plan.homeSale.rentMonthly > 0 ? dollars(plan.homeSale.rentMonthly) : undefined
}

const partner = ({ partner: p, splitPension }: RetirementPlan, benefits: Benefits | undefined, today: Day) => p && {
  name: p.name.trim() || "Your partner", age: ageOn(p.birth, today), cppStartAge: p.cppStartAge, oasStartAge: p.oasStartAge, yearsInCanada: p.yearsInCanada, pensionsAndOtherIncome: p.pensions.map(income),
  pensionSplit: splitPension ?? true, cppPerYearAt65: p.cppAt65 === undefined ? undefined : dollars(p.cppAt65),
  ...(benefits ? { cppPerYearFromStart: inDollars(benefits.cpp(birthday(p.birth, p.cppStartAge))), oasPerYearFromStart: inDollars(benefits.oas(birthday(p.birth, p.oasStartAge))) } : {})
}

/** What the plan is based on. */
const basedOn = (h: Household, plan: RetirementPlan, view: PlanView, benefits: ReadonlyArray<Benefits>, today: Day) => {
  const [mine, partners] = benefits, last = lastDayOfWork(h), net = takeHome(h), { accounts } = h.ledger, at65 = plan.cppAt65 === undefined ? mine?.estimate?.at65 : dollars(plan.cppAt65)
  return {
    age: ageOn(plan.birth, today), workEndsAtAge: plan.retireAge, retiredFrom: iso(retireDay(plan)), lastDayOfWork: last === undefined ? undefined : iso(last), planRunsToAge: plan.lifeExpectancy, inflation: plan.inflation,
    takeHomePayPerYear: net === undefined ? undefined : dollars(net),
    cpp: {
      startAge: plan.cppStartAge, perYearAt65: at65 === undefined ? 0 : inDollars(at65), perYearFromStart: mine && inDollars(mine.cpp(birthday(plan.birth, plan.cppStartAge))),
      from: plan.cppAt65 === undefined ? "an estimate from pay" : "the person's CPP statement"
    },
    oas: { startAge: plan.oasStartAge, yearsInCanada: plan.yearsInCanada, perYearFromStart: mine && inDollars(mine.oas(birthday(plan.birth, plan.oasStartAge))) },
    pensionsAndOtherIncome: plan.pensions.map(income), accounts: savedAccounts(h, plan, view), atRetirement: view.saved.length === 0 ? undefined : dollars(Money.sum(view.saved.map((s) => s.thenInTodays))),
    everydayAccount: everydayAccountOf(plan, accounts)?.name, comfortableAmount: plan.moves && dollars(plan.moves.cushion), extraGoesInto: plan.moves && extraAccountOf(plan, accounts)?.name,
    homeSale: homeSale(h, plan, view), partner: partner(plan, partners, today)
  }
}

const unlessNone = (c: Cents): number | undefined => (c === 0 ? undefined : dollars(c))
const oneYear = (h: Household, order: ReadonlyArray<AccountId>) => (y: PlanYear) => {
  const place = (id: AccountId): number => { const at = order.indexOf(id); return at < 0 ? order.length : at }
  const from = [...y.taken].filter(([, amount]) => amount > 0).map(([id]) => id).toSorted((a, b) => place(a) - place(b))
  return {
    age: y.age, year: y.year, spending: dollars(y.spending), comesIn: dollars(comesIn(y)), pay: unlessNone(y.work), cppPaid: unlessNone(y.cpp), oasPaid: unlessNone(y.oas), pensions: unlessNone(y.pensions),
    seniorsBenefits: unlessNone(y.supplements), rent: unlessNone(y.rent), putAway: unlessNone(y.putAway), tax: dollars(y.tax), fromSavings: dollars(y.savings),
    takenFrom: from.length > 0 ? from.map((id) => accountName(h, id)) : undefined, retirementSavings: dollars(y.saved), everydayAccounts: dollars(y.everyday), allMoney: dollars(allMoney(y))
  }
}

const toCheck = (h: Household, { gaps }: PlanView): ReadonlyArray<string> => {
  const { main } = h.payroll, into = main?.rrspAccountID && findAccount(h.ledger, main.rrspAccountID)
  return [
    ...(main && main.rrspRate + main.employerRRSPRate > 0 && !into ? ["RRSP contributions come off the pay, but no account is chosen for them on Pay, so this forecast leaves them out."] : []),
    ...openEndedJobs(h).map((i) => `${i.name} has no last day set on Pay, so its pay carries on to the end of the plan.`), ...gaps.map(gapWords)
  ]
}

const retirement = ({ household: h, today }: Asked) => {
  const ahead = planAhead(h, today), chosen = h.preferences.rateScenario ?? "expected", view = ahead && planView(h, today, chosen)
  if (!ahead || !view) return shows({ today: iso(today), plan: null, note: "There's no retirement plan yet. The person sets one up on Financy's Retirement screen." })
  const { benefits, plan } = ahead, others = scenarios.flatMap(({ id }) => (id === chosen ? [] : planView(h, today, id) ?? [])), checks = toCheck(h, view), takesHome = isTakeHomePay(h)
  const most = view.years.reduce<PlanYear | undefined>((so, y) => (so === undefined || allMoney(y) > allMoney(so) ? y : so), undefined), order = topUpAccounts(plan, h.ledger.accounts).map((a) => a.id)
  return shows({
    today: iso(today), rates: chosen,
    onTrack: { ...lasts(view), answer: `${answerLine(view, plan)}. ${answerNote(view, [], plan)}`, most: most && { age: most.age, allMoney: dollars(allMoney(most)) }, otherRates: others.map(lasts) },
    plan: basedOn(h, plan, view, benefits, today), years: view.years.map(oneYear(h, order)), toCheck: checks.length > 0 ? checks : undefined,
    notes: [
      `Amounts are in today's dollars, at ${Number((plan.inflation * 100).toFixed(2))}% inflation a year, so a figure decades out means what it would buy now. Except, as scheduled in the dollars of their own day: each account's goingInUntilRetired, takenOutUntilRetired, growthUntilRetired and atRetirementAsScheduled, and the home sale's price, sellingCosts, mortgageLeft and proceeds (proceedsInTodaysDollars is that in today's dollars).`,
      "`onTrack` counts every account, retirement savings and everyday ones; `leftAtEnd` is all the money at the start of the last year planned to. `otherRates` is the same plan with the other returns.",
      `Each year: \`comesIn\` is before tax (pay, CPP, OAS, pensions and seniors' benefits, which aren't taxed); \`fromSavings\` is what's taken from savings before tax; \`allMoney\` is at the start of the year.${
        h.scheduling.items.some((i) => i.isActive && takesHome(i)) ? " Pay that's only a bank deposit, with no job on the Pay screen, is take-home: its tax is off already, so it's in `pay` after tax and not in `tax`." : ""}`,
      "It's the app's forecast, an estimate rather than advice: the person changes the plan on Financy's Retirement screen."
    ]
  })
}

export const seeingThePlan = { get_retirement: tool("The retirement plan as the app's Retirement screen shows it, to review it or to answer \"will we have enough to retire?\": whether the money lasts to the age the plan runs to, counting every account, with the chosen returns and with conservative and optimistic ones; what the plan is based on (age, when work ends, CPP and OAS start ages and amounts, workplace pensions and other retirement income, the accounts saved for retirement and what each would hold on the day work ends, the everyday account, selling the home, a partner); and each year from now to the end of the plan: what's spent, what comes in (pay, CPP, OAS, pensions, seniors' benefits), tax, what's taken from savings and from which accounts, and all the money left. Amounts are in today's dollars, except the few the answer's notes name as scheduled.", nothing, (_, asked) => retirement(asked)) }
