import type { AtAge, Outcome, PlanBar, PlanGap, PlanYear, Question } from "../../contexts/forecast/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import { type Account, findAccount, type RateScenario } from "../../contexts/ledger/index.ts"
import { ageOn, birthday, everydayAccountOf, type RetirementPlan, topUpAccounts } from "../../contexts/retirement/index.ts"
import { type AccountId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import type { Trial } from "../session.ts"
import { allMoney, type PlanView } from "./plan-view.ts"
import { endAgeOf } from "./trying.ts"

/* What the Plan screen says of a plan. */

export const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })
const names = (all: ReadonlyArray<string>): string => new Intl.ListFormat("en", { type: "conjunction" }).format(all)
const count = (n: number, one: string, many = `${one}s`): string => `${n} ${n === 1 ? one : many}`

export const scenarios: ReadonlyArray<{ readonly id: RateScenario; readonly name: string }> = [
  { id: "conservative", name: "Conservative" }, { id: "expected", name: "Expected" }, { id: "optimistic", name: "Optimistic" }
]

/** What to call the account that everything is paid from. */
export const everydayName = (h: Household, plan: RetirementPlan): string => everydayAccountOf(plan, h.ledger.accounts)?.name ?? "your everyday account"

// ── The answer ──────────────────────────────────────────────────────────────────────────────────────────────────────

export const answerLine = ({ runsOutAt }: PlanView, plan: RetirementPlan): string =>
  runsOutAt === undefined ? `Your money lasts past ${plan.lifeExpectancy}` : `Your money runs out at ${runsOutAt}`

/** What's behind the answer, with how the other returns would do as far as they're worked out. */
export const answerNote = (view: PlanView, others: ReadonlyArray<PlanView>, plan: RetirementPlan): string => {
  const inOthers = others.map((o) => `With ${o.scenario} returns: ${o.runsOutAt === undefined ? `${whole(o.leftAtEnd)} left` : `runs out at ${o.runsOutAt}`}.`)
  const its = view.runsOut === undefined
    ? [`With ${view.scenario} returns you'd have ${whole(view.leftAtEnd)} left at ${plan.lifeExpectancy}, in today's dollars, counting every account.`]
    : [`In ${Days.monthYear(view.runsOut)}, with ${view.scenario} returns, every account together can't cover what you spend.`, ...(view.backAt === undefined ? [] : [`There's money again at ${view.backAt}.`])]
  return [...its, ...inOthers].join(" ")
}

/** "Plan to 92 · 2% inflation · CPP from 65, estimated from your pay · OAS from 65 · born Mar 14, 1987". `countsCpp` is whether there's any. */
export const assumedWords = ({ birth, cppAt65, cppStartAge, inflation, lifeExpectancy, oasStartAge, partner, pensions }: RetirementPlan, countsCpp: boolean): string => [
  `Plan to ${lifeExpectancy}`, `${Number((inflation * 100).toFixed(2))}% inflation`, countsCpp ? `CPP from ${cppStartAge}, ${cppAt65 === undefined ? "estimated from your pay" : "from your statement"}` : cppAt65 === undefined ? "no CPP, as your pay gives nothing to estimate it from" : "no CPP, by your statement", `OAS from ${oasStartAge}`,
  pensions.length > 0 && count(pensions.length, "other income"), partner && `with ${partner.name.trim() || "your partner"}${partner.cppAt65 === undefined ? ", without their CPP" : ""}`, `born ${Days.mediumDate(birth)}`
].filter((w) => w).join(" · ")

/** What's being tried, and what it does. `before` can still be on its way. */
export const trialWords = ({ changes }: Trial, before: PlanView | undefined, now: PlanView | undefined, plans: { readonly before: RetirementPlan | undefined; readonly now: RetirementPlan }): string => {
  const lasts = (view: PlanView, plan: RetirementPlan, isPast: boolean) => view.runsOutAt === undefined
    ? `${isPast ? "lasted" : "lasts"} past ${plan.lifeExpectancy}, with ${whole(view.leftAtEnd)} left` : `${isPast ? "ran" : "runs"} out at ${view.runsOutAt}`
  return [
    `You changed ${changes.join(", ")}.`, ...(before && plans.before ? [`Before, your money ${lasts(before, plans.before, true)}.`] : []),
    now ? `Now your money ${lasts(now, plans.now, false)}.` : "Working out what it does…"
  ].join(" ")
}
export const trialTitle = ({ changes }: Trial): string => (changes.length === 1 ? "You're trying a change" : `You're trying ${changes.length} changes`)

// ── What to look at ─────────────────────────────────────────────────────────────────────────────────────────────────

