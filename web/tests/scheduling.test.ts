import { Result } from "effect"
import * as fc from "fast-check"
import { describe, expect, it } from "vitest"
import { markAsDone, moveThisOne, recordWhatsDue } from "../src/application/dealing.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { balanceAt } from "../src/contexts/forecast/index.ts"
import { change, type Household, type HouseholdCommand, schedulingFacts } from "../src/contexts/household/index.ts"
import { type Account, accountPostings } from "../src/contexts/ledger/index.ts"
import { type Carried, changeDates, type Edit, inTwoSeasons, type MonthDay, onceOn, repeatingFrom, type Schedule, type ScheduledItem, withSeasonAdded } from "../src/contexts/scheduling/index.ts"
import { Days, type Moment } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, income, ledger, monthly, on, row, settling, transfer, twiceMonthly } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

let made = 0
const fresh = { now: 900_000_000 as Moment, id: () => `EEEEEEEE-0000-4000-8000-${String(++made).padStart(12, "0")}` }
const home = (accounts: ReadonlyArray<Account>, items: ReadonlyArray<ScheduledItem>, entries: Parameters<typeof ledger>[1] = []): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return { ...h, ledger: { ...ledger(accounts, entries), categories: h.ledger.categories }, scheduling: { items }, budget: { plans: [] }, payroll: { others: [] } as unknown as Household["payroll"] }
}
const done = (h: Household, command: HouseholdCommand): Household => Result.getOrThrow(change(h, command))
const ahead = (h: Household, today: string) => householdForecast(h, d(today), { through: Days.addMonths(d(today), 3) })
const paid = (h: Household, item: ScheduledItem, nominal: string, today = nominal): Household => {
  const it = ahead(h, today).items.find((i) => i.name === item.name && i.nominal === d(nominal))!
  return done(h, Result.getOrThrow(markAsDone(h, it, d(today), fresh)).command)
}
const skipped = (h: Household, item: ScheduledItem, nominal: string): Household =>
  done(h, { domain: "scheduling", command: { kind: "skipPayment", item: item.id, nominal: d(nominal) } })
const itemIn = (h: Household, { id }: ScheduledItem): ScheduledItem => h.scheduling.items.find((i) => i.id === id)!
const redated = (h: Household, item: ScheduledItem, schedule: Schedule, today: string): readonly [Household, ReadonlyArray<string>] => {
  const c = { kind: "changeDates", item: item.id, schedule, today: d(today) } as const
  const says = ({ from, kind, to }: Carried) => `${kind} ${Days.toIso(from)} ${Days.toIso(to)}`
  return [done(h, { domain: "scheduling", command: c }), Result.getOrThrow(changeDates(itemIn(h, item), c, schedulingFacts(h))).carried.map(says)]
}
const edited = (h: Household, item: ScheduledItem, edit: Edit, today = "2026-12-07") =>
  change(h, { domain: "scheduling", command: { kind: "editItem", item: item.id, edit, today: d(today) } })
/** The dates of an item's payments still expected in a month. */
const due = (h: Household, item: ScheduledItem, today: string, month: string): ReadonlyArray<string> =>
  ahead(h, today).items.filter((i) => i.name === item.name).map((i) => Days.toIso(i.nominal)).filter((x) => x.startsWith(month))
const standsFor = (h: Household): ReadonlyArray<string> =>
  h.ledger.entries.flatMap((e) => (e.kind === "recorded" ? accountPostings(e) : [])).flatMap((p) => (p.settles?.nominal === undefined ? [] : [Days.toIso(p.settles.nominal)]))
const balance = (h: Household, a: Account, today: string, day: string) => balanceAt(ahead(h, today), a.id, d(day))

const chequing = (asOf = "2026-11-28", dollars = 5000) => account("Chequing", dollars, asOf)
const renting = (when: Schedule = monthly(1), dollars = 1800, more: Partial<ScheduledItem> = {}) => {
  const a = chequing(), rent = bill("Rent", dollars, when, a, more)
  return { a, rent, h: home([a], [rent]) }
}

