import { Result } from "effect"
import {
  type BudgetMonth, type BudgetNode, closing, coverAmount, hasSameTotals, isClosed, monthKey, monthOf, monthsBetween, movedInto, nextMonth, plannedIn, planOf, type PlanRow, planRows, sectionName, type SetBy, takesCovering, topsOf
} from "../../../contexts/budgeting/index.ts"
import { budgetFacts, change, type Household, type HouseholdCommand } from "../../../contexts/household/index.ts"
import { categoryCalled } from "../../../contexts/ledger/index.ts"
import { type CategoryId, type Cents, type Day, Days, Money } from "../../../shared-kernel/index.ts"
import { budgetFor } from "../../budget/budget.ts"
import { upToWords } from "../../budget/words.ts"
import { behindIn } from "../../budget/not-in-yet.ts"
import { type CloseChoice, closeChoices, closeMonth, cover, estimateStillSpent, planFor, potsOf, showUnder } from "../../budget/planning.ts"
import { NotDealt, refuse, together } from "../../dealing.ts"
import { flag, type Given, money, month, needed, oneOf, text } from "../arguments.ts"
import { categoryNamed } from "../finding.ts"
import { answers, type Asked, did, mayRead, tool } from "../tool.ts"
import { formatMoney, listed, pathOf } from "../words.ts"

/* A budget planned, covered and closed by an assistant, as the Budget screen does it. */

const { monthYear, wholeMonthYear } = Days
type Found<T> = Result.Result<T, NotDealt>

const changed = (h: Household, command: HouseholdCommand): Found<Household> => Result.mapError(change(h, command), ({ message }) => new NotDealt({ message }))

/** The last month that's planned for: the forecast covers all of it, so what the Budget shows then can be told. */
const farthestMonths = 239
const withinReach = (of: Day, today: Day): Found<Day> => monthsBetween(monthOf(today), of) <= farthestMonths ? Result.succeed(of)
  : refuse(`\`month\` is past how far the forecast reaches: ${monthYear(nextMonth(monthOf(today), farthestMonths))} is the last.`)

const comesFrom: Readonly<Record<SetBy, string>> = { bills: "its bills", mortgage: "the mortgage's payments", pay: "what comes off the pay" }

// ── A category's plan ───────────────────────────────────────────────────────────────────────────────────────────────

const planning = {
  category: needed(text("e.g. \"Groceries\" or \"Food › Groceries\".")), amount: money("Dollars a month, zero or more."),
  month: month("yyyy-mm the plan starts (or is for, with onlyThisMonth). This month when left out."),
  onlyThisMonth: flag("true: the plan is for `month` alone. Default false: from `month` on."),
  showUnder: oneOf(["dayToDay", "setAside", "fixed", "auto"], "Where the Budget shows it: dayToDay, setAside (saved for a little each month), fixed (Bills and fixed), or auto (where Financy puts it).")
}

/** A category that someone plans: not income, nor one that something else plans. */
const planned = (h: Household, name: string): Found<CategoryId> => Result.gen(function*() {
  const { categories } = h.ledger, isKnown = categoryCalled(categories)(name) !== undefined
  if (!isKnown && categoryCalled(categories, { orArchived: true })(name) !== undefined) return yield* refuse(`${name} is archived, so it has no plan. The user can bring it back in Settings › Categories.`)
  const id = yield* categoryNamed(h, "category", name), path = pathOf(h, id), by = budgetFacts(h).setBy.get(id)
  return topsOf(categories).isIncome(id) ? yield* refuse(`${path} is an income category. The Budget plans spending only.`)
    : by !== undefined ? yield* refuse(`${path}'s plan comes from ${comesFrom[by]}, not a budget the user set, so it can't be changed here.`) : id
})

