import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { choicesFor, dontSkip, isEarly, markAsDone, moveThisOne, recordWhatsDue, skipThisOne } from "../src/application/dealing.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { balanceAt, type Forecast, type ForecastItem } from "../src/contexts/forecast/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type Account, balanceOn, isBalanced, register, unsound } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { Days, type Moment } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, income, ledger, monthly, on, row, settling, transfer, twiceMonthly } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

let made = 0
const fresh = (now = 900_000_000) => ({ now: now as Moment, id: () => `FFFFFFFF-0000-4000-8000-${String(++made).padStart(12, "0")}` })
const home = (accounts: ReadonlyArray<Account>, items: ReadonlyArray<ScheduledItem>, entries: Parameters<typeof ledger>[1] = []): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return { ...h, ledger: { ...ledger(accounts, entries), categories: h.ledger.categories }, scheduling: { items }, payroll: { ...h.payroll, others: [] }, budget: { plans: [] } }
}
const ahead = (h: Household, today: string, months = 3) => householdForecast(h, d(today), { through: Days.addMonths(d(today), months) })
const find = (h: Household, today: string, name: string, day?: string): ForecastItem =>
  ahead(h, today).items.find((i) => i.name === name && (day === undefined || i.day === d(day)))!
const after = (h: Household, dealt: ReturnType<typeof dontSkip>): Household => Result.getOrThrow(change(h, Result.getOrThrow(dealt).command))
const why = (dealt: ReturnType<typeof dontSkip>) => (Result.isFailure(dealt) ? dealt.failure.message : undefined)
const days = (f: Forecast, name: string) => f.items.filter((i) => i.name === name).map((i) => Days.toIso(i.day))
const chequing = (dollars = 3000, asOf = "2026-12-06") => account("Chequing", dollars, asOf)

