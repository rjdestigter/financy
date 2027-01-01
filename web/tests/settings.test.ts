import { Result } from "effect"
import { describe, expect, it } from "vitest"
import {
  accountRows, addAccount, addContribution, asksFor, balanceWords, cardNumbersIn, contributionsTo, deleteAccount, describeAccount, rateWords, setBalance, setCardNumbers, setImportKey, workedOutRate
} from "../src/application/accounts.ts"
import { alertToStart, canRunLow, forecastFor, lookAhead, warnBelow } from "../src/application/alerts.ts"
import { groupFrom, groupNamed, linksToSettings, pathTo, placesIn, settingsGroups, settingsPlaces, sharesHeading } from "../src/application/settings-groups.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type Account, balanceOn, findAccount, unsound } from "../src/contexts/ledger/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type AccountId, type Moment, Money } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, monthly, row, transfer } from "./support/build.ts"
import { homeWith } from "./support/budget.ts"

/* What Settings changes, on made-up households. */

let made = 0
const fresh = () => ({ now: 900_000_000 as Moment, id: () => `EEEEEEEE-0000-4000-9000-${String(++made).padStart(12, "0")}` })
const today = d("2026-12-07")
const after = (h: Household, dealing: ReturnType<typeof setImportKey>): Household => {
  const next = Result.getOrThrow(change(h, Result.getOrThrow(dealing).command))
  expect(unsound(next.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(next))).household).toEqual(next)
  return next
}
const says = (dealing: ReturnType<typeof setImportKey>): string => Result.match(dealing, { onFailure: ({ message }) => `No: ${message}`, onSuccess: (x) => x.says })

describe("finding one's way", () => {
  it("UB-46: every section is in one group, and every link in the app lands on the right one", () => {
    expect(settingsGroups.flatMap((g) => placesIn(g.id)).map((p) => p.id)).toEqual(settingsPlaces.map((p) => p.id))
    expect(new Set(settingsPlaces.map((p) => p.id)).size).toBe(settingsPlaces.length)
    expect(Object.fromEntries(Object.entries(linksToSettings).map(([link, place]) => [link, pathTo(place)]))).toEqual({
      firstAccount: "Settings › Accounts", accountRate: "Settings › Accounts", planAccounts: "Settings › Accounts", connectWealthsimple: "Settings › Accounts › Wealthsimple",
      editCategories: "Settings › Categories", provinceRules: "Settings › Where you live › Province",
      mortgageAssistant: "Settings › AI assistants › Connect an assistant", assistantsMenu: "Settings › AI assistants › Connect an assistant",
      privacyBack: "Settings › Privacy and data › Who can see your data", tradeAlerts: "Settings › Alerts and forecast › Low-balance alerts"
    })
    expect(settingsPlaces.filter((p) => sharesHeading(p.id)).map((p) => p.name)).toEqual(["Accounts", "Categories", "About Financy"])
  })
  it("UB-47: opens on the group that was last, and on the first without one", () => {
    expect([groupFrom("categories"), groupFrom(undefined), groupFrom("gone")]).toEqual(["categories", "accounts", "accounts"])
    expect(groupNamed("alerts").name).toBe("Alerts and forecast")
  })
})

const chequing = account("Everyday Chequing", 3000, "2026-12-01"), savings = account("Rainy Day", 12_000, "2026-12-01", { kind: "savings", rates: { expected: 0.0275 }, registration: "tfsa" })
const visa = account("Rewards Visa", -350, "2026-12-01", { kind: "creditCard", includeInCash: false, paidFrom: chequing.id, cardHabit: { kind: "payAsYouGo", lagDays: 2 } })
const cabin = account("Cabin", 200_000, "2026-12-01", { kind: "asset", includeInCash: false, rates: { expected: 0.02 } }), spare = account("Spare", 0, "2026-12-01")
const home = homeWith({
  accounts: [chequing, savings, visa, cabin, spare], categories: [], entries: [row(chequing, -50, "2026-12-03"), row(visa, -20, "2026-12-04")],
  items: [transfer("Rainy day", 200, monthly(1), chequing, savings), bill("Rent", 900, monthly(1), chequing)]
})
const now = (h: Household, a: Account): Account => findAccount(h.ledger, a.id)!