/** What the Budget shows for a plan, when that isn't the amount it was set to, and what the forecast spends until the plans add up. */
const shownWords = (asked: Asked, after: Household, category: CategoryId, given: { readonly amount: Cents; readonly month: Day; readonly only: boolean }) => {
  const { today } = asked, { amount, month: of, only } = given, reads = mayRead(asked), b = budgetFor(after, today)(of), node: BudgetNode | undefined = b.nodes.find((n) => n.category.id === category)
  const own = plannedIn(after.budget, category, of), shown = node?.planned ?? own, later = Object.keys(planOf(after.budget, category).only ?? {}).filter((k) => k > monthKey(of)).toSorted()
  const why = movedInto(after.budget, { kind: "plan", category }, of) !== 0 && shown === own ? "covering overspending moved money into or out of it" : "its scheduled payments come to more"
  const estimate = of === monthOf(today) && node?.section === "dayToDay" ? estimateStillSpent(after, b, { amount: node.planned, category, onlyThisMonth: only }, today) : undefined
  return {
    differs: shown !== amount,
    words: [
      only ? "The months around it keep their plans." : "The months before keep the plans they had.",
      ...(only || later.length === 0 ? [] : [`${later.length === 1 ? "One later month keeps its" : `${later.length} later months keep their`} own plan (${later.slice(0, 6).join(", ")}).`]),
      ...(shown === amount ? [] : [`The Budget shows ${reads ? formatMoney(shown) : "a different amount"} for ${monthYear(of)}: ${why}${reads ? "" : "; get_budget shows it"}.`]),
      ...(estimate === undefined ? [] : [`Cash flow still spends the ${reads ? `${formatMoney(estimate)}-a-month ` : ""}spending estimate until the plans add up to it.`])
    ]
  }
}

const plan = (given: Given<typeof planning>, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, { amount, onlyThisMonth: only = false, showUnder: where } = given
  const id = yield* planned(h, given.category), path = pathOf(h, id), name = h.ledger.categories.find((c) => c.id === id)!.name, of = given.month ?? monthOf(today)
  if (amount !== undefined && amount < 0) return yield* refuse("`amount` should be zero or more.")
  if (amount === undefined && where === undefined) return yield* refuse("It needs an `amount`, a `showUnder`, or both.")
  // A month that's given is checked even when only `showUnder` is.
  if (amount !== undefined || given.month !== undefined) {
    if (of < monthOf(today)) return yield* refuse(`${monthYear(of)} is over: a past month keeps the plan it had.`)
    if (isClosed(h.budget, of)) return yield* refuse(`${monthYear(of)} is closed on the Budget.`)
    yield* withinReach(of, today)
  }
  const section = where === "auto" ? undefined : where, isPlaced = where !== undefined && planOf(h.budget, id).placement !== section
  const place = where === undefined ? [] : [(yield* showUnder(h, id, section)).command], placed = place.length === 0 ? h : yield* changed(h, together(place))
  const said = [...(where === undefined ? [] : [section === undefined ? (isPlaced ? `${path} is back where Financy puts it on the Budget.` : `${path} is already where Financy puts it.`)
    : isPlaced ? `Moved ${path} to ${sectionName(section)} on the Budget.` : `${path} is already under ${sectionName(section)}.`])]
  const banner = isPlaced ? [section === undefined ? `put ${name} back where Financy puts it` : `moved ${name} to ${sectionName(section)}`] : []
  if (amount === undefined) return yield* isPlaced ? did(together(place), said.join(" "), `${banner.join("")}.`) : answers(`${said.join(" ")} Nothing changed.`)

  // A plan can keep a category day to day. A place asked for in the same call stands.
  const both = together([(yield* planFor(h, { category: id, amount, month: of, onlyThisMonth: only }, today, fresh)).command, ...place])
  const after = yield* changed(h, both), scope = only ? `for ${monthYear(of)} only` : `a month from ${monthYear(of)} on`
  // What covering made up for alone is a change too. The same plan again only makes up for it afresh.
  if (JSON.stringify(after.budget.plans) === JSON.stringify(placed.budget.plans) && hasSameTotals(after.budget, h.budget)) {
    const already = [...said, `${path}'s plan ${scope} is already set that way.`].join(" ")
    return yield* isPlaced ? did(together(place), already, `${banner.join("")}.`) : answers(`${already} Nothing changed.`)
  }
  const { differs, words } = shownWords(asked, after, id, { amount, month: of, only })
  return yield* did(both, [...said, `Planned ${formatMoney(amount)} for ${path} ${scope}.`, ...words].join(" "), `${[...banner,
    differs ? `changed ${name}'s plan ${only ? "for" : "from"} ${monthYear(of)}` : `planned ${formatMoney(amount)}${only ? "" : " a month"} for ${name} ${only ? "for" : "from"} ${monthYear(of)}`].join(" and ")}.`)
})

// ── Covering ────────────────────────────────────────────────────────────────────────────────────────────────────────

