import { type Costs, isAtLeastMadeOf, type MadeOf, type PeriodReturn, type Performance, shareOf, sharesOf } from "../../../contexts/investments/index.ts"
import { type Cents, Money } from "../../../shared-kernel/index.ts"
import { investmentReport } from "../../investments/report.ts"
import { aLot, inOnePlaceSays, untoldSays, withoutHistorySays } from "../../investments/words.ts"
import { type Asked, dollars, nothing, shows, tool } from "../tool.ts"
import { iso } from "../words.ts"

/* The Investments screen's figures: about the past, from the latest sync. */

const percent = (share: number | undefined, places = 1): number | null => (share === undefined ? null : Number((share * 100).toFixed(places)))
const orNone = (c: Cents | undefined): number | null => (c === undefined ? null : dollars(c))

const over = (r: PeriodReturn | undefined) => r === undefined ? null
  : { from: iso(r.from), to: iso(r.to), growth: dollars(r.gain), yourReturnPercent: percent(r.rate), investmentsReturnPercent: percent(r.timeWeighted) }
const done = (name: string, p: Performance) => ({
  name, worth: dollars(p.value), putIn: orNone(p.netDeposits), growth: orNone(p.growth), growthOnWhatWasPutInPercent: percent(p.growthRate), thisYear: over(p.thisYear), last12Months: over(p.lastYear)
})

const costOf = ({ isAtLeast, rate, yearly }: Pick<Costs, "isAtLeast" | "rate" | "yearly">) => isAtLeast && yearly === 0 ? { percentAYear: null, dollarsAYear: null, atLeast: true } : { percentAYear: percent(rate, 2), dollarsAYear: dollars(yearly), atLeast: isAtLeast }

const madeOf = (made: MadeOf) => { const shares = sharesOf(made); return { stocksPercent: percent(shares?.stocks), bondsPercent: percent(shares?.bonds), cashAndOtherPercent: percent(shares?.other), atLeast: isAtLeastMadeOf(made) } }

const notes = [
  "Amounts in Canadian dollars. Growth is worth less what was put in, over the life of each account. yourReturnPercent counts when money went in or came out; investmentsReturnPercent leaves that out: how the investments themselves did. Both are about the past and don't say what comes next.",
  "`total` is the screen's summary: all accounts together, or the only one. `accounts` starts with \"All accounts\" when there's more than one. Accounts under $100 aren't listed but count in it. managementFeesAYearPercent: management fees less rebates over the last 12 months, against the account's average value; 0 when there's none, null when that isn't known. What funds cost inside (their MER) isn't in it: see yearlyCosts. That adds management fees and the fund costs the person typed, as a share of today's value; atLeast is true when part isn't known, and notTyped names what the person hasn't typed. null: nothing of it is known; holdingsNotRead: what's in the account hasn't come in. A group plan's planCostPercent has its fees in it. They're already in the value and the returns.",
  "Holdings are added up across accounts. What a group plan through work holds isn't listed by Wealthsimple, but it's invested, not cash; its gain is its growth. A managed portfolio's funds aren't listed by Wealthsimple: they're named from the dividends they paid, and its gain is its growth. `aLotInOnePlace` is null when nothing is over its share.",
  "stocksAndBonds looks inside the funds, by what an all-in-one fund aims for or what the person typed, without savings accounts. atLeast is true when part isn't known, and notTyped names it; null: nothing of it is known. guidelineGrowthPercent is what Canadian planners are told to have such a mix grow by a year over the long run, less what the account costs; atMost: not all its costs are known; null: part of what's in the account isn't known or has no guideline. It isn't a prediction, nor a target for the mix.",
  "These are facts about the past from the latest sync, not advice: the person sees them on Financy's Investments screen."
]