export const gapWords = ({ account, from, kind, monthly, most, to }: PlanGap): string => {
  const when = `from ${Days.monthYear(from)} to ${Days.monthYear(to)}`, deep = Money.compactMoney(most)
  return kind === "short" ? `${account.name} goes short ${when}, by ${deep} at its lowest. About ${whole(monthly)} a month covers it.`
    : `Cash piles up in ${account.name} ${when}, to ${deep} more than you keep there. About ${whole(monthly)} a month could go elsewhere.`
}
export const gapsTitle = (n: number): string => `${n} stretch${n === 1 ? " needs" : "es need"} a transfer you haven't scheduled`

export const noLastDayWords = (jobs: ReadonlyArray<string>, age: number): string => {
  const one = jobs.length === 1
  return `${names(jobs)} ${one ? "has" : "have"} no end date, so this counts that pay for life. Drag the end of ${one ? "its bar" : "each bar"} on the timeline to when it stops, or end ${one ? "it" : "them"} at ${age} here and adjust from there.`
}

export const noEndWords = (kind: "income" | "expense", items: ReadonlyArray<{ readonly monthly: Cents }>, to: number): string => {
  const one = items.length === 1, what = kind === "income" ? count(items.length, "income item") : count(items.length, "expense")
  const runs = kind === "income" ? (one ? "it's paid" : "they're paid") : one ? "it runs" : "they run"
  return `${what} ${one ? "has" : "have"} no end date, so ${runs} for life in this forecast: about ${whole(Money.sum(items.map((i) => i.monthly)))} a month until ${to}.`
}

// ── The question ────────────────────────────────────────────────────────────────────────────────────────────────────

/** Coming up within a month or so. */
const isNow = (q: Question, today: Day): boolean => q.on <= Days.addMonths(today, 1)

export const questionTitle = (q: Question, plan: RetirementPlan, everyday: string, today: Day): string => {
  const age = ageOn(plan.birth, q.on)
  switch (q.kind) {
    case "short": {
      const lead = q.ranDry ? `At ${age} your ${q.ranDry.name} runs dry.` : q.incomeEnded !== undefined ? `At ${age} your income from ${q.incomeEnded} stops.`
        : isNow(q, today) ? "You're coming up short now." : `At ${age} you start coming up short.`
      return q.monthly > 0 ? `${lead} You need about ${whole(q.monthly)} a month.` : lead
    }
    case "extra": return `${isNow(q, today) ? "You" : `At ${age} you`} have about ${whole(q.monthly)} a month left over.`
    case "lump": return `At ${age}, ${whole(q.size)} lands in ${everyday} at once.`
  }
}
export const questionAsks = ({ kind }: Question, everyday: string): string =>
  kind === "short" ? `Which account should top up ${everyday} from here? The first top-up is larger: it also brings ${everyday} back up to its comfortable amount.`
    : kind === "extra" ? `Left alone it piles up in ${everyday}. Where should it go each month?` : "Where should it go? Any extra after it goes there too."
/** In words that follow "You changed". */
export const answerChanges = (q: Question, plan: RetirementPlan): string => {
  const age = ageOn(plan.birth, q.on)
  return q.kind === "short" ? `what tops up your everyday account from ${age}` : q.kind === "extra" ? `where extra goes from ${age}` : `where ${whole(q.size)} goes at ${age}`
}

/** What follows from an answer, and the amounts. */
export const outcomeWords = (q: Question, o: Outcome, plan: RetirementPlan): readonly [follows: string, amounts: string] => {
  const holds = `Has ${Money.compactMoney(o.holds)} then`
  if (o.kind !== "short") return [`About ${Money.compactMoney(o.later)} in it by ${ageOn(plan.birth, o.on)}`, holds]
  const { first, lastsUntil: until, monthly } = o
  const follows = until === undefined ? "Lasts the rest of your plan" : Days.daysBetween(q.on, until) <= 45 ? "Runs dry within weeks"
    : ageOn(plan.birth, until) === ageOn(plan.birth, q.on) ? `Lasts until ${Days.monthYear(until)}` : `Lasts until you're ${ageOn(plan.birth, until)}`
  const kept = (c: Cents) => (c > 0 ? `, ${whole(c)} of it held back for tax` : "")
  const amounts = monthly.gross <= 0 && first.gross <= 0 ? holds
    : monthly.gross <= 0 ? `${whole(first.gross)} at the start${kept(first.held)}`
    // The first top-up is told apart when it's the large one: it refills the everyday account as well.
    : first.gross > monthly.gross * 2 ? `${whole(first.gross)} to start, then about ${whole(monthly.gross)} a month${first.held > 0 || monthly.held > 0 ? `. Tax held back: ${whole(first.held)}, then ${whole(monthly.held)} a month` : ""}`
    : `About ${whole(monthly.gross)} a month${kept(monthly.held)}`
  return [follows, amounts]
}

// ── Year by year ────────────────────────────────────────────────────────────────────────────────────────────────────

export const comesIn = ({ cpp, oas, pensions, supplements, work }: PlanYear): Cents => Money.sum([work, cpp, oas, pensions, supplements])

