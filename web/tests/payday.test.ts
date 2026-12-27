import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { budgetFor } from "../src/application/budget/budget.ts"
import { type CheckIn, checkIn, checkInAsks, checkInLines, isMoveUndone, moveExtra, saysLeft, whyExtra } from "../src/application/budget/check-in.ts"
import { untilPayday } from "../src/application/budget/payday.ts"
import { safeToSpend } from "../src/application/budget/safe-to-spend.ts"
import { freshness } from "../src/application/freshness.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { extraAfterPay } from "../src/contexts/budgeting/index.ts"
import { balanceAt } from "../src/contexts/forecast/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import type { Account, Entry } from "../src/contexts/ledger/index.ts"
import { type AccountId, type Cents, type Day, Days, type EntryId, type Moment } from "../src/shared-kernel/index.ts"
import { $, d, row } from "./support/build.ts"
import { smallHome } from "./support/budget.ts"
import { demo } from "./support/fixtures.ts"

// The made-up household was written on Mon Dec 7 2026. Its next pay is on Fri Dec 11.
const payday = d("2026-12-11"), after = (days: number): Day => Days.addDays(payday, days)
let next = 0
const fresh = { now: 0 as Moment, id: () => `00000000-0000-4000-5000-${String(++next).padStart(12, "0")}` }

const withAccount = (h: Household, id: AccountId, more: Partial<Account>): Household => ({ ...h, ledger: { ...h.ledger, accounts: h.ledger.accounts.map((a) => (a.id === id ? { ...a, ...more } : a)) } })
const withBalance = (h: Household, account: AccountId, day: Day, amount: Cents): Household =>
  Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "setKnownBalance", account, today: day, known: { day, amount }, adjustment: fresh.id() as EntryId } }))
const withEntries = (h: Household, ...more: ReadonlyArray<Entry>): Household => ({ ...h, ledger: { ...h.ledger, entries: [...h.ledger.entries, ...more] } })
const found = (h: Household, today: Day, handled?: Day): CheckIn => {
  const c = checkIn(h, today, handled)
  if (!c) throw new Error(`There's no check-in on ${Days.toIso(today)}.`)
  return c
}
const planned = (h: Household, c: CheckIn, to = c.choices[0]!): Household => Result.getOrThrow(change(h, Result.getOrThrow(moveExtra(h, c, to, fresh)).command))
const balances = (h: Household, account: AccountId, today: Day) => householdForecast(h, today).daily.get(account)!.slice(0, h.preferences.lookAheadDays + 1)
const lowest = (h: Household, account: AccountId, today: Day): number => Math.min(...balances(h, account, today))
const payItem = (h: Household) => h.scheduling.items.find((i) => i.name === found(h, payday).pays[0]!.name && i.flow.kind === "income")!
/** The balance at the end of a day, set to what's forecast for it. */
const balanceSet = (h: Household, id: AccountId, day: Day): Household => withBalance(h, id, day, balanceAt(householdForecast(h, day), id, day)!)