describe("it went through", () => {
  it("is early only before its day: not on it, and not once it's late", () => {
    const chq = chequing(), h = home([chq], [bill("It", 90, on("2026-12-15"), chq)])
    expect(["2026-12-14", "2026-12-15", "2026-12-16"].map((today) => isEarly(find(h, today, "It"), d(today)))).toEqual([true, false, false])
  })
  const kinds: ReadonlyArray<readonly [name: string, verb: string, build: (a: Account, b: Account, loan: Account) => ScheduledItem]> = [
    ["a bill", "paid", (a) => bill("It", 90, on("2026-12-15"), a)],
    ["money in", "received", (a) => income("It", 90, on("2026-12-15"), a)],
    ["a transfer", "done", (a, b) => transfer("It", 90, on("2026-12-15"), a, b)],
    ["a loan payment", "paid", (a, _, loan) => transfer("It", 90, on("2026-12-15"), a, loan)]
  ]
  it.each(kinds)("FC-68: %s marked on its day, for its amount, changes no later balance", (_, verb, build) => {
    const accounts = [chequing(), account("Savings", 100, "2026-12-06", { kind: "savings" }), account("Car", -500, "2026-12-06", { kind: "loan" })] as const
    const h = home(accounts, [build(...accounts)]), today = "2026-12-15"
    const it = find(h, today, "It")
    expect(choicesFor(h, it, d(today)).mark).toBe(verb)
    const marked = after(h, markAsDone(h, it, d(today), fresh()))
    expect(ahead(marked, today).items).toEqual([])
    for (const a of accounts) expect(ahead(marked, today).daily.get(a.id)).toEqual(ahead(h, today).daily.get(a.id))
    expect(unsound(marked.ledger)).toBeUndefined()
    expect(marked.ledger.entries.every((e) => e.kind !== "recorded" || isBalanced(e.postings))).toBe(true)
    expect(Result.getOrThrow(read(writeHousehold(marked))).household).toEqual(marked)
  })
  it("a withdrawal with tax kept back is one entry that says so", () => {
    const fund = account("RRSP", 50_000, "2026-12-06", { kind: "investment", registration: "rrsp" }), a = chequing()
    const h = home([fund, a], [transfer("Out", 10_000, on("2026-12-15"), fund, a)]), today = "2026-12-15"
    const marked = after(h, markAsDone(h, find(h, today, "Out"), d(today), fresh()))
    expect([fund, a].map((x) => balanceOn(marked.ledger, x.id, d(today)))).toEqual([$(40_000), $(11_000)])
    expect(ahead(marked, today).items).toEqual([])
    const held = $(10_000) - $(8000)
    expect(register(marked.ledger).map((r) => [r.amount, r.parts.map((p) => p.amount)])).toEqual([[-$(10_000), [-$(8000), -held]], [$(8000), [$(8000)]]])
    const less = after(h, markAsDone(h, find(h, today, "Out"), d(today), fresh(), { amount: $(4500) }))
    expect([fund, a].map((x) => balanceOn(less.ledger, x.id, d(today)))).toEqual([$(45_000), $(7500)])
  })
  it("a changed amount is taxed for what it is, also when the planned one was too small for any", () => {
    const fund = account("RRSP", 50_000, "2026-12-06", { kind: "investment", registration: "rrsp" }), a = chequing()
    const h = home([fund, a], [transfer("Out", 0.01, on("2026-12-15"), fund, a)]), today = "2026-12-15"
    const marked = after(h, markAsDone(h, find(h, today, "Out"), d(today), fresh(), { amount: $(4500) }))
    expect([fund, a].map((x) => balanceOn(marked.ledger, x.id, d(today)))).toEqual([$(45_000), $(7500)])
  })
  it("a mortgage payment says what it was made of", () => {
    const h = demo(), today = "2026-12-07"
    const payment = householdForecast(h, d(today)).items.find((i) => i.source.kind === "mortgagePayment")!
    const marked = after(h, markAsDone(h, payment, d(today), fresh()))
    const entry = marked.ledger.entries.at(-1)!
    if (entry.kind !== "recorded" || entry.postings[0]?.to !== "account") throw new Error("no entry")
    expect(entry.postings[0].parts?.map((p) => [p.line?.name, -p.amount])).toEqual([
      ["Interest", payment.split!.interest], ["Principal", payment.split!.principal], ["Property tax", payment.split!.tax]
    ])
    const left = householdForecast(marked, d(today)).items.filter((i) => i.source.kind === "mortgagePayment")
    expect(left[0]!.nominal).toBeGreaterThan(payment.nominal)
  })
  it("one paid from an RRSP says the tax the bank kept too", () => {
    const h = demo(), today = "2026-12-07", from = h.mortgage!.payFromAccountID
    const taxed: Household = { ...h, ledger: { ...h.ledger, accounts: h.ledger.accounts.map((a) =>
      (a.id === from ? { ...a, kind: "investment", registration: "rrsp" } : a)) } }
    const payment = householdForecast(taxed, d(today)).items.find((i) => i.source.kind === "mortgagePayment")!
    const entry = after(taxed, markAsDone(taxed, payment, d(today), fresh())).ledger.entries.at(-1)!
    if (entry.kind !== "recorded" || entry.postings[0]?.to !== "account") throw new Error("no entry")
    expect(entry.postings).toHaveLength(3)
    const made = entry.postings[0].parts
    expect(register({ ...taxed.ledger, entries: [entry] }).map((r) => r.parts)).toEqual([made, [{ amount: entry.postings[1]!.amount }]])
    expect(entry.postings[0].parts?.at(-1)?.amount).toBe(-entry.postings[2]!.amount)
  })
  it("a card's payment is a plain transfer, dated today, and what's owed goes down by it", () => {
    const a = chequing(5000), card = account("Visa", -200, "2026-12-06", { kind: "creditCard", paidFrom: a.id, cardHabit: { kind: "payAsYouGo", lagDays: 2 } })
    const h = home([a, card], []), today = "2026-12-07"
    const marked = after(h, markAsDone(h, find(h, today, "Visa payment"), d(today), fresh()))
    expect([a, card].map((x) => balanceOn(marked.ledger, x.id, d(today)))).toEqual([$(4800), $(0)])
    expect(ahead(marked, today).items).toEqual([])
  })
  it("a late one is dated the day it was expected, unless said otherwise; the future and nothing are refused", () => {
    const a = chequing(), h = home([a], [bill("Internet", 90, monthly(12, { shift: "before" }), a)]), today = "2026-12-14"
    const late = find(h, today, "Internet", today)
    const dayOf = (x: Household) => x.ledger.entries.at(-1)!.day
    expect(dayOf(after(h, markAsDone(h, late, d(today), fresh())))).toBe(d("2026-12-11"))
    const other = after(h, markAsDone(h, late, d(today), fresh(), { day: d("2026-12-13"), amount: $(95.5) }))
    expect([dayOf(other), balanceAt(ahead(other, today), a.id, d(today))]).toEqual([d("2026-12-13"), $(2904.5)])
    expect(why(markAsDone(h, late, d(today), fresh(), { day: d("2026-12-15") }))).toContain("in the future")
    expect(why(markAsDone(h, late, d(today), fresh(), { amount: $(0) }))).toContain("more than zero")
    // Dealt with elsewhere while it was still on the screen.
    expect(why(markAsDone(other, late, d(today), fresh()))).toContain("isn't expected any more")
  })
  it("DM-49, DM-50: two payments on one date are marked, skipped and put back one at a time", () => {
    const a = chequing(5000, "2027-04-01"), h = home([a], [bill("Babysitter", 160, twiceMonthly(30, "last"), a)]), today = "2027-04-30"
    const marked = after(h, markAsDone(h, find(h, today, "Babysitter"), d(today), fresh()))
    expect(ahead(marked, today, 0).items).toHaveLength(1)
    expect(ahead(marked, today).daily).toEqual(ahead(h, today).daily)
    const skip = (x: Household) => after(x, skipThisOne(x, find(x, today, "Babysitter", today), d(today)))
    const both = skip(skip(h))
    expect(ahead(both, today, 0).skipped).toHaveLength(2)
    const id = h.scheduling.items[0]!.id
    expect(Result.isFailure(change(both, { domain: "scheduling", command: { kind: "skipPayment", item: id, nominal: d(today) } }))).toBe(true)
    const back = after(both, dontSkip(ahead(both, today, 0).skipped[0]!))
    expect([ahead(back, today, 0).items.length, ahead(back, today, 0).skipped.length]).toEqual([1, 1])
  })
})

