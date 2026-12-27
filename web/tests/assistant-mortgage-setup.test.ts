import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { householdForecast } from "../src/application/household-forecast.ts"
import { regularItems } from "../src/application/regular-items.ts"
import { businessCalendar } from "../src/contexts/calendar/index.ts"
import { change, type Household, newHousehold } from "../src/contexts/household/index.ts"
import { type Account, type Entry, findAccount, register, unsound } from "../src/contexts/ledger/index.ts"
import { payoffSchedule } from "../src/contexts/mortgage/index.ts"
import { occurrences } from "../src/contexts/scheduling/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { Days, Money } from "../src/shared-kernel/index.ts"
import { allowing, call, shown } from "./support/assistant.ts"
import { $, account, d, ledger, row } from "./support/build.ts"

/* A mortgage from the statement an assistant read. The lender, the payees and every figure are made up. */

const today = "2026-12-07"
let ids = 0
const chequing = account("Everyday Chequing", 9000, "2026-12-06"), savings = account("Rainy Day Savings", 5000, "2026-12-06", { kind: "savings" }), visa = account("Rewards Visa", -100, "2026-12-06", { kind: "creditCard", includeInCash: false })
const seen = (day: string, payee: string, dollars: number): Entry =>
  ({ ...row(chequing, dollars, day, undefined, undefined, { bank: { fingerprint: `${day}|${payee}`, description: payee }, needsReview: true }), payee }) as Entry
const each = (payee: string, dollars: number, day: number, months: ReadonlyArray<number>): ReadonlyArray<Entry> => months.map((m) => seen(Days.toIso(Days.day(2026, m, day)), payee, dollars))
const toDecember = [6, 7, 8, 9, 10, 11, 12]

/** Half a year of statements: pay, the mortgage's payment on the 1st, and condo fees. */
const home = (more: { readonly accounts?: ReadonlyArray<Account>; readonly entries?: ReadonlyArray<Entry> } = {}): Household => {
  const h = newHousehold("AB", () => `ABCDEFAB-0000-4000-B000-${String(++ids).padStart(12, "0")}`)
  const entries = [
    ...each("PAYROLL HARBOUR DESIGN", 3400, 15, toDecember.slice(0, 6)), ...each("MORTGAGE PAYMENT NORTHSTAR TRUST", -1650, 1, toDecember), ...each("CONDO FEES GLENVIEW", -410, 5, toDecember), ...(more.entries ?? [])
  ]
  return { ...h, ledger: { ...ledger([chequing, savings, visa, ...(more.accounts ?? [])], entries), categories: h.ledger.categories } }
}
/** $240,000 owed at the end of November at 4.5%, paid $1,650 on the 1st of each month, $200 of it property tax. */
const statement = {
  balance: 240_000, balanceDate: "2026-11-30", interestRate: 4.5, payment: 1650, propertyTax: 200, frequency: "monthly", paymentDate: "2027-01-01", paymentDescription: "MORTGAGE PAYMENT",
  originalAmount: 300_000, term: "5-year fixed", termStart: "2024-06-01", renewalDate: "2029-06-01"
}
const unworded = { ...statement, paymentDescription: undefined }

const setUp = (h: Household, sent: object = statement) => {
  const done = call(h, "set_up_mortgage", sent, today)
  expect(done.ok, done.text).toBe(true)
  expect(unsound(done.h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(done.h))).household).toEqual(done.h)
  return { ...done, m: done.h.mortgage! }
}
const refused = (h: Household, sent: object): string => {
  const { ok, text } = call(h, "set_up_mortgage", sent, today)
  expect(ok, text).toBe(false)
  expect(text).toMatch(/Nothing was set up\.$/)
  return text
}
const tiedIn = (h: Household) => register(h.ledger).filter((r) => r.account === chequing.id && r.posting.settles?.item === h.mortgage!.paymentRuleID)
const finds = (h: Household, name: string): boolean => regularItems(h).some((i) => i.name.toLowerCase().startsWith(name))
/** The mortgage payments the forecast still expects to leave chequing. */
const coming = (h: Household) => householdForecast(h, d(today), { through: d("2027-03-07") }).items.filter((i) => i.account === chequing.id && i.amount === -$(1650)).map((i) => [i.name, Days.toIso(i.day)])

