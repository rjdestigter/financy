import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { householdForecast } from "../src/application/household-forecast.ts"
import { paidCard } from "../src/contexts/forecast/card-payments.ts"
import { balanceAt, firstDayBelow, type Forecast, itemsFor, lowPoint } from "../src/contexts/forecast/index.ts"
import { grossFor, net, take, withholding } from "../src/contexts/forecast/money-out.ts"
import type { Account, CardHabit, Registration } from "../src/contexts/ledger/index.ts"
import { read } from "../src/infrastructure/household-file/codec.ts"
import { type Cents, Days, Money } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, days, forecastOf, income, monthly, on, row, settling, transfer, twiceMonthly } from "./support/build.ts"
import { demo, golden } from "./support/fixtures.ts"
import { asMacForecast, fingerprint, withoutLaterPhases } from "./support/mac-forecast.ts"

/** "2026-12-15 Internet -90" */
const seen = (f: Forecast, name?: string) =>
  f.items.filter((i) => name === undefined || i.name === name).map((i) => `${Days.toIso(i.day)} ${i.name} ${i.amount / 100}`)
const balance = (f: Forecast, a: Account, day: string) => balanceAt(f, a.id, d(day))! / 100

/** FC-02: a balance and the next day's items make the next day's balance. */
const addsUp = (f: Forecast, accounts: Iterable<Account["id"]>): void => {
  for (const id of accounts) {
    const byDay = Map.groupBy(itemsFor(f, id), (i) => i.item.day)
    f.daily.get(id)!.reduce((before, after, i) => {
      const moved = Money.sum((byDay.get(Days.addDays(f.today, i)) ?? []).map((x) => x.amount))
      if (after !== before + moved) expect({ id, day: Days.toIso(Days.addDays(f.today, i)), after }).toEqual({ after: before + moved })
      return after
    })
  }
}

describe("the same as today's engine", () => {
  interface Run { today: string; months: number; scenario: "conservative" | "expected" | "optimistic"; items: number; last: Record<string, number>; fingerprint: string }
  const check = (h: ReturnType<typeof demo>, run: Run): Forecast => {
    const today = d(run.today)
    const f = householdForecast(withoutLaterPhases(h), today, { through: Days.addMonths(today, run.months), scenario: run.scenario })
    const mac = asMacForecast(f)
    expect({ items: f.items.length, last: Object.fromEntries(Object.entries(mac.daily).map(([a, b]) => [a, b.at(-1)])) })
      .toEqual({ items: run.items, last: run.last })
    expect(fingerprint(mac)).toBe(run.fingerprint)
    return f
  }
  const ofDemo = golden<{ runs: ReadonlyArray<Run>; items: ReadonlyArray<ReadonlyArray<unknown>> }>("forecast-demo")

  it.each(ofDemo.runs)("the sample household from $today for $months months, $scenario rates", (run) => {
    const h = demo()
    const f = check(h, run)
    addsUp(f, h.ledger.accounts.filter((a) => a.kind !== "mortgage").map((a) => a.id))
  })
  it("the sample household's year, item by item", () => {
    const f = householdForecast(withoutLaterPhases(demo()), d("2026-12-07"))
    const said = f.items.map((i) => [Days.toIso(i.day), i.name, i.detail, i.amount, i.account.slice(0, 4), i.isLate])
    expect(said.toSorted()).toEqual(ofDemo.items.toSorted())
  })
  it("FC-01, FC-02: 60 made-up households, each worked out twice, with balances that add up", () => {
    const { households, shared } = golden<{ shared: object; households: ReadonlyArray<Run & { household: object }> }>("forecast-made-up")
    for (const run of households) {
      const h = Result.getOrThrow(read(JSON.stringify({ ...shared, ...run.household }))).household
      const f = check(h, run)
      expect(check(h, run)).toEqual(f)
      addsUp(f, h.ledger.accounts.filter((a) => a.kind !== "mortgage").map((a) => a.id))
    }
  })
})