describe("not this one", () => {
  it("FC-67: skipped and put back, everything is what it was", () => {
    const a = chequing(), h = home([a], [bill("Gym", 60, monthly(15), a)]), today = "2026-12-07"
    const skipped = after(h, skipThisOne(h, find(h, today, "Gym"), d(today)))
    expect(balanceAt(ahead(skipped, today), a.id, d("2026-12-31"))).toBe($(3000))
    expect(after(skipped, dontSkip(ahead(skipped, today).skipped[0]!))).toEqual(h)
  })
  it("a date it isn't due on can't be skipped", () => {
    const a = chequing(), rent = bill("Rent", 1500, monthly(15), a)
    const skipOn = (day: string) => change(home([a], [rent]), { domain: "scheduling", command: { kind: "skipPayment", item: rent.id, nominal: d(day) } })
    expect([Result.isSuccess(skipOn("2026-12-15")), Result.isSuccess(skipOn("2026-12-16"))]).toEqual([true, false])
  })
  it("a late one can't be skipped, and neither can what the app works out", () => {
    const h = demo(), today = d("2026-12-07")
    for (const i of householdForecast(h, today).items.filter((x) => x.source.kind !== "scheduled" || x.isLate)) {
      expect(choicesFor(h, i, today).canSkip).toBe(false)
    }
    const growth = householdForecast(h, today).items.find((i) => i.source.kind === "growth")!
    expect(choicesFor(h, growth, today)).toEqual({ canSkip: false })
  })
})

