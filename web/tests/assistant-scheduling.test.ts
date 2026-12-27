import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { outlook } from "../src/application/household-forecast.ts"
import { itemOf, rescheduled } from "../src/application/scheduled.ts"
import type { ToolName } from "../src/contexts/assistance/index.ts"
import { change, type Household, schedulingFacts } from "../src/contexts/household/index.ts"
import { categoryPath, unsound } from "../src/contexts/ledger/index.ts"
import { amountFrom, itemOccurrences, type ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { Days } from "../src/shared-kernel/index.ts"
import { iso } from "../src/application/assistant/words.ts"
import { allowing, call } from "./support/assistant.ts"
import { $, d, monthly } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* What an assistant schedules and changes is what the Scheduled screen would, and its answers tell no figure it wasn't sent. */

const today = d("2026-12-07")
const start = allowing(demo(), { changing: true }), seeing = allowing(start, { reading: true })
const does = (h: Household, tool: ToolName, sent: unknown) => {
  const done = call(h, tool, sent)
  expect(done.ok, done.text).toBe(true)
  expect(unsound(done.h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(done.h))).household).toEqual(done.h)
  return done
}
const edits = (h: Household, name: string, sent: object) => does(h, "edit_scheduled_item", { name, ...sent })
const refused = (h: Household, tool: ToolName, sent: object): string => {
  const { ok, text } = call(h, tool, sent)
  expect(ok, `${JSON.stringify(sent)}: ${text}`).toBe(false)
  expect(text).toMatch(/Nothing was changed\.$/)
  return text
}
const item = (h: Household, name: string): ScheduledItem => h.scheduling.items.find((i) => i.name === name)!
const having = (h: Household, name: string, more: Partial<ScheduledItem>): Household => ({ ...h, scheduling: { ...h.scheduling, items: h.scheduling.items.map((i) => (i.name === name ? { ...i, ...more } : i)) } })
const due = (h: Household, name: string, months = 6) => outlook(h, today).items.filter((i) => itemOf(h, i) === item(h, name).id && i.day <= Days.addMonths(today, months)).map((i) => [iso(i.day), i.amount] as const)
const figures = (text: string) => text.match(/\$[\d,]+\.\d\d/g) ?? []
const accountId = (h: Household, name: string) => h.ledger.accounts.find((a) => a.name === name)!.id

const topUp = { name: "Savings top-up", amount: 750, kind: "transfer", account: "Everyday Chequing", toAccount: "High-Interest Savings", frequency: "twiceMonthly", startDate: "2027-01-01", secondDay: 15, shift: "before", calendar: "payroll" }
const insurance = { name: "Prairie Shield Auto", amount: 1840, account: "everyday chequing", category: "Irregular › Insurance", frequency: "yearly", startDate: "2026-12-15", matchText: ["Prairie Shield"] }