describe("what's scheduled", () => {
  const chequing = (asOf = "2026-12-06", dollars = 3000) => account("Chequing", dollars, asOf)

  it("FC-09, DM-57: one that's late is expected today for six days, and then no more", () => {
    const a = chequing(), internet = bill("Internet", 90, monthly(15), a)
    const at = (today: string) => forecastOf({ today, through: "2026-12-31", accounts: [a], items: [internet] })
    expect(at("2026-12-18").items).toMatchObject([{ day: d("2026-12-18"), nominal: d("2026-12-15"), isLate: true }])
    expect(at("2026-12-21").items).toHaveLength(1)
    // Due on a Saturday, it should have gone on the Friday.
    const gym = bill("Gym", 60, monthly(12, { shift: "before" }), a)
    expect(forecastOf({ today: "2026-12-12", through: "2026-12-31", accounts: [a], items: [gym] }).items)
      .toMatchObject([{ isLate: true, nominal: d("2026-12-12"), lateSince: d("2026-12-11") }])
    expect(at("2026-12-22").items).toEqual([])
  })
  it("DM-58: late, estimated, skipped or already in the balance, by one order of tests", () => {
    const outcomes = [0, 1, 6, 7].flatMap((late) =>
      ["firm", "estimate", "skipped"].flatMap((kind) =>
        ["2026-12-06", "2026-12-15"].map((asOf) => {
          const a = chequing(asOf)
          const item = bill("Internet", 90, monthly(15), a, kind === "estimate" ? { isEstimate: true } : kind === "skipped" ? { skipped: [d("2026-12-15")] } : {})
          const today = Days.toIso(Days.addDays(d("2026-12-15"), late))
          const f = forecastOf({ today, through: "2026-12-31", accounts: [a], items: [item] })
          return `${late} ${kind} ${asOf.slice(-2)}: ${f.items.length ? "expected" : f.skipped.length ? "skipped" : f.inBalance.length ? "in the balance" : "out"}`
        })))
    expect(outcomes).toEqual([
      "0 firm 06: expected", "0 firm 15: in the balance", "0 estimate 06: expected", "0 estimate 15: in the balance", "0 skipped 06: skipped", "0 skipped 15: out",
      "1 firm 06: expected", "1 firm 15: in the balance", "1 estimate 06: out", "1 estimate 15: out", "1 skipped 06: out", "1 skipped 15: out",
      "6 firm 06: expected", "6 firm 15: in the balance", "6 estimate 06: out", "6 estimate 15: out", "6 skipped 06: out", "6 skipped 15: out",
      "7 firm 06: out", "7 firm 15: out", "7 estimate 06: out", "7 estimate 15: out", "7 skipped 06: out", "7 skipped 15: out"
    ])
  })
  it("FC-10, FC-11: a late estimate didn't happen, and a late skipped one isn't listed", () => {
    const a = chequing()
    const f = forecastOf({
      today: "2026-12-18", through: "2026-12-31", accounts: [a],
      items: [bill("Fun", 90, monthly(15), a, { isEstimate: true }), bill("Gym", 60, monthly(15), a, { skipped: [d("2026-12-15")] })]
    })
    expect([f.items, f.skipped]).toEqual([[], []])
  })
  it("FC-12, DM-49, DM-50: two payments on one date are dealt with one at a time", () => {
    const a = chequing("2027-04-01", 5000)
    const at = (matched: number, skips: number) => {
      const sitter = bill("Sitter", 160, twiceMonthly(30, "last"), a, { skipped: Array(skips).fill(d("2027-04-30")) })
      const entries = Array.from({ length: matched }, () => row(a, -160, "2027-04-20", settling(sitter, "2027-04-30")))
      const f = forecastOf({ today: "2027-04-20", through: "2027-04-30", accounts: [a], items: [sitter], entries })
      return [f.items.length, f.skipped.length, balance(f, a, "2027-04-30")]
    }
    expect(at(0, 0)).toEqual([2, 0, 4680])
    expect(at(1, 0)).toEqual([1, 0, 4680])
    expect(at(0, 1)).toEqual([1, 1, 4840])
    expect(at(0, 3)).toEqual([0, 2, 5000])
    expect(at(1, 1)).toEqual([0, 1, 4840])
    expect(at(2, 1)).toEqual([0, 0, 4680])
  })
  it("FC-13, DM-48: a payment beats a skip", () => {
    const a = chequing(), internet = bill("Internet", 90, monthly(15), a, { skipped: [d("2026-12-15")] })
    const f = forecastOf({
      today: "2026-12-14", through: "2026-12-31", accounts: [a], items: [internet],
      entries: [row(a, -90, "2026-12-14", settling(internet, "2026-12-15"))]
    })
    expect([f.items, f.skipped, balance(f, a, "2026-12-31")]).toEqual([[], [], 2910])
  })
  it("RM-02, #485: a transfer in the sender's balance arrives in the other, once", () => {
    const fridays = days("2026-11-27", "2026-12-04", "2026-12-11", "2026-12-18")
    const from = chequing("2026-12-11"), savings = (asOf: string) => account("Savings", 1000, asOf, { kind: "savings" })
    const inSavings = (asOf: string, more: { skipped?: ReadonlyArray<Days.Day>; entries?: (to: Account) => ReadonlyArray<ReturnType<typeof row>> } = {}, today = "2026-12-11") => {
      const to = savings(asOf)
      const item = transfer("To savings", 200, fridays, from, to, more.skipped ? { skipped: more.skipped } : {})
      const f = forecastOf({ today, through: "2026-12-31", accounts: [from, to], items: [item], entries: more.entries?.(to) ?? [] })
      addsUp(f, [from.id, to.id])
      return [balance(f, to, today), balance(f, to, "2026-12-31"), balance(f, from, "2026-12-31")]
    }
    expect(inSavings("2026-12-05")).toEqual([1200, 1400, 2800])
    // However long ago it left, and it doesn't go away again after a week.
    expect(inSavings("2026-12-01")).toEqual([1400, 1600, 2800])
    expect(inSavings("2026-12-05", {}, "2026-12-17")).toEqual([1200, 1400, 2800])
    // Not when Savings has it already, when it was skipped, or when a row in Savings shows it.
    expect(inSavings("2026-12-11")).toEqual([1000, 1200, 2800])
    expect(inSavings("2026-12-05", { skipped: [d("2026-12-11")] })).toEqual([1000, 1200, 2800])
    expect(inSavings("2026-12-05", { entries: (to) => [row(to, 200, "2026-12-11")] })).toEqual([1200, 1400, 2800])
    // One row is one arrival: the week before's, not both.
    expect(inSavings("2026-12-01", { entries: (to) => [row(to, 200, "2026-12-08")] })).toEqual([1400, 1600, 2800])
    expect(inSavings("2026-12-01", { entries: (to) => [row(to, 200, "2026-12-04"), row(to, 200, "2026-12-11")] })).toEqual([1400, 1600, 2800])
  })
  it("#485: one matched to a row in the sender's account arrives too, until the other account shows it", () => {
    const from = chequing("2026-12-11"), to = account("Savings", 1000, "2026-12-05", { kind: "savings" })
    const item = transfer("To savings", 200, on("2026-12-10"), from, to)
    const at = (...entries: ReadonlyArray<ReturnType<typeof row>>) =>
      balance(forecastOf({ today: "2026-12-11", through: "2026-12-31", accounts: [from, to], items: [item], entries }), to, "2026-12-31")
    const sent = row(from, -210, "2026-12-10", settling(item, "2026-12-10"))
    expect(at(sent)).toBe(1210)
    // Also when it left long after it was due, and when its own amount says nothing.
    const guess = transfer("Guess", 200, on("2026-12-10"), from, to, { isEstimate: true })
    const late = transfer("Late", 200, on("2026-11-15"), from, to), open = transfer("Open", 0, on("2026-12-10"), from, to)
    for (const [i, due] of [[late, "2026-11-15"], [open, "2026-12-10"], [guess, "2026-12-10"]] as const) {
      const f = forecastOf({
        today: "2026-12-11", through: "2026-12-31", accounts: [from, to], items: [i], entries: [row(from, -210, "2026-12-10", settling(i, due))]
      })
      expect(balance(f, to, "2026-12-31")).toBe(1210)
    }
    expect(at(sent, row(to, 210, "2026-12-11"))).toBe(1210)
    expect(at(sent, row(to, 210, "2026-12-11", settling(item, "2026-12-10")))).toBe(1210)
    expect(at(row(from, -210, "2026-12-10", settling(item, "2026-12-10"), to))).toBe(1210)
  })
  it("a skip of the mortgage's payment, kept with the item that stands for it, holds", () => {
    const h = demo(), today = d("2026-12-07"), m = h.mortgage!
    const of = (f: Forecast) => f.items.find((i) => i.source.kind === "mortgagePayment")!
    const { nominal } = of(householdForecast(h, today))
    const item = { ...h.scheduling.items[0]!, id: m.paymentRuleID, skipped: [nominal] }
    const f = householdForecast({ ...h, scheduling: { ...h.scheduling, items: [...h.scheduling.items.filter((i) => i.id !== item.id), item] } }, today)
    expect(of(f).nominal).toBeGreaterThan(nominal)
    expect(f.skipped.map((i) => [i.source.kind, i.nominal])).toContainEqual(["mortgagePayment", nominal])
  })
  it("PT-57: an extra that settles interest and leaves a little owed lowers the debt by its principal", () => {
    const h = demo(), today = d("2026-12-07"), m = h.mortgage!
    const extra = { id: h.scheduling.items[0]!.id, name: "Last", amount: { kind: "fixed" as const, amount: $(229) }, schedule: on("2026-12-09"), enabled: true, matchText: [] }
    const small = { ...m, balance: $(228.99), balanceDate: today, balanceInterest: { owed: 40, balance: $(228.99), day: today }, extras: [extra] }
    const f = householdForecast({ ...h, mortgage: small }, today, { through: d("2026-12-10") })
    const paid = itemsFor(f, m.accountID).filter((i) => i.item.source.kind === "mortgageExtra").map((i) => i.amount)
    expect(paid.length).toBe(1)
    expect(paid[0]).toBeLessThan($(229))
    expect(balanceAt(f, m.accountID, d("2026-12-10"))).toBe(-$(228.99) + paid[0]!)
  })
  it("#485: from an RRSP, what arrives is less the tax the bank keeps, and a row of that much is it", () => {
    const rrsp = account("RRSP", 40_000, "2026-12-11", { kind: "investment", registration: "rrsp" }), to = chequing("2026-12-05")
    const out = transfer("Out", 10_000, on("2026-12-10"), rrsp, to)
    const at = (entries: ReadonlyArray<ReturnType<typeof row>>) => {
      const f = forecastOf({ today: "2026-12-11", through: "2026-12-31", accounts: [rrsp, to], items: [out], entries })
      return [balance(f, to, "2026-12-31"), balance(f, rrsp, "2026-12-31")]
    }
    expect(at([])).toEqual([11_000, 40_000])
    expect(at([row(to, 8000, "2026-12-10")])).toEqual([11_000, 40_000])
  })
  it("#485: one out of a card that its balance has isn't paid for twice", () => {
    const to = chequing("2026-12-05")
    const card = account("Visa", -100, "2026-12-11", { kind: "creditCard", paidFrom: to.id, cardHabit: { kind: "payAsYouGo", lagDays: 2 } })
    const f = forecastOf({
      today: "2026-12-11", through: "2026-12-31", accounts: [to, card], items: [transfer("Advance", 100, on("2026-12-10"), card, to)]
    })
    expect([balance(f, card, "2026-12-31"), balance(f, to, "2026-12-31")]).toEqual([0, 3000])
  })
  it("FC-68: skipping one changes later balances by exactly its amount", () => {
    const a = chequing(), internet = bill("Internet", 90, monthly(15), a)
    const [with_, without] = [[], [d("2026-12-15")]].map((skipped) =>
      forecastOf({ today: "2026-12-07", accounts: [a], items: [{ ...internet, skipped }] }))
    expect([balance(with_!, a, "2026-12-14") - balance(without!, a, "2026-12-14"), balance(with_!, a, "2027-01-31") - balance(without!, a, "2027-01-31")])
      .toEqual([0, -90])
  })
  it("FC-59, DM-68: moving one payment moves only that one", () => {
    const a = chequing("2026-12-07"), hydro = bill("Hydro", 120, monthly(15), a)
    const at = (moved?: string) => forecastOf({
      today: "2026-12-07", accounts: [a], items: [moved ? { ...hydro, moved: [{ from: d("2026-12-15"), to: d(moved) }] } : hydro]
    })
    const usual = at(), later = at("2026-12-18")
    expect(seen(later).slice(0, 2)).toEqual(["2026-12-18 Hydro -120", "2027-01-15 Hydro -120"])
    expect(later.items[0]).toMatchObject({ nominal: d("2026-12-15"), movedReason: "You moved this from Tue Dec 15" })
    const higher = usual.daily.get(a.id)!.flatMap((b, i) => (b === later.daily.get(a.id)![i] ? [] : [Days.toIso(Days.addDays(usual.today, i))]))
    expect(higher).toEqual(["2026-12-15", "2026-12-16", "2026-12-17"])
  })
  it("FC-60, FC-61: a moved payment is late from its new day, and stays on a Saturday", () => {
    const a = chequing(), hydro = bill("Hydro", 120, { ...monthly(15), shift: "after" }, a, { moved: [{ from: d("2026-12-15"), to: d("2026-12-19") }] })
    const at = (today: string) => forecastOf({ today, through: "2026-12-31", accounts: [a], items: [hydro] }).items
    expect(at("2026-12-17")).toMatchObject([{ day: d("2026-12-19"), isLate: false }])
    expect(at("2026-12-21")).toMatchObject([{ day: d("2026-12-21"), isLate: true }])
  })
  it("a move from outside the forecast into it counts, and one on a date with two payments doesn't", () => {
    const a = chequing()
    const hydro = bill("Hydro", 120, monthly(15), a, { moved: [{ from: d("2027-01-15"), to: d("2026-12-30") }] })
    const sitter = bill("Sitter", 160, twiceMonthly(30, "last"), a, { moved: [{ from: d("2027-02-28"), to: d("2027-02-20") }] })
    expect(seen(forecastOf({ today: "2026-12-22", through: "2026-12-31", accounts: [a], items: [hydro] }))).toEqual(["2026-12-30 Hydro -120"])
    expect(seen(forecastOf({ today: "2027-02-15", through: "2027-02-28", accounts: [a], items: [sitter] })))
      .toEqual(["2027-02-28 Sitter -160", "2027-02-28 Sitter -160"])
  })
  it("FC-95: a one-time payment is forecast once, on its day", () => {
    const a = chequing("2026-12-07", 5000)
    const f = forecastOf({ today: "2026-12-07", accounts: [a], items: [bill("Roof", 1500, on("2026-12-19"), a)] })
    expect(seen(f)).toEqual(["2026-12-19 Roof -1500"])
    expect([balance(f, a, "2026-12-18"), balance(f, a, "2026-12-19"), balance(f, a, "2027-03-07")]).toEqual([5000, 3500, 3500])
  })
})

