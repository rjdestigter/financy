import { guideline, type InOnePlace, otherKind, type PeriodReturn, type Split } from "../../contexts/investments/index.ts"
import type { RetirementPlan } from "../../contexts/retirement/index.ts"
import { type Cents, Days, Money } from "../../shared-kernel/index.ts"
import type { PlanView } from "../retirement/plan-view.ts"
import { answerLine } from "../retirement/words.ts"

/* What the Investments screen says. */

export const wholeMoney = (c: Cents): string => Money.formatMoney(c, { decimals: false })
/** "15.0%", or "−4.3%" with a real minus sign. */
export const percent = (rate: number, places = 1): string => {
  const size = Math.abs(rate * 100).toFixed(places)
  return `${rate < 0 && Number(size) !== 0 ? "−" : ""}${size}%`
}

export const byAccountSays = "Growth is value less what you put in. Your return counts when you put money in or took it out; Investments is how the investments themselves did, leaving out what you put in. Both are about the past and don't say what comes next."
export const feesSay = "Management fees a year: what an account was charged for being managed, less rebates, over the last 12 months, against its average value. None means there's no such fee, or it was all paid back; a dash means it isn't known. What funds cost inside is under What it costs. With less than a year of activity, what it's paid so far is scaled up to a year. What you've put in covers the life of each account. Accounts under $100 aren't listed but count in the total."
export const costsSay = "What's charged to your accounts, and what funds take out of their own price before you see it."
export const costsAre = "A fund's fact sheet has its cost as the MER, or management expense ratio."
export const costsMean = "Both are already in the value and the returns on this page. A dollar amount is for a year at today's value."
/** "At least", when there's more to it that isn't known. */
export const atLeast = (says: string, isAtLeast: boolean): string => (isAtLeast ? `At least ${says}` : says)
export const nextToPlanSays = "What went in is less what was taken out, and so is what the plan counts on, from your scheduled items, your pay, and what the plan itself takes out, such as tax. One year's return says little about a plan that runs for decades, so it isn't here."
export const guidelineSays = `The guideline is what financial planners in Canada are told to use for ${guideline.year}, as an average over the long run, less what the account costs. It has ${percent(guideline.bonds)} a year for bonds and ${percent(guideline.cash)} for cash. For stocks it goes by region, from 6.3% to 7.5%; Financy takes ${percent(guideline.stocks)} for all. What's neither stocks nor bonds counts as cash. It isn't a prediction. A dash means part of what's in the account isn't known, or has no guideline, such as crypto. An account's growth is changed in Settings, under Accounts.`
export const atMost = (says: string, isAtMost: boolean): string => (isAtMost ? `At most ${says}` : says)
export const madeOfSays = "What your investments are made of, looking inside the funds and added up across accounts. Savings accounts aren't counted."
export const madeOfMeans = "More in stocks has meant more growth over long stretches, and deeper drops along the way. All-in-one funds from Vanguard and iShares, such as VBAL and VEQT, count as the split they aim for."
export const splitsAre = "From a fund's page or a statement: 60/40 is 60% stocks and 40% bonds, and with 60/37 the rest is cash or something else."
/** "Costs: XEQT 0.19%, VFV 0.09%, 4 not known" */
export const typedWords = (what: string, all: ReadonlyArray<{ readonly name: string; readonly is: string | undefined }>): string => {
  const known = all.flatMap(({ is, name }) => (is === undefined ? [] : [`${name} ${is}`])), unknown = all.length - known.length
  return `${what}: ${[...known.slice(0, 3), ...(known.length > 3 ? [`${known.length - 3} more`] : []), ...(unknown > 0 ? [`${unknown} not known`] : [])].join(", ")}`
}
/** "60/40", or "60/37.1". */
export const splitWords = ({ bonds, stocks }: Split): string => [stocks, bonds].map((s) => String(Number((s * 100).toFixed(3)))).join("/")
/** How long the money lasts with the returns that are looked at, and with low ones once that's worked out. */
export const planLasts = (view: PlanView, low: PlanView | undefined, plan: RetirementPlan): string => {
  const lasts = ({ runsOutAt }: PlanView): string => (runsOutAt === undefined ? `it lasts past ${plan.lifeExpectancy}` : `it runs out at ${runsOutAt}`)
  return `${answerLine(view, plan)} with ${view.scenario} returns.${low ? ` With conservative ones, ${lasts(low)}.` : ""}`
}
export const untaxedSays = "Dividends and interest inside RRSPs and TFSAs aren't taxed. What your other accounts paid goes to the tax estimate on Pay."
export const gainSays = "Gain is what a holding is worth less what was paid for it; for a managed portfolio or a group plan, its value less what's been put in. Wealthsimple doesn't list what's inside those; a managed portfolio's funds are named from the dividends they paid. Holdings in US dollars are shown in Canadian dollars."

const listed = new Intl.ListFormat("en")
export const untoldSays = (names: ReadonlyArray<string>): string => `Wealthsimple didn't say what ${listed.format(names)} ${names.length === 1 ? "is worth, so it isn't" : "are worth, so they aren't"} counted.`
export const withoutHistorySays = (names: ReadonlyArray<string>): string => `Without ${listed.format(names)}, whose history hasn't come in yet. Returns for all accounts wait for it.`

/** Behind a return: how much it was, and between which days. */
export const returnSays = (r: PeriodReturn, isInvestments = false): string => {
  const days = `from ${Days.mediumDate(r.from)} to ${Days.mediumDate(r.to)}`
  return isInvestments ? `How the investments did ${days}, leaving out what you put in` : `${Money.formatMoney(r.gain)} ${days}`
}

const currencyNames: Readonly<Record<string, string>> = { USD: "US dollars" }
/** A fact about one thing that's a lot of the whole. */
export const inOnePlaceSays = ({ name, of, share }: InOnePlace): string =>
  `${percent(share)} of the total here is ${of === "holding" ? `in one holding: ${name}` : of === "currency" ? `priced in ${currencyNames[name] ?? name}` : `in ${name === otherKind ? "holdings of other kinds" : name.toLowerCase()}`}.`
export const aLot = {
  title: "A lot in one place", means: "When a lot rests on one thing, a drop in that one thing moves your whole total more.",
  limits: "Financy can't see inside funds, managed portfolios or group plans, so this doesn't count what they hold."
} as const