describe("add_scheduled_item", () => {
  it("adds a transfer twice a month, before days off", () => {
    const { did, h, text } = does(start, "add_scheduled_item", topUp), its = item(h, "Savings top-up")
    expect(itemOccurrences(its, today, d("2027-03-20"), schedulingFacts(h).calendar).map((o) => iso(o.actual))).toEqual(["2026-12-31", "2027-01-15", "2027-02-01", "2027-02-12", "2027-03-01", "2027-03-15"])
    expect(its).toMatchObject({ amount: { kind: "fixed", amount: 75000 }, flow: { kind: "transfer", from: accountId(h, "Everyday Chequing"), to: accountId(h, "High-Interest Savings") }, matchText: ["savings top-up"], isEstimate: false, isActive: true })
    expect({ ...h, scheduling: start.scheduling }).toEqual(start)
    expect(text).toContain("$750.00 from Everyday Chequing to High-Interest Savings, twice a month, the 1st and 15th from Jan 1, 2027.")
    expect(text).toContain("Next: Dec 31, 2026")
    expect(did).toMatch(/^scheduled Savings top-up \(.*twice a month\)\.$/)
  })
  it("adds a yearly payment, found at the bank by its words", () => {
    const { h, text } = does(start, "add_scheduled_item", insurance), its = item(h, "Prairie Shield Auto")
    expect(due(h, "Prairie Shield Auto", 30)).toEqual([["2026-12-15", -184000], ["2027-12-15", -184000], ["2028-12-15", -184000]])
    expect(categoryPath(h.ledger.categories)(its.category!)).toBe("Irregular › Insurance")
    expect(text).toContain("yearly from Dec 15, 2026, under Irregular › Insurance.")
    expect(text).toContain("Bank transactions with “prairie shield” in their description are matched to it")
    expect(refused(h, "add_scheduled_item", insurance)).toContain("An item called Prairie Shield Auto is already scheduled")
  })
  it("adds income that stops", () => {
    const { h, text } = does(start, "add_scheduled_item", { name: "Room rent", kind: "income", amount: 500, account: "Everyday Chequing", category: "Salary", frequency: "monthly", startDate: "2027-01-05", endDate: "2027-03-31" })
    expect(due(h, "Room rent", 12)).toEqual([["2027-01-05", 50000], ["2027-02-05", 50000], ["2027-03-05", 50000]])
    expect(text).toContain("until Mar 31, 2027")
  })
  const other = { ...topUp, name: "Another" }, without = (o: object, key: string) => Object.fromEntries(Object.entries(o).filter(([k]) => k !== key)), tenant = { ...insurance, name: "Tenant insurance" }
  it.each<[object, string]>([
    [without(other, "toAccount"), "A transfer needs `toAccount`"],
    [{ ...other, toAccount: "everyday chequing" }, "A transfer can't go to the account it comes from"],
    [{ ...other, category: "Irregular › Insurance" }, "A transfer moves money between accounts, so it takes no `category`"],
    [{ ...other, kind: "payment", category: "Irregular › Insurance" }, "`toAccount` is only for a transfer"],
    [{ ...other, kind: "loan" }, "`kind` should be payment, income or transfer"],
    [{ ...without(other, "toAccount"), kind: "payment" }, "It needs a `category`"],
    [without(other, "secondDay"), "Twice a month needs `secondDay`"],
    [{ ...other, secondDay: 1 }, "`secondDay` is the same day of the month as the other one"],
    [{ ...other, startDate: "2027-01-31", secondDay: "last" }, "`secondDay` is the same day of the month as the other one"],
    ...[32, 0, 15.5, true, "lastBusinessDay"].map((secondDay): [object, string] => [{ ...other, secondDay }, "`secondDay` should be a day of the month"]),
    [{ ...other, frequency: "monthly" }, "`secondDay` is only for twiceMonthly"],
    [{ ...other, frequency: "daily" }, "`frequency` should be weekly, biweekly, monthly, quarterly, semiannual, yearly or twiceMonthly"],
    [{ ...other, shift: "keep" }, "`calendar` says whose holidays move a date"],
    [without(other, "shift"), "`calendar` says whose holidays move a date"],
    [{ ...tenant, account: "Nowhere Bank" }, "No account is called"],
    [{ ...tenant, category: "Irregular › Yachts" }, "category"],
    [{ ...tenant, kind: "income" }, "Irregular › Insurance is a spending category"],
    [{ ...tenant, startDate: "2026-02-30" }, "`startDate` should be a date"],
    [{ ...tenant, endDate: "2026-09-01" }, "`endDate` is before `startDate`"],
    [{ ...tenant, amount: 0 }, "`amount` should be dollars"],
    [{ ...tenant, amount: 1e17 }, "`amount` should be in dollars"],
    [{ ...tenant, startDate: "2077-01-01" }, "`startDate` is more than 50 years from today"]
  ])("refuses %j", (sent, why) => { expect(refused(start, "add_scheduled_item", sent)).toContain(why) })
})