const investments = ({ dayOf, household: h, today }: Asked) => {
  const report = investmentReport(h, today, dayOf), link = h.investments.wealthsimple
  if (!report || !link) return shows({ today: iso(today), accounts: null, note: "No investment accounts are linked. The person connects Wealthsimple in Financy, on the Investments screen." })
  const { costs, holdings, inOnePlace, madeOf: all, rows, untold, whole, withoutHistory } = report, sharePercent = (c: Cents) => percent(shareOf(c, holdings)), part = (c: Cents) => ({ worth: dollars(c), sharePercent: sharePercent(c) })
  const only = link.accounts.length === 1 ? rows[0]?.name : undefined
  return shows({
    today: iso(today), synced: link.lastSync && iso(dayOf(link.lastSync)), total: whole ? done(only ?? "All accounts", whole) : null,
    accounts: rows.map(({ fees, id, name, note, performance }) => ({ ...done(name, performance), type: note, ...(id === "all" ? {} : { managementFeesAYearPercent: percent(fees, 2) }) })),
    holdings: {
      asOf: link.holdingsAsOf && iso(dayOf(link.holdingsAsOf)), total: dollars(holdings.total), mix: holdings.mix.map(({ kind, value }) => ({ kind, ...part(value) })),
      holdings: holdings.each.map((x) => ({
        symbol: x.symbol, name: x.name || undefined, kind: x.kind, currency: x.currency, in: x.accounts, units: Number(x.quantity.toFixed(4)), ...part(x.value), gain: orNone(x.gain)
      })),
      managedPortfolios: holdings.managed.map(({ account, funds, growth, name }) => ({ in: name, ...part(account.value ?? Money.zero), growth: orNone(growth), fundsPayingDividends: funds })),
      groupPlans: holdings.group.map(({ account, growth, name }) => ({ in: name, ...part(account.value ?? Money.zero), growth: orNone(growth) })),
      cashAndSavings: holdings.cash > 0 ? part(holdings.cash) : undefined
    },
    yearlyCosts: costs.each.length === 0 ? null : {
      ...costOf(costs), accounts: costs.each.map((c) => ({ in: c.name, 
        ...(c.isAllInOne ? { planCostPercent: c.untyped.length > 0 ? null : percent(c.inside, 3) } : { managementFeesPercent: percent(c.charged, 2), insideFundsPercent: c.isUnread || (c.made.length > 0 && c.untyped.length === c.made.length) ? null : percent(c.inside, 3) }),
        ...costOf(c), holdingsNotRead: c.isUnread || undefined, notTyped: c.without.length > 0 ? c.without : undefined })),
      typed: costs.toType.flatMap(({ name, typed }) => (typed ? [{ of: name, percentAYear: percent(typed.rate, 3), typedOn: iso(typed.on) }] : []))
    },
    stocksAndBonds: all.each.length === 0 ? null : {
      worth: dollars(all.worth), ...madeOf(all.made), accounts: all.each.map((a) => ({
        in: a.name, ...madeOf(a.made), holdingsNotRead: a.isUnread || undefined, notTyped: a.without.length > 0 ? a.without : undefined, guidelineGrowthPercent: percent(a.guideline?.rate), atMost: a.guideline?.isAtMost || undefined
      }))
    },
    aLotInOnePlace: inOnePlace.length === 0 ? null : { lines: inOnePlace.map(inOnePlaceSays), whatItMeans: aLot.means, whatItCantSee: aLot.limits },
    notes: [...notes, ...(untold.length > 0 ? [untoldSays(untold)] : []), ...(withoutHistory.length > 0 ? [withoutHistorySays(withoutHistory)] : [])]
  })
}

export const seeingInvestments = { get_investments: tool("The investments as the app's Investments screen shows them, from the linked Wealthsimple accounts, to review them or to answer \"how are my investments doing?\": what they're worth, what's been put in and the growth; for each account and all of them together, the return this year and over the last 12 months, both counting when money went in or out (yourReturn) and leaving it out (investmentsReturn, how the investments themselves did), and management fees a year; what it all costs a year with the fund costs that were typed; how much is in stocks and in bonds, inside the funds; the mix by kind (funds, stocks, cash and savings, managed portfolios, group plans…); every holding with its units, worth, share and gain; and the note when a lot rests on one holding, one kind or one currency. Figures from the latest sync, about the past, not a forecast.", nothing, (_, asked) => investments(asked)) }