const covering = {
  category: needed(text("The category that's over, a name or path from get_finance_context.")),
  from: needed(text("Another category's name or path, or \"nextMonth\" for this category's plan next month."), "It needs `from`: another category, or \"nextMonth\"."),
  amount: money("Dollars to move, more than zero. Leave out to cover what it's over by (or what the source has left)."), month: month("yyyy-mm. This month when left out.")
}

/** The day-to-day plan a category is part of: its own, or the one above it that it shares. */
const rowNamed = (h: Household, b: BudgetMonth, field: string, name: string): Found<PlanRow> => Result.gen(function*() {
  const id = yield* categoryNamed(h, field, name), row = planRows(b).find((r) => r.categories.includes(id)), path = pathOf(h, id)
  return !row ? yield* refuse(`${path} isn't a day-to-day plan on the Budget in ${monthYear(b.month)}, so it isn't covered or covered from.`)
    : takesCovering(row) ? row
    : yield* refuse(row.node.setBy !== undefined ? `${path}'s plan comes from ${comesFrom[row.node.setBy]}, so covering wouldn't change it.` : `${path} isn't planned on the Budget in ${monthYear(b.month)}: set_budget_plan gives it a plan.`)
})

const coverIt = (given: Given<typeof covering>, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, of = yield* withinReach(given.month ?? monthOf(today), today)
  if (of < monthOf(today)) return yield* refuse(`${monthYear(of)} is over, so its overspending is dealt with when it's closed.`)
  if (isClosed(h.budget, of)) return yield* refuse(`${monthYear(of)} is closed on the Budget.`)
  const b = budgetFor(h, today)(of), row = yield* rowNamed(h, b, "category", given.category), { name } = row.node.category, over = Money.negate(row.left), next = monthYear(nextMonth(of))
  if (over <= 0) return yield* refuse(`${name} isn't over its plan in ${monthYear(of)}.`)
  const source = given.from.toLowerCase() === "nextmonth" ? "nextMonth" : yield* rowNamed(h, b, "from", given.from)
  if (source !== "nextMonth") {
    if (source.node.category.id === row.node.category.id) return yield* refuse(`${name} can't be covered from itself.`)
    if (source.left <= 0) return yield* refuse(`${source.node.category.name} has nothing left in ${monthYear(of)} to cover with.`)
  }
  const from = source === "nextMonth" ? `${name}'s plan in ${next}` : source.node.category.name, most = coverAmount(row, source), amount = given.amount ?? most, reads = mayRead(asked)
  if (amount <= 0) return yield* refuse("`amount` should be more than zero.")
  if (amount > most) return yield* refuse(`That's ${amount > over ? `more than ${name} is over by` : `more than ${from} has left`}${reads ? ` (${formatMoney(most)} at most)` : ""}.`)
  const { command } = yield* cover(h, b, row, { from: source === "nextMonth" ? source : source.node.category.id, name: from, left: undefined, amount }, fresh)
  return yield* did(command, [
    `Covered ${given.amount !== undefined || reads ? `${formatMoney(amount)} of` : amount === over ? "all of" : `as much as ${from} had left of`} ${name}'s overspending in ${monthYear(of)} from ${from}. The money moved; nothing was made up.`,
    ...(source === "nextMonth" ? [`${name} plans that much less in ${next}.`] : []), ...(amount < over ? [`${name} is still over${reads ? ` by ${formatMoney(Money.subtract(over, amount))}` : ""}.`] : [])
  ].join(" "), `covered ${formatMoney(amount)} of ${name} from ${from}.`)
})

// ── Closing a month ─────────────────────────────────────────────────────────────────────────────────────────────────

const closingIt = {
  month: month("yyyy-mm. Leave out for last month."), to: text("nextMonth, or a choice's name as the answer without `to` lists it, e.g. a pot's name or \"Cushion\".")
}

