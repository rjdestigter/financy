import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { budgetFor } from "../src/application/budget/budget.ts"
import type { FitCheck } from "../src/application/budget/fits.ts"
import { budgetGlance } from "../src/application/budget/glance.ts"
import { closeMonth, type CloseChoice } from "../src/application/budget/planning.ts"
import { closeNote, closeWords, effectWords, fitWords, monthHeadline, ownPlan, paydayHeadline, plannedWords, potWords, sumOf } from "../src/application/budget/words.ts"
import { pace, type Pace, type Pot } from "../src/contexts/budgeting/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type Cents, type Moment, Money } from "../src/shared-kernel/index.ts"
import { $, account, d } from "./support/build.ts"
import { paid, smallHome } from "./support/budget.ts"

const today = d("2026-12-09"), november = d("2026-11-01")
const fresh = { now: 0 as Moment, id: () => "DDDDDDDD-0000-4000-8000-000000000001" }
const { chequing, groceries, h } = smallHome(), b = budgetFor(h, today)(today)

describe("the headline", () => {
  const said = (status: Pace["status"]) => monthHeadline(h, b, { status, expected: Money.zero, daysLeft: 22, daysGone: 9, perWeek: $(75) } as Pace, today).line.text
  it("UA-59: one sentence for how the month is going", () => {
    expect([
      said({ kind: "onPace" }), said({ kind: "slow" }), said({ kind: "fast", mostly: "Takeout" }), said({ kind: "ahead" }), said({ kind: "nothingToSpend" })
    ]).toEqual([
      "On pace. About $75 a week gets you to Dec 31 on plan.", "Under pace so far. About $75 a week gets you to Dec 31 on plan.",
      "A bit ahead of pace, mostly in Takeout. About $75 a week gets you to Dec 31 on plan.", "Planned from your schedule and your budget. Nothing's spent yet.",
      "Bills and what's set aside take everything coming in this month, so there's nothing left for day to day."
    ])
  })
  it("a month that's done, one that's closed, and what came later", () => {
    const nov = budgetFor(h, today)(november), told = (house: Household) => {
      const month = budgetFor(house, today)(november), head = monthHeadline(house, month, pace(month, today), today)
      return [head.title, head.aside, head.line.text, ...head.after.map((l) => l.text), head.toDecide]
    }
    const left = Money.formatMoney(nov.left, { decimals: false })
    expect(told(h)).toEqual(["Yours to spend in November", "left over", `November finished ${left} under plan.`, `Decide where the ${left} goes.`])
    const { command } = Result.getOrThrow(closeMonth(h, nov, { name: "December's day to day", to: { kind: "room" } }, fresh)), closed = Result.getOrThrow(change(h, command))
    expect(told(closed)).toEqual(["Yours to spend in November", "left over", `November finished ${left} under plan.`, "Closed: it went to December's day to day.", undefined])
    // UA-69: a purchase that's in the bank's file only later.
    const later = { ...closed, ledger: { ...closed.ledger, entries: [...closed.ledger.entries, paid(chequing, -35, "2026-11-20", groceries)] } }
    expect(told(later)[4]).toBe("Since you closed it: $35 more spent, carried into December.")
    // With December closed as well, it went on to January.
    const both = Result.getOrThrow(change(later, Result.getOrThrow(closeMonth(later, budgetFor(later, today)(d("2026-12-01")), { name: "January's day to day", to: { kind: "room" } }, fresh)).command))
    expect(told(both)[4]).toBe("Since you closed it: $35 more spent, carried into January.")
    expect(ownPlan(later, budgetFor(later, today)(november))).toEqual({ plan: ownPlan(h, nov).plan, left: nov.left })
  })
  it("until payday", () => {
    const until = { pay: { day: d("2026-12-11"), amount: $(1180), name: "Pay" }, toSpend: $(96), days: 4, perDay: $(24), goingOut: [], toSavings: $(800) }
    expect(paydayHeadline(until as unknown as Parameters<typeof paydayHeadline>[0], today)).toEqual({
      title: "Yours to spend until payday, Fri Dec 11", amount: $(96), aside: "for 4 days",
      lines: ["About $24 a day. The $800 to savings goes out before then and is already counted.", "Your $1,180 pay lands on Fri Dec 11. December's plan picks up from there."]
    })
  })
})