describe("other dates", () => {
  it("DM-62, UA-53: rent paid on the 1st is still paid once it's due on the 5th", () => {
    const { a, h, rent } = renting(), one = paid(h, rent, "2026-12-01")
    const [now, carried] = redated(one, rent, monthly(5), "2026-12-02")
    expect(carried).toEqual(["recorded 2026-12-01 2026-12-05"])
    expect(standsFor(now)).toEqual(["2026-12-05"])
    for (const today of ["2026-12-02", "2026-12-05", "2026-12-07"]) {
      expect([due(now, rent, today, "2026"), due(now, rent, today, "2027-01"), balance(now, a, today, "2026-12-31")]).toEqual([[], ["2027-01-05"], $(3200)])
    }
    expect(redated(now, rent, monthly(1), "2026-12-02")[0]).toEqual(one)
  })
  it("one that records itself doesn't record December twice", () => {
    const { a, h, rent } = renting(monthly(1), 1800, { recordsItselfFrom: d("2026-11-28") })
    const record = (x: Household, today: string) => {
      const what = recordWhatsDue(x, d(today), fresh)
      return what ? done(x, what.command) : x
    }
    const [changed] = redated(record(h, "2026-12-01"), rent, monthly(5), "2026-12-02")
    expect(itemIn(changed, rent).recordedByApp).toEqual([d("2026-12-05")])
    const later = ["2026-12-02", "2026-12-05", "2026-12-07"].reduce(record, changed)
    expect([standsFor(later), balance(later, a, "2026-12-07", "2026-12-31")]).toEqual([["2026-12-05"], $(3200)])
    expect(standsFor(record(later, "2027-01-05"))).toEqual(["2026-12-05", "2027-01-05"])
  })
  it("a skip goes along, and what's from before this period stays", () => {
    const a = chequing(), rent = bill("Rent", 1800, monthly(1), a)
    const h = skipped(home([a], [rent], [row(a, -1800, "2026-09-01", settling(rent, "2026-09-01"))]), rent, "2026-12-01")
    const [now, carried] = redated(h, rent, monthly(5), "2026-11-30")
    expect([carried, itemIn(now, rent).skipped, standsFor(now)]).toEqual([["skipped 2026-12-01 2026-12-05"], [d("2026-12-05")], ["2026-09-01"]])
  })
  it("twice a month, first goes to first and second to second", () => {
    const { h, rent } = renting(twiceMonthly(1, 15), 900)
    const [now, carried] = redated(paid(h, rent, "2026-12-01"), rent, twiceMonthly(3, 17), "2026-12-02")
    expect([carried, due(now, rent, "2026-12-02", "2026-12")]).toEqual([["recorded 2026-12-01 2026-12-03"], ["2026-12-17"]])
  })
  it("the whole month counts, however far apart its payments go", () => {
    const { h, rent } = renting(twiceMonthly(1, "last"), 900)
    const [late, carried] = redated(paid(h, rent, "2026-12-01"), rent, twiceMonthly(28, "last"), "2026-12-02")
    expect([carried, due(late, rent, "2026-12-02", "2026-12")]).toEqual([["recorded 2026-12-01 2026-12-28"], ["2026-12-31"]])
    const other = renting(twiceMonthly(1, 15), 900), both = paid(paid(other.h, other.rent, "2026-12-01"), other.rent, "2026-12-15")
    const [now, went] = redated(both, other.rent, twiceMonthly(5, 25), "2026-12-28")
    expect([went, due(now, other.rent, "2026-12-28", "2026-12")]).toEqual([["recorded 2026-12-01 2026-12-05", "recorded 2026-12-15 2026-12-25"], []])
  })
  it("nothing goes to a date that has its own", () => {
    const { a, h, rent } = renting(), one = paid(h, rent, "2026-12-01")
    const two: Household = { ...one, ledger: { ...one.ledger, entries: [...one.ledger.entries, row(a, -1800, "2026-12-01", settling(rent, "2026-12-05"))] } }
    const [now, carried] = redated(two, rent, monthly(5), "2026-12-02")
    expect([carried, standsFor(now)]).toEqual([[], ["2026-12-01", "2026-12-05"]])
  })
  it("two on one date go one by one", () => {
    const { h, rent } = renting(twiceMonthly(30, "last"), 900), both = paid(paid(h, rent, "2026-11-30"), rent, "2026-11-30")
    const [one, carried] = redated(both, rent, twiceMonthly(28, "last"), "2026-12-01")
    expect([carried, standsFor(one).toSorted(), due(one, rent, "2026-12-01", "2026-11")]).toEqual([["recorded 2026-11-30 2026-11-28"], ["2026-11-28", "2026-11-30"], []])
    const [two, went] = redated(both, rent, twiceMonthly(14, 28), "2026-12-01")
    expect([went, due(two, rent, "2026-12-01", "2026-11")]).toEqual([["recorded 2026-11-30 2026-11-14", "recorded 2026-11-30 2026-11-28"], []])
  })
  it("DM-64: a skip left behind a pay that came stays, and the month's last pay is still expected", () => {
    const a = chequing("2026-12-10", 1000), twice = (first: MonthDay, second: MonthDay): Schedule => ({
      ...monthly(1), recurrence: { kind: "twiceMonthly", first, second }, shift: "before", calendar: "payroll"
    })
    const at = (day: number): MonthDay => ({ kind: "day", day }), last: MonthDay = { kind: "lastBusinessDay" }
    const pay = income("Pay", 2000, twice(at(15), last), a)
    const h0 = paid(home([a], [pay]), pay, "2026-12-15")
    const h: Household = { ...h0, scheduling: { ...h0.scheduling, items: [{ ...itemIn(h0, pay), skipped: [d("2026-12-15")] }] } }
    const [now, carried] = redated(h, pay, twice(at(16), last), "2026-12-16")
    expect([carried, itemIn(now, pay).skipped, standsFor(now), due(now, pay, "2026-12-16", "2026-12")])
      .toEqual([["recorded 2026-12-15 2026-12-16"], [d("2026-12-15")], ["2026-12-16"], ["2026-12-31"]])
    const before = balance(h, a, "2026-12-16", "2026-12-31")
    for (const [x, y] of [[at(16), last], [at(7), last], [at(14), at(28)], [at(16), at(30)]] as const) {
      const [other] = redated(h, pay, twice(x, y), "2026-12-16"), [back] = redated(other, pay, twice(at(15), last), "2026-12-16")
      expect([balance(other, a, "2026-12-16", "2026-12-31"), balance(back, a, "2026-12-16", "2026-12-31")]).toEqual([before, before])
    }
  })
  it("FC-65: a payment on another day still goes out that day, and is back on its date where that no longer fits", () => {
    const a = chequing("2026-12-06"), hydro = bill("Hydro", 120, monthly(15), a), h = home([a], [hydro])
    const it_ = ahead(h, "2026-12-07").items.find((i) => i.name === "Hydro")!
    const moved = done(h, Result.getOrThrow(moveThisOne(h, it_, d("2026-12-18"), d("2026-12-07"))).command)
    const [now, carried] = redated(moved, hydro, monthly(12), "2026-12-07")
    expect([carried, itemIn(now, hydro).moved]).toEqual([["moved 2026-12-15 2026-12-12"], [{ from: d("2026-12-12"), to: d("2026-12-18") }]])
    expect(ahead(now, "2026-12-07").items.find((i) => i.name === "Hydro")).toMatchObject({ day: d("2026-12-18"), nominal: d("2026-12-12") })
    const [back, unmoved] = redated(moved, hydro, twiceMonthly(12, 17), "2026-12-07")
    expect([unmoved, itemIn(back, hydro).moved]).toEqual([["unmoved 2026-12-12 2026-12-18"], undefined])
  })
  it("whatever the new dates, a payment that's dealt with this month isn't expected again, nor is another let go", () => {
    const when = fc.record({ was: fc.integer({ min: 1, max: 28 }), now: fc.integer({ min: 1, max: 28 }), today: fc.integer({ min: 0, max: 27 }), isSkip: fc.boolean() })
    return fc.assert(fc.property(when, ({ isSkip, now, today, was }) => {
      const { h, rent } = renting(monthly(was)), nominal = Days.toIso(Days.day(2026, 12, was)), on_ = Days.toIso(Days.addDays(d("2026-12-01"), Math.max(today, was - 1)))
      const [after] = redated(isSkip ? skipped(h, rent, nominal) : paid(h, rent, nominal), rent, monthly(now), on_)
      expect([due(after, rent, on_, "2026-12"), due(after, rent, on_, "2027-01").length]).toEqual([[], 1])
      // And back again: as it was.
      expect(standsFor(redated(after, rent, monthly(was), on_)[0])).toEqual(isSkip ? [] : [nominal])
    }), { numRuns: 60 })
  })
  it("the mortgage's own payments keep their dates", () => {
    const { a, h, rent } = renting(), one = paid(h, rent, "2026-12-01")
    const owned: Household = { ...one, mortgage: { ...demo().mortgage!, accountID: a.id, payFromAccountID: a.id, paymentRuleID: rent.id } }
    expect(standsFor(redated(owned, rent, monthly(5), "2026-12-02")[0])).toEqual(["2026-12-01"])
  })
})