/** What an assistant calls each choice. Pots that share a name go by their paths. */
const namesOf = (h: Household, choices: ReadonlyArray<CloseChoice>) => {
  const lower = (c: CloseChoice): string => c.name.toLowerCase(), pots = choices.filter((c) => c.to.kind === "pot"), path = (c: CloseChoice): string => (c.to.kind === "room" ? c.name : pathOf(h, c.to.category))
  const shown = (c: CloseChoice): string => c.to.kind === "room" ? `nextMonth (${c.name})` : c.to.kind === "pot" && pots.filter((o) => lower(o) === lower(c)).length > 1 ? path(c) : c.name
  return {
    all: choices.map(shown).join("; "),
    /** What doesn't change its name comes first, so no pot takes its place. Then a pot's whole path, so one at the top goes by its own name. */
    called: (name: string): ReadonlyArray<CloseChoice> => {
      const said = name.toLowerCase(), fixed = choices.find((c) => (c.to.kind === "room" ? ["nextmonth", "next month", lower(c)] : c.to.kind === "plan" ? ["cushion", lower(c)] : []).includes(said))
      const exact = pots.filter((c) => path(c).toLowerCase() === said)
      return fixed ? [fixed] : exact.length > 0 ? exact : pots.filter((c) => lower(c) === said)
    },
    path
  }
}

const close = ({ month: sent, to }: Given<typeof closingIt>, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, of = sent ?? nextMonth(monthOf(today), -1), name = wholeMonthYear(of), reads = mayRead(asked)
  if (of >= monthOf(today)) return yield* refuse(`${name} isn't over yet; a month can be closed once it's finished.`)
  const was = closing(h.budget, of)
  if (was) return yield* refuse(`${name} is already closed (${was.destination}). The user can undo a close from the app's banner while it's up.`)
  const b = budgetFor(h, today)(of), { left } = b, isOver = left < 0, size = formatMoney(Money.cents(Math.abs(left)))
  if (left === 0) return yield* refuse(`${name} finished on plan: there's nothing to move.`)
  const behind = behindIn(h, of, today), { all, called, path } = namesOf(h, closeChoices(h, of, left, today))
  if (to === undefined) return yield* refuse(`${name} finished${reads ? ` ${size}` : ""} ${isOver ? "over" : "under"} plan. Say where it goes with \`to\`: ${all}.${behind.length === 0 ? "" : ` But it isn't all in yet: ${reads ? upToWords(behind, today) : "some statements stop before its end"}. Tell the user, and close it only if they still want to.`}`)
  const found = called(to), [pick] = found
  if (!pick) {
    const isPot = isOver && potsOf(h, today, today).some((p) => p.category.name.toLowerCase() === to.toLowerCase())
    return yield* refuse(`${isPot ? "A pot can't cover overspending." : `“${to}” isn't one of the choices.`} The choices: ${all}.`)
  }
  if (found.length > 1) return yield* refuse(`${found.length} pots are called “${to}”. Give its path: ${listed(found.map(path), "or")}.`)
  const { command } = yield* closeMonth(h, b, pick, fresh)
  return yield* did(command, `Closed ${name}: ${isOver ? `${pick.name} covers ${reads ? `the ${size}` : "what"} it went over plan` : `${reads ? `the ${size} left` : "what was left"} under plan went to ${pick.name}`}. It now ends on plan.`,
    `closed ${Days.monthName(of)}: ${isOver ? `${pick.name} covers ${size}` : `${size} went to ${pick.name}`}.`)
})

export const planningTheBudget = {
  set_budget_plan: tool("Sets a spending category's plan on the app's Budget screen, as its plan editor does: an amount a month from `month` on (the months before keep theirs), or with `onlyThisMonth` for that month alone. `showUnder` moves the category to another part of the Budget. Give `amount`, `showUnder`, or both. `category` is a name or path from get_finance_context. Refused for income categories, categories planned by pay, the mortgage or bills, and months that are closed or already past.", planning, plan),
  cover_overspending: tool("Covers a day-to-day category that's gone over its plan this month, as the Budget's \"Cover it\" does: the money moves from another category's plan with room left this month, or from the same category's plan next month (`from`: \"nextMonth\"). Nothing is made up. By default it covers what the category is over by, or what the other category has left if that's less. Refused when the category isn't over, the source has nothing left, the plan comes from bills, pay or the mortgage, or the month is over or closed.", covering, coverIt),
  close_budget_month: tool("Closes a finished month on the Budget, like its Close button: what was left under plan goes to a set-aside pot, next month's Cushion or next month's day-to-day money; overspending is covered from the Cushion or the day-to-day money. The app works out the amount. \"Next month\" is the first month after it that isn't closed. Without `to`, nothing changes and the answer lists the choices.", closingIt, close)
}