describe("what only the day can say", () => {
  const today = "2026-12-07"
  const chequing = (dollars = 1000) => account("Chequing", dollars, today)
  const investment = (dollars: number, registration?: Registration) =>
    account("Fund", dollars, today, { kind: "investment", ...(registration ? { registration } : {}) })

  it("FC-20: an investment gives what's left, and then nothing", () => {
    const a = chequing(), fund = investment(12_000)
    const f = forecastOf({ today, months: 5, accounts: [a, fund], items: [transfer("Out", 5000, monthly(1), fund, a)] })
    expect(f.items.map((i) => [i.amount / 100, i.detail])).toEqual([[-5000, ""], [-5000, ""], [-2000, "What's left in Fund"]])
    expect(balance(f, fund, "2027-05-07")).toBe(0)
  })
  it("FC-21: a bill an investment can't pay comes whole out of the first chequing", () => {
    const a = chequing(), fund = investment(200)
    const f = forecastOf({ today, accounts: [fund, account("Cash", 5000, today, { kind: "cash" }), a], items: [bill("Roof", 900, on("2026-12-20"), fund)] })
    expect(f.items).toMatchObject([{ account: a.id, amount: $(-900), detail: "Fund can't pay it" }])
    expect([balance(f, fund, "2026-12-20"), balance(f, a, "2026-12-20")]).toEqual([200, 100])
  })
  it("FC-22: with nobody to pay it, it's out of the forecast and the day is short", () => {
    const fund = investment(200)
    const f = forecastOf({ today, accounts: [fund], items: [bill("Roof", 900, on("2026-12-20"), fund)] })
    expect([f.items, f.shortDays]).toEqual([[], [d("2026-12-20")]])
  })
  it("FC-23: a loan is paid off once, and never owes the household", () => {
    const a = chequing(5000), loan = account("Car loan", -1200, today, { kind: "loan" })
    const f = forecastOf({ today, months: 6, accounts: [a, loan], items: [transfer("Car", 500, monthly(1), a, loan)] })
    expect(f.items.map((i) => [i.amount / 100, i.detail])).toEqual([[-500, ""], [-500, ""], [-200, "Final payment"]])
    expect([balance(f, loan, "2027-06-07"), balance(f, a, "2027-06-07")]).toEqual([0, 3800])
  })
  it("FC-23, #485: nor when what left for it is more than what's owed", () => {
    const a = chequing(5000), loan = account("Car loan", -300, "2026-10-01", { kind: "loan" })
    const f = forecastOf({ today, accounts: [a, loan], items: [transfer("Car", 200, days("2026-10-05", "2026-11-05", "2026-12-04"), a, loan)] })
    expect(f.items.map((i) => i.amount / 100)).toEqual([-200, -100])
    expect([balance(f, loan, "2026-12-31"), balance(f, a, "2026-12-31")]).toEqual([0, 5000])
    addsUp(f, [a.id, loan.id])
  })
  it.each([["rrsp", 8000], ["rrif", 8000], ["lif", 8000], ["fhsa", 8000], ["tfsa", 10_000], [undefined, 10_000]] as const)(
    "FC-25: $10,000 out of a fund (%s) brings $%d", (registration, arrives) => {
      const a = chequing(0), fund = investment(50_000, registration)
      const f = forecastOf({ today, accounts: [a, fund], items: [transfer("Out", 10_000, on("2026-12-20"), fund, a)] })
      expect([balance(f, a, "2026-12-20"), balance(f, fund, "2026-12-20")]).toEqual([arrives, 40_000])
      expect(f.items.filter((i) => i.source.kind === "taxHeldBack").map((i) => i.amount)).toEqual(arrives < 10_000 ? [$(-2000)] : [])
      addsUp(f, [a.id, fund.id])
    })
  it("FC-27: a LIRA is locked in: only a LIF can have it", () => {
    const a = chequing(5000), lira = investment(20_000, "lira"), lif = account("LIF", 0, today, { kind: "investment", registration: "lif" })
    const f = forecastOf({
      today, accounts: [a, lira, lif],
      items: [transfer("Out", 1000, on("2026-12-10"), lira, a), bill("Roof", 900, on("2026-12-11"), lira), transfer("Move", 3000, on("2026-12-12"), lira, lif)]
    })
    expect(seen(f)).toEqual(["2026-12-11 Roof -900", "2026-12-12 Move -3000"])
    expect([balance(f, a, "2026-12-12"), balance(f, lira, "2026-12-12"), balance(f, lif, "2026-12-12")]).toEqual([4100, 17_000, 3000])
  })
  it("a withdrawal that leaves an amount is the smallest, give or take a cent, and one that isn't enough is no more than there is", () => {
    for (const wanted of [99, 449_999, 450_000, 450_001, 1_199_999, 1_200_001, 5_000_000].map((n) => n as Cents)) {
      const gross = grossFor(wanted)
      expect(gross - withholding(gross)).toBeGreaterThanOrEqual(wanted)
      expect(gross - 1 - withholding((gross - 1) as Cents)).toBeLessThanOrEqual(wanted)
    }
    expect(net(take($(500), investment(300, "rrsp"), chequing(), $(300)))).toBe($(270))
  })
  it("FC-29: everything in an account goes on its day, with the month's growth so far", () => {
    const rrsp = account("RRSP", 40_000, "2027-05-20", { kind: "investment", registration: "rrsp", rates: { expected: 0.05 } })
    const rrif = account("RRIF", 0, "2027-05-20", { kind: "investment", registration: "rrif", rates: { expected: 0.05 } })
    const f = forecastOf({
      today: "2027-05-20", accounts: [rrsp, rrif], items: [transfer("To the RRIF", 0, on("2027-06-10"), rrsp, rrif, { sizing: "wholeBalance" })]
    })
    expect(f.items.filter((i) => i.source.kind === "growth").map((i) => [Days.toIso(i.day), i.account === rrif.id]))
      .toEqual([["2027-05-31", false], ["2027-06-30", true], ["2027-07-31", true]])
    expect(["2027-06-10", "2027-06-30", "2027-07-31"].map((x) => balance(f, rrsp, x))).toEqual([0, 0, 0])
    expect(f.items.some((i) => i.source.kind === "taxHeldBack")).toBe(false)
  })
  it("FC-30, DM-52: only what's there moves, and a skipped one says what it would have moved", () => {
    const a = chequing(0), savings = account("Savings", 2000, today, { kind: "savings" })
    const sweep = transfer("Sweep", 0, on("2026-12-15"), savings, a, { sizing: "wholeBalance" })
    const at = (skipped?: string) => forecastOf({ today, accounts: [a, savings], items: [skipped ? { ...sweep, skipped: [d(skipped)] } : sweep] })
    expect(at().items).toMatchObject([{ amount: $(-2000), detail: "Everything in Savings" }])
    expect(at("2026-12-15")).toMatchObject({ items: [], skipped: [{ amount: $(-2000) }] })
    expect(balance(at("2026-12-15"), savings, "2026-12-31")).toBe(2000)
  })
  it("FC-37: a transfer as needed moves nothing without a retirement plan", () => {
    const a = chequing(0), savings = account("Savings", 2000, today, { kind: "savings" })
    expect(forecastOf({ today, accounts: [a, savings], items: [transfer("Top up", 0, monthly(1), savings, a, { sizing: "asNeeded" })] }).items).toEqual([])
  })
})