describe("one time", () => {
  it("UA-49, FC-95: it's expected once, on the very day", () => {
    const a = chequing("2026-12-06"), trip = bill("Trip", 1500, onceOn(monthly(1, { shift: "after", end: { kind: "after", count: 3 } }), d("2026-12-19")), a), h = home([a], [trip])
    expect(trip.schedule).toEqual({ ...on("2026-12-19"), start: d("2026-12-19") })
    expect(ahead(h, "2026-12-07").items.map((i) => [i.name, Days.toIso(i.day)])).toEqual([["Trip", "2026-12-19"]])
    expect([balance(h, a, "2026-12-07", "2026-12-18"), balance(h, a, "2026-12-07", "2026-12-19")]).toEqual([$(5000), $(3500)])
  })
  it("UA-50: made to repeat and back, the date is the same", () => {
    const once = onceOn(monthly(1), d("2027-01-09")), back = repeatingFrom(once, (day): Schedule["recurrence"] => ({ kind: "monthly", on: { kind: "day", day: Days.civil(day).day } }))
    expect(back).toMatchObject({ start: d("2027-01-09"), recurrence: { kind: "monthly", on: { kind: "day", day: 9 } } })
    expect(onceOn(back, back.start)).toEqual(once)
  })
})

describe("deleting", () => {
  it("DM-65, FC-75, UA-54: payments stay as they were and stand for nothing", () => {
    const a = chequing("2026-06-28"), b = account("Savings", 0, "2026-06-28", { kind: "savings" })
    const phone = bill("Phone", 60, monthly(5), a), save = transfer("Save", 100, monthly(6), a, b)
    const months = ["07", "08", "09", "10", "11", "12"]
    const h = home([a, b], [phone, save], [
      ...months.map((m) => row(a, -60, `2026-${m}-05`, settling(phone, `2026-${m}-05`))), row(a, -100, "2026-12-06", settling(save, "2026-12-06"), b)
    ])
    const now = done(h, { domain: "scheduling", command: { kind: "removeItems", items: [phone.id] } })
    expect([now.scheduling.items, standsFor(now)]).toEqual([[save], ["2026-12-06"]])
    const plain = (x: Household) => x.ledger.entries.map((e) => (e.kind === "recorded" ? { ...e, postings: e.postings.map((p) => ({ ...p, settles: undefined })) } : e))
    expect(plain(now)).toEqual(plain(h))
    expect(balance(now, a, "2026-12-07", "2026-12-07")).toBe(balance(h, a, "2026-12-07", "2026-12-07"))
  })
})