describe("on another day", () => {
  const today = d("2026-12-07")
  const setup = () => {
    const a = chequing()
    return { a, h: home([a], [bill("Hydro", 120, monthly(15), a)]) }
  }
  it("FC-59, FC-62: only that payment moves, and it says when that's another month's budget", () => {
    const { h } = setup(), hydro = find(h, "2026-12-07", "Hydro")
    const moved = moveThisOne(h, hydro, d("2026-12-18"), today)
    expect(Result.getOrThrow(moved).says).toBe("Moved Hydro to Dec 18, 2026, from Dec 15, 2026.")
    expect(days(ahead(after(h, moved), "2026-12-07"), "Hydro")).toEqual(["2026-12-18", "2027-01-15", "2027-02-15"])
    expect(Result.getOrThrow(moveThisOne(h, hydro, d("2027-01-02"), today)).says)
      .toBe("Moved Hydro to Jan 2, 2027, from Dec 15, 2026. It now counts in January's budget.")
    const there = after(h, moved)
    const back = moveThisOne(there, find(there, "2026-12-07", "Hydro"), d("2026-12-15"), today)
    expect(Result.getOrThrow(back).says).toBe("Put Hydro back on Dec 15, 2026.")
    expect(after(there, back)).toEqual(h)
    expect(why(moveThisOne(h, hydro, hydro.day, today))).toBe("Hydro is on that day already.")
    // Skipping a moved payment drops the move.
    const skipped = after(there, skipThisOne(there, find(there, "2026-12-07", "Hydro"), today))
    expect(skipped.scheduling.items[0]!.moved).toBeUndefined()
  })
  it("FC-60: a late one moved to a day ahead isn't late any more", () => {
    const { h } = setup(), day = d("2026-12-17")
    const moved = after(h, moveThisOne(h, find(h, "2026-12-17", "Hydro", "2026-12-17"), d("2026-12-20"), day))
    expect(find(moved, "2026-12-17", "Hydro")).toMatchObject({ day: d("2026-12-20"), isLate: false })
  })
  it("FC-64: every refusal says why, and changes nothing", () => {
    const { a, h } = setup(), hydro = h.scheduling.items[0]!
    const move = (x: Household, nominal: string, to: string, id = hydro.id) => {
      const r = change(x, { domain: "scheduling", command: { kind: "movePayment", item: id, nominal: d(nominal), to: d(to), today } })
      return Result.isFailure(r) ? r.failure.message : "moved"
    }
    expect(move(h, "2026-12-15", "2026-12-06")).toBe("A payment can't be moved to a day that's already gone.")
    expect(move(h, "2027-01-15", "2026-12-15")).toBe("It has to stay after the payment before it, on Dec 15, 2026.")
    expect(move(h, "2026-12-15", "2027-01-15")).toBe("It has to stay before the next payment, on Jan 15, 2027.")
    expect(move(h, "2026-12-14", "2026-12-16")).toBe("There's no payment of it due that day.")
    const skipped = after(h, skipThisOne(h, find(h, "2026-12-07", "Hydro"), today))
    expect(move(skipped, "2026-12-15", "2026-12-16")).toBe("That payment is skipped. Put it back first.")
    const paid = home([a], [hydro], [row(a, -120, "2026-12-07", settling(hydro, "2026-12-15"))])
    expect(move(paid, "2026-12-15", "2026-12-16")).toBe("That payment is already recorded.")
    const estimate = bill("Fun", 50, monthly(15), a, { isEstimate: true }), twice = bill("Sitter", 50, twiceMonthly(30, "last"), a)
    const more = home([a], [estimate, twice])
    expect(move(more, "2026-12-15", "2026-12-16", estimate.id)).toContain("Only a bill, payment or set transfer can be moved")
    expect(move(more, "2027-04-30", "2027-04-29", twice.id)).toBe("That date has two payments of it, so neither can be moved.")
    expect(choicesFor(more, find(more, "2026-12-07", "Fun"), today).move).toBeUndefined()
  })
  it("FC-66: a statement's payment goes anywhere from its close to its due date, and a charge's after its charge", () => {
    const a = chequing(5000)
    const card = (habit: NonNullable<Account["cardHabit"]>) => account("Visa", -200, "2026-12-06", { kind: "creditCard", paidFrom: a.id, cardHabit: habit })
    const statement = home([a, card({ kind: "statementInFull", statementDay: 20, dueDay: 11 })], [])
    const pay = find(statement, "2026-12-07", "Visa payment")
    expect(why(moveThisOne(statement, pay, d("2026-12-12"), today))).toBe("The statement is due Dec 11, 2026: paying it later would be late.")
    const moved = after(statement, moveThisOne(statement, pay, d("2026-12-09"), today))
    expect(days(ahead(moved, "2026-12-07"), "Visa payment")[0]).toBe("2026-12-09")
    expect(after(moved, moveThisOne(moved, find(moved, "2026-12-07", "Visa payment"), d("2026-12-11"), today))).toEqual(statement)

    const visa = card({ kind: "payAsYouGo", lagDays: 2 }), go = home([a, visa], [bill("Hydro", 120, on("2026-12-15"), visa)])
    const cover = find(go, "2026-12-07", "Visa payment", "2026-12-17")
    expect(why(moveThisOne(go, cover, d("2026-12-14"), today))).toBe("It can't be paid before the charge it covers, on Dec 15, 2026.")
    expect(Result.getOrThrow(moveThisOne(go, cover, d("2027-01-04"), today)).says).toBe("Moved Visa payment to Jan 4, 2027, from Dec 17, 2026.")
    // Two alike on one day: the one that was picked moves.
    const alike = home([a, visa], [1, 2].map(() => bill("Fare", 40, on("2026-12-15"), visa)))
    const [, second] = ahead(alike, "2026-12-07").items.filter((i) => i.slot?.key.kind === "charge")
    const command = Result.getOrThrow(moveThisOne(alike, second!, d("2026-12-18"), today)).command
    expect(command).toMatchObject({ command: { payment: second!.slot!.key } })
    // Weekly charges: the next payment is much nearer than a month.
    const weekly = home([a, visa], ["2026-12-10", "2026-12-17", "2026-12-24"].map((x) => bill("Lunch", 80, on(x), visa)))
    const lunch = weekly.scheduling.items[0]!
    const often = { ...weekly, scheduling: { items: [{ ...lunch, schedule: { ...lunch.schedule, start: d("2026-12-10"), recurrence: { kind: "weekly" as const, weeks: 1, anchor: d("2026-12-10") } } }] } }
    const first = find(often, "2026-12-07", "Visa payment", "2026-12-14")
    for (const to of ["2026-12-21", "2026-12-30", "2027-01-12"]) {
      expect(why(moveThisOne(often, first, d(to), today))).toBe("It has to stay before the next payment, on Dec 21, 2026.")
    }
    const then = after(go, moveThisOne(go, cover, d("2026-12-18"), today))
    expect([days(ahead(then, "2026-12-07"), "Hydro"), days(ahead(then, "2026-12-07"), "Visa payment")]).toEqual([["2026-12-15"], ["2026-12-09", "2026-12-18"]])
  })
})