describe("edit_scheduled_item", () => {
  const daycare = "Little Explorers Daycare"
  it("changes the amount from a date on, and nothing before it", () => {
    const sent = { amount: 700, amountFrom: "2027-03-01" }, { did, h, text } = edits(start, "little explorers daycare", sent)
    expect(due(h, daycare).filter(([on]) => on >= "2027-02-01" && on <= "2027-04-01")).toEqual([["2027-02-01", -65000], ["2027-03-01", -70000], ["2027-04-01", -70000]])
    expect(having(h, daycare, { amount: item(start, daycare).amount })).toEqual(start)
    expect(did).toBe("changed Little Explorers Daycare: amount.")
    expect(figures(text)).toEqual(["$700.00"])
    expect(figures(edits(seeing, daycare, sent).text)).toEqual(["$700.00", "$650.00", "$650.00"])
  })
  it("changes it outright, and a rise counts from today again", () => {
    expect(due(edits(start, "Netflix", { amount: 22.99 }).h, "Netflix")[0]).toEqual(["2026-12-11", -2299])
    const rising = having(seeing, "Gym membership", { amount: { kind: "fixed", amount: $(100) }, rises: { rate: 0.1, from: d("2025-01-01") } }), grown = -due(rising, "Gym membership")[0]![1]
    const { h, text } = edits(rising, "Gym membership", { amount: 100 })
    expect(grown).toBeGreaterThan(10000)
    expect(item(h, "Gym membership").rises).toEqual({ rate: 0.1, from: today })
    expect(due(h, "Gym membership")[0]![1]).toBe(-10000)
    expect(text).toMatch(/It's \$100\.00 each time \(it was \$1\d\d\.\d\d\)\./)
  })
  it("puts one amount in place of the later ones", () => {
    const at = (on: string, amount: number) => ({ from: d(on), amount: $(amount) })
    expect(amountFrom({ kind: "fixed", amount: $(20) }, d("2025-01-01"), d("2025-01-01"), $(25))).toEqual({ kind: "fixed", amount: 2500 })
    expect(amountFrom({ kind: "steps", steps: [at("2025-01-01", 20), at("2027-06-01", 24)] }, d("2025-01-01"), d("2027-03-01"), $(22))).toEqual({ kind: "steps", steps: [at("2025-01-01", 20), at("2027-03-01", 22)] })
    expect(amountFrom({ kind: "steps", steps: [at("2027-06-01", 20)] }, d("2025-01-01"), d("2027-03-01"), $(22))).toEqual({ kind: "steps", steps: [at("2025-01-01", 20), at("2027-03-01", 22)] })
  })
  it("keeps the old amount from an earlier start sent along", () => {
    const later = having(start, "Netflix", { schedule: { ...monthly(1), start: d("2027-03-01") }, amount: { kind: "fixed", amount: $(6) } })
    expect(item(edits(later, "Netflix", { startDate: "2027-01-01", amount: 7, amountFrom: "2027-02-01" }).h, "Netflix").amount)
      .toEqual({ kind: "steps", steps: [{ from: d("2027-01-01"), amount: 600 }, { from: d("2027-02-01"), amount: 700 }] })
  })
  it("pauses and starts again", () => {
    const paused = edits(start, "Gym", { active: false })
    expect(due(paused.h, "Gym membership")).toEqual([])
    expect(paused.did).toBe("changed Gym membership: paused.")
    const back = edits(paused.h, "Gym", { active: true })
    expect(back.h).toEqual(start)
    expect(edits(back.h, "Gym", { active: true })).toMatchObject({ did: undefined, text: "Gym membership already is as asked. Nothing changed." })
  })
  it("gives other dates as the screen does, and what's paid stays paid", () => {
    const sent = { frequency: "monthly", startDate: "2026-12-05" }, { h, text } = edits(start, daycare, sent), was = item(start, daycare)
    const screen = Result.getOrThrow(rescheduled(start, was.id, { ...was.schedule, recurrence: { kind: "monthly", on: { kind: "day", day: 5 } }, start: d("2026-12-05") }, today))
    expect(h).toEqual(Result.getOrThrow(change(start, screen.command)))
    expect(due(h, daycare)[0]![0]).toBe("2027-01-05")
    expect(text).toContain("stays paid")
    expect(text).toContain("Next: Jan 5, 2027.")
    const ending = edits(h, daycare, { endDate: "2027-06-30" }).h
    expect(due(ending, daycare, 12)).toHaveLength(6)
    expect(item(edits(ending, daycare, { endDate: "none" }).h, daycare).schedule.end).toEqual({ kind: "never" })
  })
  it("changes both dates and amount in one go", () => {
    const { did, h } = edits(start, "Netflix", { startDate: "2027-01-20", frequency: "monthly", amount: 25, newName: "Films" })
    expect(did).toBe("changed Films: name, amount, dates.")
    expect(due(h, "Films").at(-1)).toEqual(["2027-05-20", -2500])
  })
  it("changes a pair of days", () => {
    const h = does(start, "add_scheduled_item", topUp).h, last = edits(h, "Savings top-up", { secondDay: "last" })
    expect(last.text).toContain("It repeats twice a month, the 1st and last day of the month.")
    expect(due(last.h, "Savings top-up", 2).map(([on]) => on)).toEqual(["2026-12-31", "2027-01-29", "2027-02-01"])
    const after = edits(last.h, "Savings top-up", { shift: "after", calendar: "bank" })
    expect(after.text).toContain("When a date lands on a weekend or a bank holiday, it moves to the business day after.")
    expect(after.text).toContain("Next: Jan 4, 2027")
    const keeps = edits(after.h, "Savings top-up", { shift: "keep" })
    expect(keeps.text).toContain("A date on a weekend or holiday stays where it is.")
    expect(keeps.text).toContain("Next: Jan 1, 2027")
    const days = (at: Household) => item(at, "Gym membership").schedule.recurrence, gym = edits(start, "Gym membership", { frequency: "twiceMonthly", startDate: "2027-01-20", secondDay: 5 }).h
    expect(days(gym)).toEqual({ kind: "twiceMonthly", first: { kind: "day", day: 5 }, second: { kind: "day", day: 20 } })
    // It started on the 20th, which stays.
    expect(days(edits(gym, "Gym membership", { secondDay: 10 }).h)).toEqual({ kind: "twiceMonthly", first: { kind: "day", day: 10 }, second: { kind: "day", day: 20 } })
    const pay = "Prairie Ridge Engineering", bank = edits(start, pay, { shift: "keep", calendar: "bank" }).h
    expect(item(bank, pay).schedule).toMatchObject({ shift: "keep", calendar: "bank" })
    expect(item(edits(bank, pay, { calendar: "payroll" }).h, pay).schedule.calendar).toBe("payroll")
  })
  it("changes name, account, category and words", () => {
    const { did, h } = edits(start, "Spotify", { newName: "Spotify Family", account: "Cashback Mastercard", category: "Subscriptions", matchText: ["Spotify", "SPOTIFY AB"] })
    expect(item(h, "Spotify Family")).toMatchObject({ flow: { kind: "expense", account: accountId(h, "Cashback Mastercard") }, matchText: ["spotify", "spotify ab"] })
    expect(did).toContain("changed Spotify Family: name")
    const pay = edits(start, "Prairie Ridge Engineering", { account: "High-Interest Savings" }).h
    expect(item(pay, "Prairie Ridge Engineering").flow).toEqual({ kind: "income", account: accountId(pay, "High-Interest Savings") })
    const cleared = edits(start, "Netflix", { matchText: [] })
    expect(item(cleared.h, "Netflix").matchText).toEqual([])
    expect(cleared.text).toContain("by amount and date")
  })
  it("moves one payment, and back", () => {
    const { did, h, text } = edits(start, "Netflix", { moveOne: { due: "2026-12-11", to: "2026-12-14" } })
    expect(due(h, "Netflix").slice(0, 2).map(([on]) => on)).toEqual(["2026-12-14", "2027-01-11"])
    expect(did).toBe("moved Netflix to Dec 14, 2026.")
    expect(text).toContain("The rest of its schedule is unchanged. moveOne with `to` 2026-12-11 puts it back.")
    const back = edits(h, "Netflix", { moveOne: { due: "2026-12-14", to: "2026-12-11" } })
    expect(back.h).toEqual(start)
    expect(back.did).toBe("put Netflix back on Dec 11, 2026.")
    expect(refused(start, "edit_scheduled_item", { name: "Netflix", moveOne: { due: "2026-12-12", to: "2026-12-14" } })).toContain("Netflix has no payment due Dec 12, 2026.")
    expect(refused(start, "edit_scheduled_item", { name: "Netflix", amount: 3, moveOne: { due: "2026-12-11", to: "2026-12-14" } })).toContain("`moveOne` goes on its own, with only `name`; this had amount.")
  })
  it("tells no figure that wasn't sent", () => {
    for (const { name } of start.scheduling.items.slice(0, 19)) {
      const { text } = call(start, "edit_scheduled_item", { name, newName: `${name} 2`, matchText: ["made up"] })
      expect(figures(text), text).toEqual([])
    }
  })
  const card = outlook(start, today).items.find((i) => i.source.kind === "cardPayment")!.name
  const rising = having(start, "Gym membership", { rises: { rate: 0.1, from: d("2026-01-01") } })
  const seasonal = having(start, "Gym membership", { amount: { kind: "seasonal", seasons: [{ fromMonth: 1, toMonth: 6, amount: $(60) }, { fromMonth: 7, toMonth: 12, amount: $(70) }] } })
  it.each<[Household, object, string]>([
    [start, { name: "Yacht club", amount: 10 }, "Nothing scheduled is called"],
    [start, { name: "s", amount: 10 }, "More than one item matches"],
    [start, { name: card, amount: 10 }, "worked out by the app"],
    [start, { name: "Prairie Ridge Engineering", amount: 10 }, "record a raise"],
    [start, { name: "Enmax", amount: 10 }, "from its bills"],
    [seasonal, { name: "Gym membership", amount: 10 }, "month of the year"],
    [seasonal, { name: "Gym membership", amount: 10, amountFrom: "2027-01-01" }, "month of the year"],
    [start, { name: "Bow Valley Health", amount: 10 }, "set dates"],
    [start, { name: "Netflix", amount: 0 }, "more than zero"],
    [start, { name: "Netflix", amountFrom: "2027-01-01" }, "needs the `amount`"],
    [start, { name: "Netflix", category: "Salary" }, "income category"],
    [start, { name: "Canada Child Benefit", category: "Groceries" }, "spending category"],
    [start, { name: "Savings", toAccount: "Everyday Chequing" }, "account it comes from"],
    [start, { name: "Netflix", toAccount: "Everyday Chequing" }, "isn't a transfer"],
    [start, { name: "Netflix", endDate: "2020-01-01" }, "before the start"],
    [start, { name: "Netflix", frequency: "monthly" }, "needs the `startDate`"],
    [start, { name: "Netflix", frequency: "daily", startDate: "2027-01-01" }, "`frequency` should be"],
    [start, { name: "Netflix", newName: "spotify" }, "already scheduled"],
    [rising, { name: "Gym membership", amount: 70, amountFrom: "2027-03-01" }, "rises each year"],
    [start, { name: "Netflix", startDate: "2027-02-30" }, "like 2026-12-15"],
    [start, { name: "Netflix", matchText: ["netflix", 3] }, "`matchText[1]` should be text"],
    [start, { name: "Gym membership", secondDay: 15 }, "`secondDay` is for an item paid twice a month"],
    [start, { name: "Gym membership", frequency: "monthly", startDate: "2027-01-01", secondDay: 15 }, "`secondDay` is only for twiceMonthly"],
    [start, { name: "Gym membership", calendar: "payroll" }, "`calendar` says whose holidays move a date"],
    // Neither of its days is the one it started on, so which to keep isn't known.
    [start, { name: "Prairie Ridge Engineering", secondDay: 20 }, "Prairie Ridge Engineering is paid the 15th and the last business day"]
  ])("refuses it (%#)", (h, sent, why) => { expect(refused(h, "edit_scheduled_item", sent)).toContain(why) })
})