describe("editing", () => {
  const { a, h, rent } = renting(monthly(1), 1800, { recordsItselfFrom: d("2026-01-01"), rises: { from: d("2024-01-01") } })
  const now = (edit: Edit, from = h) => itemIn(Result.getOrThrow(edited(from, rent, edit)), rent)
  it("a new amount is in today's dollars", () => {
    expect(now({ amount: { kind: "fixed", amount: $(2000) } }).rises).toEqual({ from: d("2026-12-07") })
    expect(now({ name: " Home " })).toMatchObject({ name: "Home", rises: { from: d("2024-01-01") } })
  })
  it("what's paused isn't recorded for the time it was", () => {
    const paused = Result.getOrThrow(edited(h, rent, { isActive: false }, "2026-12-01"))
    const back = Result.getOrThrow(edited(paused, rent, { isActive: true }))
    expect(itemIn(back, rent).recordsItselfFrom).toBe(d("2026-12-07"))
    expect(recordWhatsDue(back, d("2026-12-07"), fresh)?.recorded ?? 0).toBe(0)
  })
  it("what's taken away leaves nothing behind", () => {
    const item = now({ rises: undefined, recordsItselfFrom: undefined })
    expect("rises" in item || "recordsItselfFrom" in item).toBe(false)
  })
  it("refuses what an item can't be", () => {
    const why = (edit: Edit) => Result.match(edited(h, rent, edit), { onFailure: ({ message }) => message, onSuccess: () => "" })
    expect([
      why({ name: " " }), why({ amount: { kind: "steps", steps: [] } }), why({ amount: { kind: "fixed", amount: $(-1) } }),
      why({ flow: { kind: "transfer", from: a.id, to: a.id } }), why({ flow: { kind: "expense", account: chequing().id } })
    ]).toEqual([
      "Give it a name.", "An amount can't be less than zero.", "An amount can't be less than zero.", "A transfer needs two different accounts.",
      "That account isn't there any more."
    ])
  })
  it("one that records itself records nothing that only the new dates say was due", () => {
    const a = account("Chequing", 5000, "2026-11-01"), rent = { ...bill("Rent", 1500, monthly(28), a), recordsItselfFrom: d("2026-01-01") }
    const [now] = redated(home([a], [rent]), rent, monthly(5), "2026-12-20")
    expect(itemIn(now, rent).recordsItselfFrom).toBe(d("2026-12-20"))
  })
})

describe("seasons", () => {
  const season = (fromMonth: number, toMonth: number, dollars = 10) => ({ fromMonth, toMonth, amount: $(dollars) })
  it("another takes the months none has, round the year, or half of the longest", () => {
    expect(withSeasonAdded([season(3, 10)])).toEqual([season(3, 10), season(11, 2)])
    expect(withSeasonAdded([season(1, 6), season(7, 12, 20)])).toEqual([season(1, 3), season(4, 6), season(7, 12, 20)])
    expect(withSeasonAdded([season(4, 10), season(11, 3, 20)])).toEqual([season(4, 7), season(8, 10), season(11, 3, 20)])
  })
  it("one can be added until each month has its own, and they never overlap", () => {
    const counts = [1]
    let all: ReturnType<typeof withSeasonAdded> = [season(11, 10)]
    for (let next = withSeasonAdded(all); next; next = withSeasonAdded(all)) {
      all = next
      counts.push(all.length)
      expect(inTwoSeasons(all)).toEqual([])
    }
    expect(counts).toEqual(Array.from({ length: 12 }, (_, i) => i + 1))
  })
  it("says which months are in two", () => expect(inTwoSeasons([season(1, 6), season(6, 1)])).toEqual([1, 6]))
})