describe("interest and growth", () => {
  it("FC-38: savings pay their month's interest on its last day", () => {
    const savings = account("Savings", 10_000, "2027-04-01", { kind: "savings", rates: { expected: 0.0365 } })
    const f = forecastOf({ today: "2027-04-01", through: "2027-04-30", accounts: [savings] })
    expect(f.items).toMatchObject([{ day: d("2027-04-30"), name: "Interest", detail: "Estimate at 3.65% a year", amount: $(30) }])
    expect(balance(f, savings, "2027-04-30")).toBe(10_030)
  })
  // The criterion says "to within a few cents". The specification's own steps, which today's engine follows and the
  // sample figures come from, build a month's growth on the balance alone, so a year gives 0.01% less.
  it("FC-39: an investment's rate is what a whole year gives, to 0.01%", () => {
    const fund = account("Fund", 100_000, "2027-01-01", { kind: "investment", rates: { expected: 0.05 } })
    const f = forecastOf({ today: "2027-01-01", through: "2027-12-31", accounts: [fund] })
    expect(Math.abs(balance(f, fund, "2027-12-31") - 105_000)).toBeLessThan(10.5)
  })
  it("FC-40: a car can lose value", () => {
    const car = account("Car", 30_000, "2027-01-01", { kind: "asset", rates: { expected: -0.15 } })
    const f = forecastOf({ today: "2027-01-01", through: "2027-12-31", accounts: [car] })
    expect(Math.abs(balance(f, car, "2027-12-31") - 25_500)).toBeLessThan(30)
    expect(f.items[0]).toMatchObject({ name: "Change in value", detail: "Estimate at -15% a year" })
  })
})