describe("accounts", () => {
  it("each has its tags and what's in it today; a debt shows what's owed", () => {
    expect(accountRows(home, today).map((r) => [r.account.name, ...r.tags.map((t) => t.text), r.shown / 100])).toEqual([
      ["Everyday Chequing", "Chequing", 2950], ["Rainy Day", "Savings", "TFSA", "2.75%", 12_000], ["Spare", "Chequing", 0], ["Cabin", "Home or other asset", "2%", 200_000], ["Rewards Visa", "Credit card", 370]
    ])
  })
  it("a name, a kind and what doesn't go with that kind", () => {
    expect(says(describeAccount(home, savings.id, { name: "  " }))).toBe("No: Give it a name.")
    const renamed = after(home, describeAccount(home, savings.id, { name: " Trip fund " }))
    expect([now(renamed, savings).name, says(describeAccount(home, savings.id, { name: " Trip fund " }))]).toEqual(["Trip fund", "Renamed Rainy Day to Trip fund."])
    const card = now(after(home, describeAccount(home, savings.id, { kind: "creditCard" })), savings)
    expect([card.registration, card.rates, card.includeInCash]).toEqual([undefined, undefined, false])
    expect(says(describeAccount(home, chequing.id, { kind: "investment" }))).toBe("No: Rewards Visa is paid from it, so it stays a bank account.")
  })
  it("a balance is known for a day, and today's follows it", () => {
    const h = after(home, setBalance(home, chequing.id, $(2000), today, today, fresh()))
    expect([balanceOn(h.ledger, chequing.id, today), now(h, chequing).known.day]).toEqual([$(2000), today])
    expect(balanceWords(now(h, visa)).hint).toBe("As your statement shows it; a minus sign means it's in credit. Last set Dec 1, 2026.")
  })
  it("says what a rate comes to, and what the range uses when nobody says", () => {
    expect(rateWords(savings, $(12_000))!.hint).toBe("Paid monthly, worked out on each day's balance. About $27.50 a month at today's balance.")
    expect(rateWords(cabin, $(200_000))!.hint).toContain("about $4,000 more a year")
    expect(rateWords(visa, $(-350))).toBeUndefined()
    expect([workedOutRate(cabin, "conservative"), workedOutRate(cabin, "optimistic")]).toEqual(["0%", "3%"])
  })
  it("the text its files go by, and the cards that pay from it", () => {
    const keyed = after(home, setImportKey(home, chequing.id, " cheq-0 "))
    expect(keyed.importing.links.find((l) => l.account === chequing.id)?.importKey).toBe("cheq-0")
    expect(after(keyed, setImportKey(keyed, chequing.id, " ")).importing.links.find((l) => l.account === chequing.id)?.importKey).toBeUndefined()
    expect(cardNumbersIn("1004,  7019 1004,")).toEqual(["1004", "7019"])
    expect(says(setCardNumbers(home, visa.id, "123", fresh()))).toBe("No: Type the last 4 digits of each card, with commas between them.")
    expect(says(setCardNumbers(home, visa.id, "1004, 7019", fresh()))).toBe("Saved the card numbers for Rewards Visa.")
    expect(after(home, setCardNumbers(home, visa.id, "1004, 7019", fresh())).importing.links.find((l) => l.account === visa.id)?.cardNumbers).toEqual(["1004", "7019"])
    expect([asksFor(home, visa).importKey, asksFor(home, cabin).importKey, asksFor(home, cabin).cardNumbers]).toEqual([true, false, false])
  })
  it("one is added, filled in and deleted; one that's used stays", () => {
    const added = Result.getOrThrow(addAccount(home, today, fresh())), h = after(home, Result.succeed(added))
    expect(findAccount(h.ledger, added.account)).toMatchObject({ name: "New account", kind: "chequing", waitingForBalance: true })
    expect(after(h, deleteAccount(h, added.account)).ledger).toEqual(home.ledger)
    expect([chequing, visa, spare].map((a) => says(deleteAccount(home, a.id)))).toEqual([
      "No: This account has transactions or scheduled items.", "No: This account has transactions or scheduled items.", "Deleted Spare."
    ])
    const paidFrom: Household = after(home, describeAccount(home, visa.id, { paidFrom: spare.id }))
    expect(says(deleteAccount(paidFrom, spare.id))).toBe("No: Rewards Visa is paid from this account.")
    // Rules for that account alone would never fit again.
    const rule = { id: "00000000-0000-4000-8000-0000000000A1", contains: ["corner"], isTransfer: false, renameTo: "Corner store" } as unknown as Household["importing"]["payeeRules"][number], ruled: Household = { ...home, importing: { ...home.importing, payeeRules: [rule, { ...rule, id: "00000000-0000-4000-8000-0000000000A2" as typeof rule.id, accountID: spare.id }] } }
    expect([says(deleteAccount(ruled, spare.id)), after(ruled, deleteAccount(ruled, spare.id)).importing.payeeRules]).toEqual(["Deleted Spare, with 1 payee rule that only looked at it.", [rule]])
    expect(says(deleteAccount(home, "gone" as AccountId))).toBe("No: That account isn't there any more.")
  })
  it("what goes in on schedule, and one more", () => {
    expect(contributionsTo(home, savings.id).map((c) => [c.item.name, c.says, c.amount])).toEqual([["Rainy day", "Monthly on the 1st from Everyday Chequing", $(200)]])
    const added = Result.getOrThrow(addContribution(home, savings.id, today, fresh())), h = after(home, Result.succeed(added))
    expect(contributionsTo(h, savings.id).at(-1)).toMatchObject({ item: { id: added.item, name: "Rainy Day contribution" }, amount: Money.zero })
  })
})

describe("alerts and how far ahead", () => {
  it("warns below an amount, for chequing and savings", () => {
    expect(canRunLow(home).map((a) => a.name)).toEqual(["Everyday Chequing", "Rainy Day", "Spare"])
    const h = after(home, warnBelow(home, chequing.id, alertToStart))
    expect([now(h, chequing).lowBalanceAlert, says(warnBelow(home, chequing.id, alertToStart))]).toEqual([$(250), "Overview warns you when Everyday Chequing is expected to drop below $250.00."])
    expect(now(after(h, warnBelow(h, chequing.id, undefined)), chequing).lowBalanceAlert).toBeUndefined()
  })
  it("looks no nearer and no further than it can", () => {
    expect([14, 15, 400].map((n) => after(home, lookAhead(home, n)).preferences.lookAheadDays)).toEqual([14, 15, 180])
    expect([1, 12, 99].map((n) => after(home, forecastFor(home, n)).preferences.projectionMonths)).toEqual([3, 12, 36])
  })
})