describe("the payday check-in", () => {
  it("BU-82: what an account can spare above its alert, and moving it keeps every day above", () => {
    const h = demo(), c = found(h, payday), id = c.account.id
    expect([c.payday, c.pays.length, c.pays[0]!.isRecorded, c.keep, c.nextPay?.day, c.extra]).toEqual([payday, 1, false, 50_000, d("2026-12-15"), 36_000])
    expect(c.extra).toBe(Math.trunc(Math.min(lowest(h, id, payday) - c.keep, c.pays[0]!.amount) / 1_000) * 1_000)
    expect(c.choices[0]!.kind).toBe("savings")
    expect(c.choices.every((a) => a.registration === undefined && (a.kind === "savings" || a.kind === "investment"))).toBe(true)
    const moved = planned(h, c), to = c.choices[0]!.id
    expect(balances(moved, id, payday)).toEqual(balances(h, id, payday).map((b) => b - c.extra))
    expect(lowest(moved, id, payday)).toBeGreaterThanOrEqual(c.keep)
    expect(balances(moved, to, payday)[0]! - balances(h, to, payday)[0]!).toBe(c.extra)
    expect(checkIn(moved, payday)).toBeUndefined()
  })

  it("BU-85: the move is known as undone also when something was recorded by itself since", () => {
    const h = demo(), c = found(h, payday), { command, planned: item } = Result.getOrThrow(moveExtra(h, c, c.choices[0]!, fresh)), moved = Result.getOrThrow(change(h, command))
    const since = (x: Household): Household => ({ ...x, preferences: { ...x.preferences, importFromDownloads: true } })
    expect([isMoveUndone(item, since(moved), since(h)), isMoveUndone(item, since(moved), moved), isMoveUndone(item, h, h)]).toEqual([true, false, false])
  })

  it("BU-83: what the money would have earned stays too", () => {
    const h = demo(), { id } = found(h, payday).account, alert = $((lowest(h, id, payday) - 36_000) / 100)
    const earns = withAccount(h, id, { rates: { expected: 0.04 }, lowBalanceAlert: alert }), c = found(earns, payday)
    expect(c.extra).toBe(35_000)
    expect(found(withAccount(h, id, { rates: { expected: 0, optimistic: 0.04 }, lowBalanceAlert: alert }), payday).extra).toBe(35_000)
    expect(lowest(planned(earns, c), id, payday)).toBeGreaterThanOrEqual(alert)
  })

  it("BU-83: the lowest day isn't the only one that has a say: a later one has more interest given up", () => {
    const spare = (balances: ReadonlyArray<number>) => extraAfterPay({ balances: balances as ReadonlyArray<Cents>, keep: $(500), landed: $(1000), rate: 0.05 })
    const low = 100_050, later = Array.from({ length: 60 }, () => low + 10)
    expect([spare([200_000, low]), spare([200_000, low, ...later])]).toEqual([50_000, 49_000])
  })

  it("a bill before the next pay counts, also when it's further off than is looked ahead", () => {
    const near = (h: Household): Household => ({ ...h, preferences: { ...h.preferences, lookAheadDays: 1 } }), h = near(demo()), c = found(h, payday), due = Days.addDays(c.nextPay!.day, -1)
    expect(due - payday).toBeGreaterThan(h.preferences.lookAheadDays)
    const billed = planned(h, { ...c, today: due, extra: $(2_000) }, c.choices[0]!)
    const before = Math.min(...householdForecast(billed, payday).daily.get(c.account.id)!.slice(0, c.nextPay!.day - payday + 1)), x = found(billed, payday)
    expect(x.extra).toBe(Math.trunc(Math.min(before - c.keep, c.pays[0]!.amount) / 1_000) * 1_000)
    expect(x.extra).toBeLessThan(c.extra)
  })

  it("BU-83: today's own interest is given up too", () => {
    expect([100_000, 100_006, 100_007].map((b) => extraAfterPay({ balances: [b as Cents], keep: $(500), landed: $(600), rate: 0.05 }))).toEqual([49_000, 49_000, 50_000])
  })

  it("what's planned for a registered account is going to savings, not out", () => {
    const h = demo(), { choices, ...c } = found(h, payday), to = h.ledger.accounts.find((a) => a.registration !== undefined && (a.kind === "savings" || a.kind === "investment"))!
    const x = found(planned(h, { ...c, choices, extra: $(50) }, to), payday)
    expect([choices.includes(to), x.toSavings - c.toSavings, x.goingOut]).toEqual([false, $(50), c.goingOut])
  })

  it("BU-84: a balance set before the pay is imported changes nothing, and the pay counts once when it's recorded", () => {
    const h = demo(), c = found(h, payday), { id } = c.account
    for (const [day, extra] of [[payday, 36_000], [after(1), 93_000]] as const) {
      const s = found(balanceSet(h, id, day), day)
      expect([s.payday, s.pays, s.extra, found(h, day).extra]).toEqual([payday, [{ ...c.pays[0]!, landed: payday }], extra, extra])
    }
    const pay = row(c.account, c.pays[0]!.amount / 100, "2026-12-11", { item: payItem(h).id, nominal: payday })
    expect(found(withEntries(balanceSet(h, id, payday), pay), payday).pays.map((p) => p.isRecorded)).toEqual([true])
    // One that was skipped didn't come, and a balance from before payday hasn't got it.
    const skipped = Result.getOrThrow(change(h, { domain: "scheduling", command: { kind: "skipPayment", item: payItem(h).id, nominal: payday } }))
    expect(checkIn(balanceSet(skipped, id, payday), payday)?.payday).not.toBe(payday)
    expect(checkIn(balanceSet(h, id, payday), after(-1))?.payday).not.toBe(payday)
  })

  it("BU-85: once for each payday, however late its pay is, and never an earlier one again", () => {
    const h = demo()
    expect(found(h, after(1)).payday).toBe(payday)
    for (const day of [0, 1, 3]) expect(checkIn(h, after(day), payday)).toBeUndefined()
    expect(checkIn(h, after(-1), d("2026-11-30"))).toBeUndefined()
    expect(checkIn(h, after(4), payday)?.payday ?? after(1)).toBeGreaterThan(payday)
    let last = -Infinity
    for (let i = 0; i < 60; i++) {
      const day = Days.addDays(d("2026-12-07"), i), c = checkIn(h, day)
      if (!c) continue
      expect(c.payday).toBeGreaterThanOrEqual(Math.max(last, day - 6))
      last = c.payday
    }
    expect(last).toBeGreaterThan(payday)
  })

  it("isn't there with nowhere for the money to go, or too little of it", () => {
    const h = demo(), { account } = found(h, payday), { accounts } = h.ledger
    const none = { ...h, ledger: { ...h.ledger, accounts: accounts.map((a) => (a.kind === "savings" || a.kind === "investment" ? { ...a, registration: "tfsa" as const } : a)) } }
    expect(checkIn(none, payday)).toBeUndefined()
    expect(checkIn(withAccount(h, account.id, { lowBalanceAlert: $(2_000) }), payday)).toBeUndefined()
  })

  it("says it all in words", () => {
    const h = demo(), c = found(h, payday), pay = `$${Math.round(c.pays[0]!.amount / 100).toLocaleString("en-CA")}`, name = c.pays[0]!.name, lines = checkInLines(c)
    expect(lines[0]).toBe(`In: about ${pay} from ${name}. It isn't in your transactions yet.`)
    expect(lines[1]).toMatch(/^Out before your next pay on Tue Dec 15: \$/)
    expect([checkInAsks(c), whyExtra(c), saysLeft(c)]).toEqual([
      "$360 is extra. Where should it go?", `That's what ${c.account.name} won't need for bills or everyday spending, on top of the $500 you keep there.`, `The $360 stays in ${c.account.name}.`
    ])
    expect(Result.getOrThrow(moveExtra(h, c, c.choices[0]!, fresh)).says).toBe(`Planned: $360 to ${c.choices[0]!.name} today. Make the same transfer at your bank.`)
    const bills = [{ name: "Rent", amount: $(1100) }, { name: "Hydro", amount: $(130) }, { name: "Phone", amount: $(50) }, { name: "Gym", amount: $(30) }]
    const out = (n: number) => checkInLines({ ...c, goingOut: bills.slice(0, n), toSavings: $(300), forSpending: $(533) })
    expect(out(4).slice(1)).toEqual(["Out before your next pay on Tue Dec 15: $1,310. Rent $1,100, Hydro $130 and 2 more.", "Going to savings: $300.", "For day-to-day spending: $533."])
    expect(out(2)[1]).toBe("Out before your next pay on Tue Dec 15: $1,230. Rent $1,100 and Hydro $130.")
    expect(out(0)[1]).toBe("Nothing is due before your next pay on Tue Dec 15.")
    const bonus = { name: "Made-up bonus", amount: $(200), isRecorded: true, landed: payday }
    expect(checkInLines({ ...c, pays: [bonus, c.pays[0]!] })[0]).toBe(`In: $200 from Made-up bonus and about ${pay} from ${name}. The pay from ${name} isn't in your transactions yet.`)
  })

  it("goes by the pay's scheduled day when it lands early, and moves money the day after a balance that has today", () => {
    const h = demo(), c = found(h, payday), item = payItem(h).id
    const early = withEntries(h, row(c.account, 1_180, "2026-12-10", { item, nominal: payday })), e = found(early, after(1))
    expect([e.payday, checkInLines(e)[0]]).toEqual([payday, `In: $1,180 from ${c.pays[0]!.name}, on Thu Dec 10.`])
    expect(checkIn(early, after(1), payday)).toBeUndefined()
    expect(checkInLines(found(withEntries(h, row(c.account, 1_180, "2026-12-11", { item, nominal: payday })), after(1)))[0]).toBe(`In: $1,180 from ${c.pays[0]!.name}, yesterday.`)
    const set = withBalance(withEntries(h, row(c.account, c.pays[0]!.amount / 100, "2026-12-11", { item, nominal: payday })), c.account.id, payday, $(5_000))
    const s = found(set, payday), to = s.choices[0]!
    expect(Result.getOrThrow(moveExtra(set, s, to, fresh)).says).toContain(`to ${to.name} on Sat Dec 12.`)
    expect(balances(set, c.account.id, payday)[1]! - balances(planned(set, s), c.account.id, payday)[1]!).toBe(s.extra)
  })
})