describe("a moved card payment that was made", () => {
  it("stays made when a later one is moved", () => {
    const a = chequing(5000, "2026-12-09")
    const visa = account("Visa", -200, "2026-12-01", {
      kind: "creditCard", paidFrom: a.id, cardHabit: { kind: "statementInFull", statementDay: 20, dueDay: 11 },
      movedPayments: [{ kind: "statement", closing: d("2026-11-20"), to: d("2026-12-09") }]
    })
    const h = home([a, visa], [bill("Fun", 90, on("2026-12-14"), visa)]), today = d("2026-12-10")
    const [next, ...none] = ahead(h, "2026-12-10").items.filter((i) => i.source.kind === "cardPayment")
    expect([next!.nominal, none]).toEqual([d("2027-01-11"), []])
    const moved = after(h, moveThisOne(h, next!, d("2027-01-08"), today))
    expect(days(ahead(moved, "2026-12-10"), "Visa payment")).toEqual(["2027-01-08"])
  })
})

describe("by itself", () => {
  const setup = (last?: string) => {
    const a = chequing(5000, "2026-12-01")
    const rent = bill("Rent", 1500, monthly(3), a, { recordsItselfFrom: d("2026-11-10") })
    const h = home([a], [rent])
    return { a, h: { ...h, scheduling: { ...h.scheduling, ...(last ? { recordedThrough: d(last) } : {}) } } }
  }
  const open = (h: Household, today: string): Household => {
    const due = recordWhatsDue(h, d(today), fresh())
    return due ? Result.getOrThrow(change(h, due.command)) : h
  }
  const recorded = (h: Household) => h.ledger.entries.flatMap((e) => (e.kind === "recorded" ? [[Days.toIso(e.day), e.payee, e.memo]] : []))

  it("FC-69: opened any day up to 20 days later, one payment is recorded, on its own day", () => {
    for (let late = 0; late <= 20; late++) {
      const { a, h } = setup("2026-12-02"), today = Days.toIso(Days.addDays(d("2026-12-03"), late))
      const now = open(h, today)
      expect(recorded(now)).toEqual([["2026-12-03", "Rent", "Recorded automatically"]])
      expect(balanceAt(ahead(now, today), a.id, d(today))).toBe($(3500))
      expect(recordWhatsDue(now, d(today), fresh())).toBeUndefined()
    }
  })
  it("FC-70: a clock put right doesn't have it recorded again", () => {
    const { h } = setup("2026-12-02")
    const wrong = open(h, "2027-01-20"), right = open(wrong, "2026-12-05")
    expect([recorded(right).length, right.scheduling.recordedThrough]).toEqual([2, d("2027-01-20")])
  })
  it("FC-71: one that's gone again isn't recorded a second time; it's late instead", () => {
    const { h } = setup("2026-12-02"), now = open(h, "2026-12-03")
    const deleted = { ...now, ledger: h.ledger }
    expect(recordWhatsDue(deleted, d("2026-12-04"), fresh())?.recorded).toBe(0)
    expect(find(deleted, "2026-12-04", "Rent")).toMatchObject({ isLate: true })
  })
  it("not from before it was turned on, nor what's skipped, matched or in the balance", () => {
    const { a, h } = setup("2026-12-02"), [rent] = h.scheduling.items
    const with_ = (more: Partial<ScheduledItem>) => ({ ...h, scheduling: { ...h.scheduling, items: [{ ...rent!, ...more }] } })
    expect(recorded(open(with_({ recordsItselfFrom: d("2026-12-04") }), "2026-12-05"))).toEqual([])
    expect(recorded(open(with_({ skipped: [d("2026-12-03")] }), "2026-12-05"))).toEqual([])
    expect(recorded(open(with_({ isActive: false }), "2026-12-05"))).toEqual([])
    // What was due while it was paused isn't gone back for when it's on again.
    const looked = open(with_({ isActive: false }), "2027-01-20").scheduling.recordedThrough
    expect(looked).toBe(d("2027-01-20"))
    const known = { ...a, known: { ...a.known, day: d("2026-12-04") } }
    const later = home([known], [rent!])
    expect(recorded(open({ ...later, scheduling: { ...later.scheduling, recordedThrough: d("2026-12-02") } }, "2026-12-05"))).toEqual([])
  })
  it("the mortgage's payment too, when the item that stands for it is set to", () => {
    const h = demo(), regular = h.mortgage!.paymentRuleID
    const from = h.ledger.accounts.find((a) => a.id === h.mortgage!.payFromAccountID)!, to = h.ledger.accounts.find((a) => a.id === h.mortgage!.accountID)!
    const items = [
      ...h.scheduling.items.map(({ recordsItselfFrom: _, ...i }) => i),
      { ...transfer("Mortgage", 2148.6, monthly(20), from, to, { recordsItselfFrom: d("2026-12-01") }), id: regular }
    ]
    const due = householdForecast(h, d("2026-12-07")).items.find((i) => i.source.kind === "mortgagePayment")!
    const set: Household = { ...h, scheduling: { ...h.scheduling, items, recordedThrough: d("2026-12-07") } }
    const later = Days.addDays(due.day, 12), now = open(set, Days.toIso(later))
    const paid = now.ledger.entries.filter((e) => e.kind === "recorded" && e.postings.some((p) => p.to === "account" && p.settles?.item === regular && p.settles.nominal === due.nominal))
    expect(paid).toMatchObject([{ day: due.day, memo: "Recorded automatically" }])
    expect(recordWhatsDue(now, later, fresh())).toBeUndefined()
    // Paused, it says nothing, also when something else is recorded.
    const other = bill("Gym", 45, monthly(1), from, { recordsItselfFrom: d("2026-12-01") })
    const paused: Household = { ...set, scheduling: { ...set.scheduling, items: [...items.map((i) => (i.id === regular ? { ...i, isActive: false } : i)), other] } }
    expect(recordWhatsDue(paused, due.day, fresh())?.says).toBe("Recorded automatically: Gym −$45.00.")
  })
  it("an extra payment on its plan's days, whenever the app is opened", () => {
    const h = demo(), m = h.mortgage!, accounts = h.ledger.accounts
    const from = accounts.find((a) => a.id === m.payFromAccountID)!, to = accounts.find((a) => a.id === m.accountID)!
    const stands = transfer("Extra", 500, monthly(5), from, to, { recordsItselfFrom: d("2026-12-01") })
    const plan = { id: stands.id, name: "Extra", amount: { kind: "fixed" as const, amount: $(500) }, schedule: monthly(18), enabled: true, matchText: [] }
    const set: Household = { ...h, mortgage: { ...m, extras: [plan] }, scheduling: { items: [stands], recordedThrough: d("2026-12-07") } }
    const extras = (today: string) => recorded(open(set, today)).filter(([, , memo]) => memo === "Recorded automatically")
    expect(extras("2026-12-18")).toHaveLength(1)
    expect(extras("2027-01-10")).toEqual(extras("2026-12-18"))
  })
  it("says what it did, the first three by name", () => {
    const a = chequing(5000, "2026-12-01")
    const h = home([a], [["Rent", 1500], ["Gym", 45], ["Internet", 90], ["Phone", 60], ["Water", 30]].map(([name, dollars]) =>
      bill(name as string, dollars as number, monthly(3), a, { recordsItselfFrom: d("2026-11-10") })))
    expect(recordWhatsDue(h, d("2026-12-03"), fresh())!.says).toMatch(/^Recorded automatically: (\w+ −\$[\d,.]+, ){2}\w+ −\$[\d,.]+ and 2 more\.$/)
  })
  it("a transfer's other side isn't counted again where the balance is from a later day", () => {
    const a = chequing(5000, "2026-12-01"), savings = account("Savings", 700, "2026-12-05", { kind: "savings" })
    const h = home([a, savings], [transfer("Save", 200, monthly(3), a, savings, { recordsItselfFrom: d("2026-11-10") })])
    const now = open({ ...h, scheduling: { ...h.scheduling, recordedThrough: d("2026-12-02") } }, "2026-12-06")
    expect([a, savings].map((x) => balanceOn(now.ledger, x.id, d("2026-12-06")))).toEqual([$(4800), $(700)])
  })
})