describe("a mortgage from its statement", () => {
  it("PT-79: has its account, and the payments that are here", () => {
    const before = home()
    expect(finds(before, "mortgage")).toBe(true)
    const { did, h, m, text } = setUp(before), its = findAccount(h.ledger, m.accountID)!
    expect([its.name, its.kind, its.known.amount, findAccount(h.ledger, m.payFromAccountID)?.name]).toEqual(["Mortgage", "mortgage", -$(240_000), "Everyday Chequing"])
    // Interest counts from a payment, so what's owed at the end of November is what was left after the 1st's.
    expect([m.balance, m.balanceDate, its.known.day, m.balanceKnown]).toEqual([$(240_000), d("2026-11-01"), d("2026-11-01"), d("2026-11-30")])
    expect(m).toMatchObject({ annualRate: 0.045, compounding: "semiAnnual", originalAmount: $(300_000), termName: "5-year fixed", termStart: d("2024-06-01"), renewalDate: d("2029-06-01"), paymentMatchText: ["mortgage payment"] })
    expect(m.paymentSchedule.recurrence).toEqual({ kind: "monthly", on: { kind: "day", day: 1 } })
    expect(m.payments).toMatchObject([{ amount: $(1650), taxPortion: $(200) }])

    const paid = tiedIn(h)
    expect(paid).toHaveLength(7)
    expect(new Set(paid.map((r) => r.posting.settles!.nominal)).size).toBe(7)
    for (const r of paid) {
      expect([r.isMove, r.posting.needsReview, Money.sum(r.parts.map((p) => p.amount))]).toEqual([true, undefined, -$(1650)])
      expect(r.parts.map((p) => p.line?.name)).toEqual(["Interest", "Principal", "Property tax"])
      expect(r.parts[2]!.amount).toBe(-$(200))
    }
    expect([finds(h, "mortgage"), finds(h, "condo")]).toEqual([false, true])
    expect(coming(h)).toEqual([["Mortgage payment", "2027-01-01"], ["Mortgage payment", "2027-02-01"], ["Mortgage payment", "2027-03-01"]])

    const next = payoffSchedule(m, businessCalendar(h.daysOff)).rows.find((r) => r.kind === "regular" && r.day >= d(today))!
    expect([next.day, next.interest + next.principal]).toEqual([d("2027-01-01"), $(1450)])
    expect(next.interest).toBeGreaterThan($(850))
    expect(next.interest).toBeLessThan($(950))
    const [what, end, where, rest] = text.split("\n")
    expect(what).toBe("Set up the mortgage: $240,000.00 owed as of Nov 1, 2026, at 4.5% fixed (compounded twice a year), with a payment of $1,650.00 ($200.00 of it property tax), monthly on the 1st, from Everyday Chequing. The balance is held as of the last payment before the statement's date, since interest is counted from a payment day.")
    expect(end).toBe(`At that payment and rate it's paid off in ${Days.wholeMonthYear(payoffSchedule(m, businessCalendar(h.daysOff)).payoffDay!)}. Hold that against the time left on the statement, if it shows one. The payment on Jan 1, 2027 works out to ${Money.formatMoney(next.interest)} interest and ${Money.formatMoney(next.principal)} principal, with $200.00 property tax.`)
    expect(where).toBe("Made the account Mortgage for it. 7 payments already in the statements are tied to it and split into interest, principal and property tax.")
    expect(rest).toBe("The person can change any of it on the app's Mortgage screen, and plan extra payments there.")
    expect(did).toBe("set up your mortgage from its statement: $240,000.00 owed, $1,650.00 monthly on the 1st from Everyday Chequing.")
    expect(call(h, "get_setup_status").text).toContain("A mortgage is set up.")

    const again = call(h, "set_up_mortgage", statement, today)
    expect([again.ok, again.text]).toEqual([false, expect.stringMatching(/^A mortgage is already set up in the app \(Mortgage\), and it holds one\. .* Nothing was changed\.$/)])
  })

  it("PT-80: takes the place of what was scheduled for the same payment", () => {
    const { h } = call(home(), "schedule_regular_items", { items: ["mortgage payment northstar trust", "condo fees glenview"] }, today), was = h.scheduling.items.find((i) => i.name.toLowerCase().startsWith("mortgage"))!
    expect(h.scheduling.items).toHaveLength(2)
    const done = setUp(h, unworded)
    expect(done.h.scheduling.items.map((i) => i.name)).not.toContain(was.name)
    expect(done.h.scheduling.items).toHaveLength(1)
    expect(tiedIn(done.h)).toHaveLength(7)
    expect(was.matchText.length).toBeGreaterThan(0)
    expect(done.m.paymentMatchText).toEqual(was.matchText)
    expect(done.text).toContain(`${was.name}, scheduled for the same amount from Everyday Chequing, was this payment: it's replaced by the mortgage's own, so it isn't counted twice.`)
    expect(done.did).toContain(`in place of the scheduled ${was.name}.`)
    expect(coming(done.h).filter(([, day]) => day === "2027-01-01")).toEqual([["Mortgage payment", "2027-01-01"]])
    // Something else of the same amount, as often, stays when it reads another way.
    const lease = call(home({ entries: each("STORAGE LEASE DOCKSIDE", -1650, 1, toDecember) }), "schedule_regular_items", { items: ["storage lease dockside"] }, today).h, apart = setUp(lease)
    expect(apart.h.scheduling.items).toEqual(lease.scheduling.items)
    expect(tiedIn(apart.h).map((r) => r.payee)).toEqual(Array(7).fill("MORTGAGE PAYMENT NORTHSTAR TRUST"))
  })

  it("without its words, takes only the exact amount within three days", () => {
    const { h } = setUp(home({ entries: [seen("2026-10-09", "TRANSFER TO A FRIEND", -1650), seen("2026-11-03", "SOMETHING ELSE", -1649)] }), unworded)
    expect(tiedIn(h).map((r) => r.payee)).toEqual(Array(7).fill("MORTGAGE PAYMENT NORTHSTAR TRUST"))
  })

  it("leaves lines that someone wrote, and joins the mortgage's own side", () => {
    const loan = account("Home Loan", 0, "2026-01-01", { kind: "mortgage", includeInCash: false }), arrived = { ...row(loan, 1650, "2026-12-01", undefined, undefined, { bank: { fingerprint: "in", description: "PAYMENT" } }), payee: "PAYMENT", isMove: true, postings: [
      { to: "account", account: loan.id, amount: $(1650), row: "00000000-0000-4000-9000-000000990001", bank: { fingerprint: "in", description: "PAYMENT" } }, { to: "transit", amount: -$(1650) }
    ] } as unknown as Entry
    const start = home({ accounts: [loan], entries: [arrived] }), first = register(start.ledger).find((r) => r.payee.startsWith("MORTGAGE"))!
    const theirs = register(start.ledger).filter((r) => r.row === first.row || r.day === d("2026-12-01") && r.payee.startsWith("MORTGAGE"))
    const written = theirs.reduce((h, r) => Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "fileRow", payee: r.payee, memo: "", ...splitting(r.row) } as never })), start), { h } = setUp(written)
    for (const r of theirs) {
      const now = tiedIn(h).find((x) => x.row === r.row)!
      expect([now.parts.map((p) => p.line?.name), now.isMove]).toEqual([["Mine", "Other"], true])
    }
    const december = tiedIn(h).find((r) => r.day === d("2026-12-01"))!
    expect(register(h.ledger).filter((r) => r.entry === december.entry).map((r) => r.account)).toEqual([chequing.id, loan.id])
  })
  const splitting = (r: string) => ({
    row: r, parts: [["Mine", 1000], ["Other", 650]].map(([name, amount], i) => ({ amount: -$(amount as number), line: { id: `00000000-0000-4000-9000-00000098000${i}`, name } }))
  })

  it("every two weeks, on a variable rate, on an account that's there", () => {
    const loan = account("Home Loan", 0, "2026-01-01", { kind: "mortgage", includeInCash: false })
    const { h, m, text } = setUp(home({ accounts: [loan] }), { balance: 240_000, balanceDate: "2026-11-30", interestRate: "4.5%", rateType: "variable", payment: 800, frequency: "everyTwoWeeks", paymentDate: "2026-12-11" })
    expect([m.accountID, findAccount(h.ledger, loan.id)!.known.amount, m.compounding, m.balanceDate]).toEqual([loan.id, -$(240_000), "monthly", d("2026-11-27")])
    expect(occurrences(m.paymentSchedule, d("2026-11-01"), d("2026-12-31"), businessCalendar(h.daysOff)).map((o) => Days.toIso(o.actual))).toEqual(["2026-11-13", "2026-11-27", "2026-12-11", "2026-12-25"])
    expect(m.paymentSchedule.start).toBe(d("2025-11-30"))
    expect(m).toMatchObject({ originalAmount: $(240_000), termName: "" })
    expect(m).not.toHaveProperty("renewalDate")
    for (const said of ["variable (compounded monthly)", "every two weeks on Fridays, from Everyday Chequing", "It's on the account Home Loan, which was already there.",
      "Not given, and theirs to fill in there: the original amount (what's owed now stands in for it); the renewal date; how the payment reads on the bank statement."]) expect(text).toContain(said)
  })

  it("twice a month, and weekly", () => {
    const { h, m } = setUp(home(), { balance: 240_000, balanceDate: "2026-12-03", interestRate: 4.5, payment: 825, frequency: "twiceMonthly", paymentDate: "2026-12-15", secondDayOfMonth: 1, name: "Northstar mortgage" })
    expect(m.paymentSchedule.recurrence).toEqual({ kind: "twiceMonthly", first: { kind: "day", day: 1 }, second: { kind: "day", day: 15 } })
    expect([m.balanceDate, findAccount(h.ledger, m.accountID)!.name]).toEqual([d("2026-12-01"), "Northstar mortgage"])
    expect(setUp(home(), { ...statement, frequency: "weekly", payment: 420 }).text).toContain("weekly on Fridays")
  })
})