describe("safe to spend", () => {
  const now = (h: Household, today: Day) => safeToSpend(h, freshness(h, today, () => today), today)

  it("BU-80, UB-67: is the budget's figure on every day", () => {
    const { chequing, fun, h } = smallHome(), over = withEntries(h, { ...row(chequing, -4_000, "2026-12-01"), kind: "recorded" } as Entry)
    expect(fun.name).toBe("Fun")
    for (const home of [h, over]) for (let day = d("2026-11-25"); day <= d("2027-01-05"); day = Days.addDays(day, 1)) {
      const budget = untilPayday(home, day)?.toSpend ?? budgetFor(home, day)(day).left
      expect(now(home, day).amount).toBe(budget)
    }
  })

  it("BU-81, UB-68: says what the figure is for, and why when the month is over", () => {
    const { chequing, h } = smallHome(), today = d("2026-12-09"), s = now(h, today), u = untilPayday(h, today)!, $$ = (c: number) => `$${Math.round(c / 100).toLocaleString("en-CA")}`
    expect([s.title, s.heading, s.isOver]).toEqual([$$(u.toSpend), "Yours to spend until payday, Tue Dec 15", false])
    expect(s.spending.map((l) => l.text)).toEqual([`${$$(u.toSpend)} for 6 days, about ${$$(u.perDay)} a day`, "Next pay: $3,000 on Tue Dec 15"])
    expect(s.lowest?.text).toMatch(/^Lowest in Chequing: \$/)
    const late = now(h, d("2026-12-20"))
    expect([late.heading, late.spending[0]!.text, late.spending[1]!.text]).toEqual(["Yours to spend in December", `${$$(late.amount)} left. No pay before Thu Dec 31.`, "Next pay: $3,000 on Fri Jan 15"])

    const over = withEntries(h, row(chequing, -9_000, "2026-12-01")), by = $$(-budgetFor(over, today)(today).left), o = now(over, today)
    expect([o.isOver, o.title, o.spending[0]]).toEqual([true, "$0", { text: `$0 for 6 days. December is over by ${by}.`, isWarning: true, opens: "budget" }])
    const oLate = now(over, d("2026-12-20"))
    expect([oLate.title, oLate.spending[0]!.text]).toEqual([`${by} over`, `${by} over for December. No pay before Thu Dec 31.`])
    const noPay = now({ ...h, scheduling: { items: h.scheduling.items.filter((i) => i.flow.kind !== "income") } }, today)
    expect(noPay.spending[1]!.text).toBe("Next pay: none scheduled")
  })

  it("warns of a low balance, and counts what's to review", () => {
    const { chequing, h } = smallHome(), today = d("2026-12-09")
    const low = now(withAccount(h, chequing.id, { lowBalanceAlert: $(100_000) }), today)
    expect(low.lowest).toMatchObject({ isWarning: true, opens: "overview" })
    expect(now(withBalance(h, chequing.id, d("2026-12-20"), $(20)), d("2026-12-20")).lowest).toMatchObject({ text: "Chequing goes below $0 tomorrow", isWarning: true })
    expect(now(h, today).toReview).toBeUndefined()
    expect(now(demo(), d("2026-12-07")).statements.length).toBeGreaterThan(0)
  })
})