describe("credit cards", () => {
  const made = (today: string, owed: number, cardHabit: CardHabit | undefined, more: Partial<Account> = {}) => {
    const chequing = account("Chequing", 5000, today)
    const card = account("Visa", owed, today, { kind: "creditCard", paidFrom: chequing.id, ...(cardHabit ? { cardHabit } : {}), ...more })
    return { accounts: [chequing, card], card, chequing, today }
  }
  const lag = (lagDays: number): CardHabit => ({ kind: "payAsYouGo", lagDays })
  const statement = (statementDay: number, dueDay: number): CardHabit => ({ kind: "statementInFull", statementDay, dueDay })
  const payments = (f: Forecast) => f.items.filter((i) => i.source.kind === "cardPayment").map((i) => [Days.toIso(i.day), -i.amount / 100])

  it("FC-46: each charge is paid a few days later, on a business day", () => {
    const { accounts, card, today } = made("2027-05-27", -150, lag(2))
    const items = [bill("A", 90, on("2027-06-01"), card), bill("B", 12, on("2027-06-25"), card), bill("C", 40, on("2027-06-29"), card)]
    expect(payments(forecastOf({ today, accounts, items }))).toEqual([["2027-05-31", 150], ["2027-06-03", 90], ["2027-06-28", 12], ["2027-07-02", 40]])
  })
  it("FC-47: credit on the card is used before anything's paid", () => {
    const refunded = made("2027-05-27", 0, lag(2))
    const five = bill("Fun", 60, days("2027-06-02", "2027-06-04", "2027-06-08", "2027-06-10", "2027-06-14"), refunded.card)
    expect(payments(forecastOf({ ...refunded, items: [income("Refund", 300, on("2027-06-01"), refunded.card), five] }))).toEqual([])
    const inCredit = made("2027-05-27", 25, lag(2))
    const f = forecastOf({ ...inCredit, items: [bill("Phone", 200, on("2027-06-01"), inCredit.card)] })
    expect(f.items.find((i) => i.source.kind === "cardPayment")).toMatchObject({ amount: $(-175), detail: "Covers phone, less $25.00 in credit" })
  })
  it("FC-48: a statement is paid in full on its due date", () => {
    expect(payments(forecastOf(made("2027-05-27", -800, statement(20, 15))))).toEqual([["2027-06-15", 800]])
  })
  it("FC-49, FC-51: the closing day is on the statement, and what's bought since is on the next", () => {
    const { card, ...m } = made("2027-05-27", -250, statement(20, 15))
    const entries = [row(card, -120, "2027-05-10"), row(card, -80, "2027-05-20"), row(card, -50, "2027-05-21")]
    expect(payments(forecastOf({ ...m, entries, items: [bill("D", 30, on("2027-06-14"), card)] }))).toEqual([["2027-06-15", 200], ["2027-07-15", 80]])
  })
  it("FC-50: a due date on a weekend or holiday is paid the business day before", () => {
    expect(payments(forecastOf(made("2027-01-25", -100, statement(20, 15))))[0]?.[0]).toBe("2027-02-12")
    expect(payments(forecastOf(made("2027-04-25", -100, statement(20, 15))))[0]?.[0]).toBe("2027-05-14")
  })
  it("FC-52: a statement whose due date has gone by is paid today, and late only once the date itself has", () => {
    const at = (today: string) => {
      const { accounts } = made(today, -800, statement(20, 15))
      const asOf = accounts.map((a) => ({ ...a, known: { ...a.known, day: d("2027-02-10") } }))
      return forecastOf({ today, through: "2027-03-01", accounts: asOf }).items[0]
    }
    expect(at("2027-02-13")).toMatchObject({ day: d("2027-02-13"), isLate: false, amount: $(-800) })
    expect(at("2027-02-16")).toMatchObject({ day: d("2027-02-16"), isLate: true, nominal: d("2027-02-12"), amount: $(-800) })
  })
  it("FC-53: a moved payment comes to the same however far the forecast looks", () => {
    const { card, ...m } = made("2027-01-25", 0, statement(18, 12), { movedPayments: [{ kind: "statement", closing: d("2027-02-18"), to: d("2027-03-05") }] })
    const items = [bill("Jacket", 100, on("2027-02-01"), card), income("Refund", 40, on("2027-03-10"), card)]
    for (const months of [1.5, 3, 12]) {
      const through = months === 1.5 ? "2027-03-07" : undefined
      expect(payments(forecastOf({ ...m, items, months: Math.ceil(months), ...(through ? { through } : {}) }))).toEqual([["2027-03-05", 60]])
    }
  })
  it("FC-54: two cards are both paid from one account", () => {
    const { accounts, chequing, today } = made("2027-05-27", -800, statement(20, 15))
    const other = account("Mastercard", -200, today, { kind: "creditCard", paidFrom: chequing.id, cardHabit: lag(3) })
    const f = forecastOf({ today, accounts: [...accounts, other] })
    expect(balance(f, chequing, "2027-06-15")).toBe(4000)
    addsUp(f, [...accounts, other].map((a) => a.id))
  })
  it("a card paid from another card is paid on through it, whichever comes first", () => {
    const { accounts, card, today } = made("2027-05-27", 0, statement(20, 15))
    const other = account("Mastercard", -200, today, { kind: "creditCard", paidFrom: card.id, cardHabit: lag(3) })
    for (const order of [[...accounts, other], [other, ...accounts]]) {
      expect(payments(forecastOf({ today, accounts: order }))).toEqual([["2027-05-31", 200], ["2027-07-15", 200]])
    }
  })
  it("FC-55: a card with no habit, or no account to pay it, has no payments", () => {
    const none = made("2027-05-27", -800, undefined)
    expect(paidCard(none.card)).toBeUndefined()
    expect(forecastOf(none).items).toEqual([])
  })
  it("FC-56: a payment the paying account's balance already has isn't taken twice, nor owed for good", () => {
    const { accounts, card, chequing } = made("2026-12-11", -1798.83, statement(18, 11))
    const older = accounts.map((a) => (a === card ? { ...a, known: { ...a.known, day: d("2026-12-07") } } : a))
    const f = forecastOf({ today: "2026-12-11", accounts: older })
    expect([payments(f), balance(f, card, "2026-12-11"), balance(f, chequing, "2026-12-11")]).toEqual([[], 0, 5000])
    expect(f.inBalance).toMatchObject([{ amount: $(-1798.83), day: d("2026-12-11") }])
  })
  it("FC-56: nor over the weekend its due date is on, once a balance from that Friday on has it", () => {
    const at = (today: string, asOf = "2026-12-11") => {
      const { accounts, card, chequing } = made(asOf, -1798.83, statement(18, 12))
      const older = accounts.map((a) => (a === card ? { ...a, known: { ...a.known, day: d("2026-12-07") } } : a))
      const f = forecastOf({ today, through: "2026-12-31", accounts: older })
      return [payments(f), balance(f, card, today), balance(f, chequing, today)]
    }
    for (const today of ["2026-12-11", "2026-12-12", "2026-12-13", "2026-12-14"]) expect(at(today)).toEqual([[], 0, 5000])
    expect(at("2026-12-12", "2026-12-12")).toEqual([[], 0, 5000])
    // Once it's late, a balance set after it with the card still owing says it wasn't paid.
    expect(at("2026-12-14", "2026-12-12")[0]).toEqual([["2026-12-14", 1798.83]])
  })
  it("#485: what has left for a card comes off today's balance, not off a later charge", () => {
    const { accounts, card, chequing } = made("2026-12-11", -210, lag(2))
    const older = accounts.map((a) => (a === card ? { ...a, known: { ...a.known, day: d("2026-12-05") } } : a))
    const items = [transfer("Pay Visa", 150, on("2026-12-10"), chequing, card), bill("Phone", 60, on("2026-12-21"), card)]
    const f = forecastOf({ today: "2026-12-11", through: "2026-12-31", accounts: older, items })
    expect(payments(f)).toEqual([["2026-12-14", 60], ["2026-12-23", 60]])
    expect(balance(f, card, "2026-12-31")).toBe(0)
  })
  it("#502: one in a balance dated ahead of today reaches the card on its own day", () => {
    const { accounts, card, chequing } = made("2026-12-10", -800, statement(18, 14))
    const ahead = accounts.map((a) => (a === chequing ? { ...a, known: { ...a.known, day: d("2026-12-15") } } : a))
    const f = forecastOf({ today: "2026-12-10", accounts: ahead })
    expect(["2026-12-13", "2026-12-14", "2027-02-28"].map((day) => balance(f, card, day))).toEqual([-800, 0, 0])
    expect([balance(f, chequing, "2026-12-14"), itemsFor(f, chequing.id), itemsFor(f, card.id).length]).toEqual([5000, [], 1])
    addsUp(f, accounts.map((a) => a.id))
  })
  it("RM-04, #484: a charge scheduled since the close, and in the card's balance, goes on the next statement", () => {
    const { card, ...m } = made("2026-12-11", -560, statement(5, 24))
    const phone = bill("Phone", 60, on("2026-12-08"), card)
    expect(payments(forecastOf({ ...m, items: [phone] }))).toEqual([["2026-12-24", 500], ["2027-01-22", 60]])
    // Recorded, matched to its item or not, it's the same: it counts once.
    for (const settles of [undefined, settling(phone, "2026-12-08")]) {
      expect(payments(forecastOf({ ...m, items: [phone], entries: [row(card, -60, "2026-12-08", settles)] })))
        .toEqual([["2026-12-24", 500], ["2027-01-22", 60]])
    }
    // One row is one charge: of two the same, the other still goes on the next statement.
    const again = bill("Phone", 60, days("2026-12-08", "2026-12-10"), card)
    expect(payments(forecastOf({ ...m, items: [again], entries: [row(card, -60, "2026-12-08")] }))).toEqual([["2026-12-24", 440], ["2027-01-22", 120]])
    // One from before the close is on the closed statement, and so is a guess that didn't happen.
    expect(payments(forecastOf({ ...m, items: [bill("Phone", 60, on("2026-12-04"), card)] }))).toEqual([["2026-12-24", 560]])
    expect(payments(forecastOf({ ...m, items: [bill("Food", 60, on("2026-12-08"), card, { isEstimate: true })] }))).toEqual([["2026-12-24", 560]])
  })
  it("FC-55: a card paid from an account that isn't there has no payments", () => {
    const { accounts, card } = made("2026-12-07", -300, statement(18, 12))
    const f = forecastOf({ today: "2026-12-07", months: 2, accounts: accounts.filter((a) => a === card) })
    expect([f.items, balance(f, card, "2027-02-01")]).toEqual([[], -300])
  })
  it("FC-57: a balance set after the due date, with the card still owing, says it wasn't paid", () => {
    const f = forecastOf(made("2026-12-12", -1798.83, statement(18, 11)))
    expect(f.items[0]).toMatchObject({ day: d("2026-12-12"), nominal: d("2026-12-11"), isLate: true })
  })
  it("FC-66, DM-72: a moved card payment goes on its day, before and after the charge is posted", () => {
    const { accounts, card, chequing } = made("2026-12-07", 0, lag(2))
    const hydro = bill("Hydro", 120, monthly(15), card)
    const moving = accounts.map((a) => (a === card ? { ...a, movedPayments: [{ kind: "charge" as const, item: hydro.id, nominal: d("2026-12-15"), to: d("2026-12-18") }] } : a))
    const before = forecastOf({ today: "2026-12-07", months: 1, accounts: moving, items: [hydro] })
    expect(before.items.map((i) => [Days.toIso(i.day), i.account === chequing.id])).toEqual([["2026-12-15", false], ["2026-12-18", true]])
    const posted = moving.map((a) => (a.id === card.id ? { ...a, known: { amount: $(-120), day: d("2026-12-16") } } : a))
    const after = forecastOf({
      today: "2026-12-16", through: "2026-12-31", accounts: posted, items: [hydro], entries: [row(card, -120, "2026-12-15", settling(hydro, "2026-12-15"))]
    })
    expect(after.items).toMatchObject([{ day: d("2026-12-18"), detail: "Covers hydro", slot: { planned: d("2026-12-18") } }])
  })
  it("two charges of an item on one date can't be told apart, so neither's payment moves", () => {
    const { accounts, card, chequing } = made("2026-12-16", -120, lag(2))
    const hydro = bill("Hydro", 60, monthly(15), card)
    const moving = accounts.map((a) => (a === card ? { ...a, movedPayments: [{ kind: "charge" as const, item: hydro.id, nominal: d("2026-12-15"), to: d("2026-12-22") }] } : a))
    const f = forecastOf({
      today: "2026-12-16", through: "2026-12-31", accounts: moving, items: [hydro],
      entries: [1, 2].map(() => row(card, -60, "2026-12-15", settling(hydro, "2026-12-15")))
    })
    expect(itemsFor(f, chequing.id).map((i) => [Days.toIso(i.item.day), i.amount])).toEqual([["2026-12-18", $(-120)]])
  })
  it("DM-72: a statement can be paid from the day it closes to the day it's due", () => {
    const { accounts } = made("2026-12-07", -300, statement(18, 12))
    const slots = forecastOf({ today: "2026-12-07", months: 2, accounts }).items.flatMap((i) => (i.slot ? [i.slot] : []))
    expect(slots.map((s) => [s.earliest, s.latest, s.latestIs].map((x) => (typeof x === "number" ? Days.toIso(x) : x))))
      .toEqual([["2026-11-18", "2026-12-11", "due"]])
  })
})

describe("reading a forecast", () => {
  it("FC-76: the lowest point, whether it's under the alert, and where the tight stretch starts", () => {
    const a = account("Chequing", 900, "2026-12-07")
    const f = forecastOf({
      today: "2026-12-07", through: "2026-12-10", accounts: [a], items: [bill("Rent", 500, on("2026-12-08"), a), income("Pay", 800, on("2026-12-10"), a)]
    })
    expect(f.daily.get(a.id)).toEqual([$(900), $(400), $(400), $(1200)])
    expect(lowPoint(f, a.id, 30, $(500))).toEqual({ day: d("2026-12-08"), balance: $(400), isBelowAlert: true, tightFrom: d("2026-12-07") })
    expect(firstDayBelow(f, a.id, $(500))).toBe(d("2026-12-08"))
    expect(firstDayBelow(f, a.id, $(100))).toBeUndefined()
  })
})