describe("a newer balance on its account", () => {
  const held = (dollars: number) => home({ accounts: [account("Mortgage", dollars, "2026-12-05", { kind: "mortgage", includeInCash: false })] })

  it("stays, and is only told with reading on", () => {
    const { did, h, m, text } = setUp(held(-239_500)), its = findAccount(h.ledger, m.accountID)!
    expect([its.known.amount, its.known.day, m.balance, m.balanceDate, m.balanceKnown]).toEqual([-$(239_500), d("2026-12-05"), $(239_500), d("2026-12-01"), d("2026-12-05")])
    expect(text).toContain("Mortgage already showed a newer balance than the statement's, as of Dec 5, 2026, and that one was kept")
    expect(text).toContain("Let assistants see balances, transactions and the budget")
    expect(text).toContain("4.5% fixed")
    for (const hidden of ["239,500", "owed as of", "paid off in", "interest and"]) expect(text).not.toContain(hidden)
    expect(did).toContain("$239,500.00 owed")
    const told = setUp(allowing(held(-239_500), { reading: true })).text
    for (const said of ["$239,500.00 owed as of Dec 1, 2026", "paid off in", "interest and"]) expect(told).toContain(said)
  })

  it("that the payment wouldn't cover the interest on is refused without saying what it is", () => {
    const text = refused(held(-400_000), statement)
    expect(text).toContain("Mortgage already shows a newer balance than the statement's, as of Dec 5, 2026")
    expect(text).not.toContain("400,000")
  })
  it("of nothing owed isn't put back to what was", () => {
    const text = refused(held(0), statement)
    expect(text).toContain("Mortgage already shows a newer balance than the statement's, as of Dec 5, 2026, and by that one there's no mortgage to set up.")
    expect(text).not.toContain("$")
  })
})