const takenFrom = ({ taken }: PlanYear): ReadonlyArray<AccountId> => [...taken].flatMap(([id, amount]) => (amount > 0 ? [id] : []))
/** The years that matter: the first and the last, each one that takes from other accounts than the one before, every fifth age, and the one the money runs out in. */
export const yearsThatMatter = ({ runsOutAt, years }: Pick<PlanView, "runsOutAt" | "years">): ReadonlyArray<PlanYear> => {
  const from = years.map((y) => takenFrom(y).toSorted().join())
  return years.filter((y, i) => i === 0 || i === years.length - 1 || from[i] !== from[i - 1] || y.age % 5 === 0 || y.age === runsOutAt)
}
export const takenWords = (h: Household, plan: RetirementPlan, { runsOutAt }: Pick<PlanView, "runsOutAt">, y: PlanYear): string => {
  const order = topUpAccounts(plan, h.ledger.accounts).map((a) => a.id), turn = (id: AccountId) => (order.includes(id) ? order.indexOf(id) : order.length)
  const from = takenFrom(y).toSorted((a, b) => turn(a) - turn(b)).map((id) => findAccount(h.ledger, id)?.name ?? "an account")
  const isOut = runsOutAt !== undefined && (y.age === runsOutAt || (y.age > runsOutAt && allMoney(y) <= 0))
  const parts = [
    ...(from.length > 0 ? [`${from.join(", then ")}${y.age === runsOutAt ? ", then nothing's left" : ""}`] : []),
    ...(y.putAway > 0 ? [`${whole(y.putAway)} put away`] : []), ...(isOut && from.length === 0 ? ["Nothing left to take from"] : [])
  ]
  return parts.length === 0 ? "Covered by what comes in" : parts.join(" · ")
}
export const isPastTheEnd = ({ runsOutAt }: Pick<PlanView, "runsOutAt">, y: PlanYear): boolean => runsOutAt !== undefined && (y.age === runsOutAt || (y.age > runsOutAt && allMoney(y) <= 0))

// ── One age ─────────────────────────────────────────────────────────────────────────────────────────────────────────

const played: ReadonlySet<Account["kind"]> = new Set(["chequing", "savings", "cash", "investment"])
interface Held { readonly account: Account; readonly amount: Cents }
/** Every account at an age: money, then the home and what's owed, where there was or is any. */
export const accountsAt = (h: Household, now: AtAge, at: AtAge): { readonly money: ReadonlyArray<Held>; readonly others: ReadonlyArray<Held>; readonly net: Cents } => {
  const of = (all: ReadonlyArray<Account>): ReadonlyArray<Held> => all.map((account) => ({ account, amount: at.balances.get(account.id) ?? Money.zero }))
  const money = of(h.ledger.accounts.filter((a) => played.has(a.kind)))
  const others = of(h.ledger.accounts.filter((a) => !played.has(a.kind))).filter(({ account, amount }) => amount !== 0 || (now.balances.get(account.id) ?? 0) !== 0)
  return { money, others, net: Money.sum([...money, ...others].map((x) => x.amount)) }
}

// ── The bars ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** "Sep 2031 · 44 to Jan 2049 · 61": the dates, with your age beside each. An end has the age you are the day after it, as where a bar's end is dragged to does. */
export const barWhen = ({ from, of, to }: PlanBar, plan: RetirementPlan, today: Day): string => {
  const at = (day: Day) => `${Days.monthYear(day)} · ${ageOn(plan.birth, day)}`
  if (of.kind === "homeSale") return `${Days.mediumDate(from)} · ${ageOn(plan.birth, from)}`
  if (to === undefined) return from <= today ? "for life" : `from ${at(from)}`
  const until = `to ${Days.monthYear(to)} · ${endAgeOf(plan, to)}`
  return from <= today ? until : `${Days.monthYear(from)} ${until}`
}
export const barAmount = ({ monthly, of, to }: PlanBar): string =>
  of.kind === "homeSale" ? `${whole(monthly)} in today's dollars` : `${whole(monthly)} a month${to === undefined ? ", for life" : ""}`
export const barNote = ({ note, of }: PlanBar): string | undefined => {
  switch (of.kind) {
    case "cpp": return `0.6% less for each month before 65, 0.7% more for each month after.${note === undefined ? "" : ` ${note}`}`
    case "oas": return "0.6% more for each month after 65, and 10% more from 75."
    case "pension": return "Change the amount in Assumptions, further down."
    case "partners": return "Set in Assumptions, further down."
    case "homeSale": return `${note === undefined ? "" : `${note}. `}The rest is under Selling your home.`
    case "rent": return "Set under Selling your home."
    case "item": case "mortgage": return note
  }
}

/** The birthday at an age, or today when that's passed. */
export const dayAt = (plan: RetirementPlan, age: number, today: Day): Day => Days.latest(birthday(plan.birth, age), today)