describe("closing a month", () => {
  it("asks what to decide", () => {
    expect([$(140), $(-60)].map((left) => closeWords({ ...b, month: november, left }).text)).toEqual([
      "November is done: you finished $140 under plan. Decide where it goes.", "November is done: it went $60 over plan. Decide what covers it."
    ])
  })
  it("says what each choice comes to", () => {
    const pot = (short: number): CloseChoice => ({ name: "Car insurance", before: $(600), after: $(740), to: { kind: "pot", category: groceries.id }, short: { amount: $(short), due: d("2027-03-14") } }) as unknown as CloseChoice
    expect([closeNote(pot(240), $(140), "December"), closeNote(pot(140), $(140), "December")]).toEqual([
      "$600 → $740. $140 of the $240 it's short for March.", "$600 → $740. Covers the $140 it was short for March."
    ])
  })
})

describe("whether the plan fits", () => {
  const main = account("Everyday Chequing", 2000, "2026-12-09"), check = (fit: FitCheck["fit"], more: Partial<FitCheck> = {}) =>
    fitWords({ account: main, fit, floor: $(500), hasAlert: true, low: { day: d("2026-12-28"), balance: $(410) }, ...more }, b, d("2026-12-31"), today)
  it("says each case, and what would help", () => {
    expect(check({ kind: "fits" } as FitCheck["fit"], { low: { day: d("2026-12-28"), balance: $(812) } }).text)
      .toBe("Your plan fits: Everyday Chequing's lowest point this month is $812 on Mon Dec 28, above your $500 alert.")
    expect(check({ kind: "tooMuch", by: $(90) } as FitCheck["fit"])).toMatchObject({
      text: "Your plan is $90 too much for Everyday Chequing: it would drop to $410 on Mon Dec 28, under your $500 alert.", does: { name: "Plan $90 less for December" }
    })
    expect(check({ kind: "atPace" } as FitCheck["fit"]).text).toBe("At the pace you're spending, Everyday Chequing would drop to $410 on Mon Dec 28, under your $500 alert.")
    expect(check({ kind: "notFromSpending" } as FitCheck["fit"])).toMatchObject({ does: { name: "See why in Cash flow" } })
    expect(check({ kind: "notPlannedYet" } as FitCheck["fit"])).toMatchObject({ does: { name: "Open Scheduled" } })
    expect(check({ kind: "atPace" } as FitCheck["fit"], { hasAlert: false, floor: Money.zero }).text).toMatch(/, below zero\.$/)
  })
  it("a plan's effect is a warning only under the alert", () => {
    const effect = (after: Cents) => effectWords({ ...main, lowBalanceAlert: $(500) }, { by: d("2026-12-31"), before: { day: d("2026-12-28"), balance: $(812) }, after: { day: d("2026-12-28"), balance: after }, ends: { before: $(900), after: $(850) } })
    expect([effect($(762)), effect($(410)).isWarning]).toEqual([{ text: "Everyday Chequing's lowest point by Dec 31: $812 → $762, Dec 28", isWarning: false }, true])
    expect(effect($(812)).text).toBe("Everyday Chequing on Dec 31: $900 → $850. Its lowest point stays $812, Dec 28.")
  })
})

describe("figures and rows", () => {
  it("the sum adds up to what's yours to spend", () => {
    const [comes, fixed, aside, yours] = sumOf(b, today).map((p) => p.value)
    expect(comes! - fixed! - aside! + b.carried).toBe(yours)
  })
  it("what's planned, and what isn't yet", () => {
    expect([plannedWords($(1020), $(1165)), plannedWords($(1195), $(1165)), plannedWords($(0), $(500))].map((s) => [s.text, s.isWarning])).toEqual([
      ["$1,020 planned · $145 not planned yet", false], ["$1,195 planned · $30 more than you have", true], ["$0 planned", false]
    ])
  })
  it("UA-61: what each pot says", () => {
    const pot = (p: Partial<Pot>) => potWords({ balance: $(0), monthly: $(0), spentThisMonth: $(0), ...p } as Pot, $(0)), due = (short: number) => ({ day: d("2027-03-14"), short: $(short), needed: $(80) }) as Pot["due"]
    expect([pot({}), pot({ monthly: $(100) }), pot({ balance: $(-60) }), pot({ due: due(0) }), pot({ due: due(240) })]).toEqual([
      { text: "Nothing set aside yet", isWarning: false }, { text: "$100 a month", isWarning: false }, { text: "$60 more spent than set aside", isWarning: true },
      { text: "Due Mar 14 · on track", isWarning: false }, { text: "Due Mar 14 · $240 short. $80 a month would cover it.", isWarning: true }
    ])
  })
  it("Overview has each group once, and what's left is the month's", () => {
    const glance = budgetGlance(h, today), names = glance.rows.map((r) => r.name)
    expect([glance.left, new Set(names).size]).toEqual([b.left, names.length])
  })
})