describe("what was misread", () => {
  it.each<[object, string]>([
    [{ payment: 1050 }, "and the payment of $1,050.00, less $200.00 of property tax, doesn't cover that, so nothing would ever be paid off."], [{ interestRate: 9.5 }, "It doesn't work out: at 9.5% on $240,000.00 owed, each payment has about"],
    [{ interestRate: 45 }, "A rate of 45% doesn't look like a mortgage's."], [{ interestRate: 0.045 }, "4.29 for 4.29%"], [{ interestRate: true }, "`interestRate`: 4.29 for 4.29%."], [{ balance: 0 }, "It needs what's owed, in `balance`"],
    [{ balanceDate: "2027-11-30" }, "which hasn't come yet (today is Dec 7, 2026)"], [{ balanceDate: "30/11/2026" }, "a date like"], [{ balanceDate: undefined }, "It needs the day the balance is as of"],
    [{ frequency: "fortnightly" }, "`frequency` should be one of monthly, twiceMonthly, everyTwoWeeks, weekly."], [{ frequency: "twiceMonthly" }, "`secondDayOfMonth` (1 to 31)"], [{ frequency: "twiceMonthly", secondDayOfMonth: 1 }, "`secondDayOfMonth` (1 to 31)"],
    [{ paymentDate: "2029-01-01" }, "is more than a year from the balance's date (2026-11-30)"], [{ propertyTax: 1650 }, "less than the payment"], [{ propertyTax: -1 }, "zero or more"], [{ originalAmount: 200_000 }, "can't be less than what's owed"],
    [{ renewalDate: "2024-06-01" }, "it comes after the term's start"], [{ renewalDate: "2026-11-01", termStart: undefined }, "it comes after the balance's date"], [{ termStart: "2027-01-01" }, "is after the balance's date"], [{ rateType: "open" }, "`rateType` should be fixed or variable."],
    [{ payFrom: "Rewards Visa" }, "No bank account is called “Rewards Visa”. The payment can come out of: Everyday Chequing, Rainy Day Savings."], [{ name: "Rainy Day Savings" }, "Rainy Day Savings is savings in the app, not a mortgage."]
  ])("is refused: %j", (more, says) => expect(refused(home(), { ...statement, ...more })).toContain(says))

  it("asks which account pays when there are two", () => {
    const joint = account("Joint Chequing", 1000, "2026-12-01"), two = home({ accounts: [joint] })
    expect(refused(two, statement)).toContain("Say which account the payment comes out of, in `payFrom`: Everyday Chequing, Rainy Day Savings, Joint Chequing.")
    const { h, m } = setUp(two, { ...statement, payFrom: "joint chequing" })
    expect([m.payFromAccountID, tiedIn(h)]).toEqual([joint.id, []])
  })
  it("needs a bank account to pay it from", () => {
    const h = home()
    expect(refused({ ...h, ledger: { ...ledger([visa]), categories: h.ledger.categories } }, statement)).toContain("The app has no bank account for the payment to come out of yet. Add that account's statement first (add_statement")
  })
  it("shows it afterwards", () => {
    expect(shown(allowing(setUp(home()).h, { reading: true }), "get_mortgage")).toMatchObject({ account: "Mortgage", rate: { yearly: 0.045 } })
  })
})
