import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { importFiles } from "../src/application/import-file.ts"
import { regularItems, scheduleRegular } from "../src/application/regular-items.ts"
import { businessCalendar } from "../src/contexts/calendar/index.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type Account, accountPostings, balanceOn, type Entry, register, unsound } from "../src/contexts/ledger/index.ts"
import { isEverydaySpending, isSure, type RegularItem, yearly } from "../src/contexts/regularity/index.ts"
import { occurrences, type Schedule, scheduleLabel } from "../src/contexts/scheduling/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type Day, Days, type Moment } from "../src/shared-kernel/index.ts"
import { $, account, bill, d, ledger, monthly as each } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* Finding what repeats, as the Mac app's own checks have it. Every payee and amount is made up. */

let made = 0
const id = () => `DDDDDDDD-0000-4000-9000-${String(++made).padStart(12, "0")}`
const fresh = () => ({ now: 900_000_000 as Moment, id })
const iso = Days.toIso

type Row = readonly [on: Account, day: string, payee: string, dollars: number]
const chequing = account("Everyday Chequing", 0, "2026-01-01"), visa = account("Rewards Visa", 0, "2026-01-01", { kind: "creditCard" }), savings = account("Rainy Day Savings", 0, "2026-01-01", { kind: "savings" })
const entry = ([on, day, payee, dollars]: Row): Entry => ({
  kind: "recorded", id: id() as never, day: d(day), payee, memo: "", isMove: false,
  postings: [{ to: "account", account: on.id, amount: $(dollars), row: id() as never, needsReview: true, bank: { description: payee } }, { to: "unfiled", amount: $(-dollars) }]
})
/** A household with a chequing account, a card and savings, whose statements run to early December. */
const home = (rows: ReadonlyArray<Row>, more: ReadonlyArray<Account> = []): Household => {
  const { mortgage: _, retirement: __, ...h } = demo(), accounts = [chequing, visa, savings, ...more]
  const ends = accounts.map((a): Row => [a, "2026-12-04", `ONE-OFF PURCHASE ${a.name}`, -1])
  return {
    ...h, ledger: { ...ledger(accounts, [...ends, ...rows].map(entry)), categories: h.ledger.categories }, scheduling: { items: [] }, payroll: {}, budget: { plans: [] }, billing: [], purchases: {},
    importing: { links: accounts.map((a, i) => ({ account: a.id, importKey: `KEY-${i}` })), payeeRules: [], history: [] }
  }
}
const pad = (n: number) => String(n).padStart(2, "0")
const monthly = (on: Account, payee: string, dollars: number, day: number, from: number, through: number): ReadonlyArray<Row> =>
  Array.from({ length: through - from + 1 }, (_, i): Row => [on, `2026-${pad(from + i)}-${pad(day)}`, payee, dollars])
const every = (n: number, days: number, from: string, make: (i: number) => readonly [Account, string, number]): ReadonlyArray<Row> =>
  Array.from({ length: n }, (_, i): Row => { const [on, payee, dollars] = make(i); return [on, iso(Days.addDays(d(from), i * days)), payee, dollars] })
const onDays = (on: Account, payee: string, dollars: number, ...days: ReadonlyArray<string>): ReadonlyArray<Row> => days.map((day): Row => [on, day, payee, dollars])

const found = (h: Household, name = ""): ReadonlyArray<RegularItem> => regularItems(h).filter((i) => i.name.toLowerCase().startsWith(name.toLowerCase()))
const label = (h: Household, name: string) => found(h, name).map((i) => scheduleLabel(i.schedule)).join(" / ")
const scheduled = (h: Household, item: RegularItem): Household => {
  const after = Result.getOrThrow(change(h, scheduleRegular(h, item, fresh()).command))
  expect(unsound(after.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(after))).household).toEqual(after)
  for (const { id } of h.ledger.accounts) expect(balanceOn(after.ledger, id, d("2026-12-07"))).toBe(balanceOn(h.ledger, id, d("2026-12-07")))
  return after
}
/** The rows of its last scheduled item, with the date each is for. */
const tied = (h: Household) => register(h.ledger).filter((r) => r.posting.settles?.item === h.scheduling.items.at(-1)!.id)
const bringIn = (h: Household, today: string, ...rows: ReadonlyArray<readonly [key: number, day: string, payee: string, dollars: number]>) => {
  const text = `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n${rows.map(([key, day, payee, n]) =>
    `"KEY-${key}",${day.slice(5, 7)}/${day.slice(8)}/${day.slice(0, 4)},"${payee}",,${n < 0 ? -n : ""},${n > 0 ? n : ""},`).join("\n")}\n`
  return Result.getOrThrow(change(h, importFiles(h, [{ name: "december.csv", text }], d(today), fresh()).command))
}

describe("what repeats", () => {
  it("IM-101: the sample household's transactions give its schedule back, and no store", () => {
    const h = demo(), today = d("2026-12-07"), calendar = businessCalendar(h.daysOff)
    const { mortgage: _, ...rest } = h, had = h.scheduling.items.filter((i) => !i.isEstimate && !i.name.startsWith("Extra spending"))
    expect(had).toHaveLength(18)
    const bare: Household = { ...rest, scheduling: { items: [] }, billing: [], ledger: { ...h.ledger, entries: h.ledger.entries.map((e) => (e.kind !== "recorded" ? e
      // Without what was said of it: one seen on its own side only isn't known as a move.
      : { ...e, isMove: accountPostings(e).length > 1, postings: e.postings.map((p) => {
        if (p.to !== "account") return p.to === "transit" ? { to: "unfiled" as const, amount: p.amount } : p
        const { settles: _, ...own } = p
        return own
      }) })) } }
    const items = regularItems(bare), dates = (s: Schedule) => occurrences(s, today, Days.addDays(today, 365), calendar).map((o) => iso(o.actual))
    const its = had.map((x) => items.find((i) => (i.flow.kind === "transfer" ? i.flow.from : i.flow.account) === (x.flow.kind === "transfer" ? x.flow.from : x.flow.account) && i.name.toLowerCase().startsWith(x.name.toLowerCase())))
    had.forEach((x, i) => {
      const item = its[i]
      expect(item, x.name).toBeDefined()
      expect([x.name, dates(item!.schedule)]).toEqual([x.name, dates(x.schedule)])
      expect(isSure(item!) && item!.rows.length >= 20, x.name).toBe(true)
      if (x.amount.kind === "fixed" && x.amount.amount > 0 && !h.billing.some((b) => b.item === x.id && b.template)) expect([x.name, item!.amount, item!.varies]).toEqual([x.name, x.amount.amount, false])
      if (x.amount.kind === "seasonal") expect(item!.varies).toBe(true)
    })
    const others = items.filter((i) => !its.includes(i))
    expect(others.filter(isSure).map((i) => i.name)).toEqual(["Mortgage payment"])
    expect(others.filter((i) => !isSure(i)).every((i) => i.schedule.recurrence.kind === "yearly" && i.rows.length === 2)).toBe(true)
    expect(items.slice(0, 3).map((i) => i.flow.kind)).toEqual(["income", "income", "income"])
  })

  it("IM-102: dates that keep to a schedule, allowing for weekends, holidays and a bank that's late", () => {
    const h = home([
      ...every(8, 7, "2026-10-09", () => [chequing, "ALLOWANCE TO SAM", -20]),
      ...["01-09", "01-23", "02-06", "02-20", "03-06", "03-20", "04-02", "04-17", "05-01"].map((day): Row => [chequing, `2026-${day}`, `PAYROLL DEPOSIT NORTHWIND LOGISTICS 00${day.slice(3)}417`, 2480.12]),
      ...every(15, 14, "2026-05-15", (i) => [chequing, `PAYROLL DEPOSIT NORTHWIND LOGISTICS 00${i + 1}93`, 2480.12]),
      ...onDays(chequing, "RENT MAPLE COURT", -1650, "2026-06-15", "2026-07-15", "2026-08-17", "2026-09-15", "2026-10-15", "2026-11-16"),
      ...onDays(visa, "STREAMING CO 866-555-0100", -16.99, "2026-06-11", "2026-07-12", "2026-08-11", "2026-09-13", "2026-10-11", "2026-11-11"),
      ...onDays(chequing, "MONTHLY PLAN FEE", -4, "2026-05-31", "2026-06-30", "2026-07-31", "2026-08-31", "2026-09-30", "2026-10-31", "2026-11-30"),
      ...onDays(chequing, "DIRECT DEPOSIT HARBOUR CLINIC", 1840.55, "2026-07-15", "2026-07-31", "2026-08-14", "2026-08-31", "2026-09-15", "2026-09-30", "2026-10-15", "2026-10-30", "2026-11-13", "2026-11-30"),
      ...every(8, 28, "2026-04-21", () => [visa, "DOG GROOMING SALON", -85]),
      ...onDays(chequing, "HOME INSURANCE PREMIUM", -1284, "2024-03-10", "2025-03-10", "2026-03-10")
    ])
    expect(Object.fromEntries(["Allowance", "Northwind", "Rent", "Streaming", "Monthly Plan Fee", "Harbour", "Dog Grooming", "Home Insurance"].map((n) => [n, label(h, n)]))).toEqual({
      Allowance: "Weekly on Fri", Northwind: "Every 2 weeks on Fri · business day before if needed", Rent: "Monthly on the 15th · business day after if needed", Streaming: "Monthly on the 11th",
      "Monthly Plan Fee": "Monthly on the last day of the month", Harbour: "Twice a month, the 15th and last day of the month · business day before if needed",
      "Dog Grooming": "Every 4 weeks on Tue", "Home Insurance": "Yearly on Mar 10th"
    })
    const [pay] = found(h, "Northwind"), [streaming] = found(h, "Streaming")
    expect([pay!.name, pay!.matchText, pay!.flow.kind, pay!.amount, pay!.varies, pay!.rows.length, yearly(pay!)]).toEqual(["Northwind Logistics", ["payroll deposit northwind logistics"], "income", 248_012, false, 24, 248_012 * 26])
    expect([streaming!.name, streaming!.matchText, streaming!.flow]).toEqual(["Streaming Co", ["streaming co"], { kind: "expense", account: visa.id }])
    expect([found(h).length, found(h)[2]!.name]).toEqual([8, "Rent Maple Court"])
  })

  it("the first one seen can be the one a holiday moved", () => {
    const h = home(onDays(chequing, "DIRECT DEPOSIT LAKESIDE DENTAL", 1500, "2026-12-24", "2027-01-08", "2027-01-22")), [pay] = found(h, "Lakeside")
    expect([label(h, "Lakeside"), iso(pay!.schedule.start), pay!.rows.length]).toEqual(["Every 2 weeks on Fri · business day before if needed", "2026-12-25", 3])
    expect(tied(scheduled(h, pay!)).map((r) => iso(r.posting.settles!.nominal!)).toSorted()).toEqual(["2026-12-25", "2027-01-08", "2027-01-22"])
  })

  it("IM-103: not shopping on no set day, nor what stopped, nor what's been seen too little to tell", () => {
    const rows: ReadonlyArray<Row> = [
      ...Array.from({ length: 40 }, (_, i): Row => [visa, iso(Days.addDays(d("2026-01-02"), (i * i * 7 + i * 3) % 330)), `CORNER GROCER #${1000 + i % 3}`, -(20 + (i * 37) % 90)]),
      ...Array.from({ length: 120 }, (_, i) => i).filter((i) => i % 7 < 5 && i % 3 !== 0).map((i): Row => [visa, iso(Days.addDays(d("2026-06-01"), i)), "COFFEE SHOP", -4.5]),
      ...onDays(visa, "NOODLE HOUSE", -32.4, "2026-08-10", "2026-09-12", "2026-10-09"), ...monthly(visa, "OLD MAGAZINE", -9.99, 5, 1, 5),
      [chequing, "2026-11-03", "FURNITURE BARN", -1234.56], [chequing, "2026-10-20", "CITY HYDRO", -96.1], [chequing, "2026-11-20", "CITY HYDRO", -112.45]
    ]
    expect(found(home(rows)).map((i) => i.name)).toEqual([])
    const twice = home([...rows, ...monthly(chequing, "PARKING PASS", -75, 3, 10, 11)])
    expect([found(twice, "Parking").map(isSure), label(twice, "Parking")]).toEqual([[false], "Monthly on the 3rd"])
    expect(found(home([...rows, [chequing, "2026-09-21", "CITY HYDRO", -88.02]]), "City Hydro").map((i) => [i.varies, i.amount, isSure(i)])).toEqual([[true, 9_610, true]])
  })

  it("IM-104: two things of one payee, or one whose price went up", () => {
    const h = home([
      ...monthly(visa, "APP STORE BILL", -3.99, 5, 5, 11), ...monthly(visa, "APP STORE BILL", -14.99, 20, 5, 11),
      ...monthly(visa, "STREAMING CO", -16.99, 11, 3, 8), ...monthly(visa, "STREAMING CO", -18.99, 11, 9, 11),
      ...monthly(visa, "CLOUD BACKUP", -5, 8, 5, 10), [visa, "2026-11-08", "CLOUD BACKUP", -6],
      ...[80, 110, 95, 100, 100, 100, 100, 100, 100].map((n, i): Row => [chequing, `2026-${pad(i + 3)}-22`, "PRAIRIE GAS", -n]),
      [visa, "2026-05-14", "IRON GYM", -23.5], ...monthly(visa, "IRON GYM", -42, 14, 6, 11)
    ])
    const of = (name: string) => found(h, name).map((i) => [i.amount, i.varies, i.rows.length, scheduleLabel(i.schedule)])
    expect(of("App Store").toSorted()).toEqual([[1_499, false, 7, "Monthly on the 20th"], [399, false, 7, "Monthly on the 5th"]])
    expect(new Set(found(h, "App Store").map((i) => i.key)).size).toBe(2)
    expect(of("Streaming")).toEqual([[1_899, false, 9, "Monthly on the 11th"]])
    // Seen only once so far, or moved about before it stayed put: neither is settled.
    expect([of("Cloud Backup")[0]!.slice(0, 2), of("Prairie Gas")[0]!.slice(0, 2)]).toEqual([[500, true], [10_000, true]])
    // The first may be for part of a month.
    expect(of("Iron Gym")[0]!.slice(0, 3)).toEqual([4_200, false, 7])
  })

  it("IM-105: two of the same on one day are two items", () => {
    const h = home([...monthly(visa, "CLOUD DRIVE", -9.99, 9, 5, 11), ...monthly(visa, "CLOUD DRIVE", -9.99, 9, 5, 11)]), two = found(h, "Cloud Drive")
    expect(two.map((i) => [i.amount, i.rows.length, i.varies])).toEqual([[999, 7, false], [999, 7, false]])
    expect([new Set(two.map((i) => i.key)).size, new Set(two.flatMap((i) => i.rows)).size]).toEqual([2, 14])
    const one = scheduled(h, two[0]!), left = found(one)
    expect([new Set(tied(one).map((r) => r.posting.settles!.nominal)).size, left.map((i) => i.rows.length)]).toEqual([7, [7]])
    const both = scheduled(one, left[0]!)
    expect([tied(both).length, found(both)]).toEqual([7, []])
  })

  it("a scheduled item speaks for its own payments only, tied to it or not", () => {
    const h = home([
      ...monthly(visa, "APP STORE BILL", -3.99, 5, 5, 11), ...monthly(visa, "APP STORE BILL", -14.99, 20, 5, 11),
      ...monthly(chequing, "E-TRANSFER JORDAN LEE", 700, 2, 5, 11), ...monthly(chequing, "E-TRANSFER JORDAN LEE", -45, 15, 5, 11)
    ])
    const left = (h: Household) => found(h).map((i) => `${i.name} ${i.flow.kind === "income" ? "+" : "-"}${i.amount}`).toSorted()
    expect(left(h)).toEqual(["App Store Bill -1499", "App Store Bill -399", "E-Transfer Jordan Lee +70000", "E-Transfer Jordan Lee -4500"])
    const cheap = scheduled(h, found(h).find((i) => i.amount === 399)!)
    expect(left(cheap)).toEqual(["App Store Bill -1499", "E-Transfer Jordan Lee +70000", "E-Transfer Jordan Lee -4500"])
    const all = found(cheap).reduce((so) => scheduled(so, found(so)[0]!), cheap)
    expect([left(all), all.scheduling.items.length, register(all.ledger).filter((r) => r.posting.settles).length]).toEqual([[], 4, 28])
    // Set up by hand after its payments came in, to start from today.
    const byHand: Household = { ...h, scheduling: { items: [bill("Apps", 3.99, each(5, { start: d("2026-12-01") }), visa, { matchText: ["app store"] })] } }
    expect(left(byHand).filter((x) => x.startsWith("App Store"))).toEqual(["App Store Bill -1499"])
    // One that was given another day is still its own.
    const late = home([...monthly(visa, "APP STORE BILL", -3.99, 5, 5, 9), ...onDays(visa, "APP STORE BILL", -3.99, "2026-10-20", "2026-11-22")])
    const apps = bill("Apps", 3.99, each(5, { start: d("2026-05-05") }), visa, { matchText: ["app store"] }), moves = [{ from: d("2026-10-05"), to: d("2026-10-20") }, { from: d("2026-11-05"), to: d("2026-11-22") }]
    expect([apps, { ...apps, moved: moves }].map((x) => found({ ...late, scheduling: { items: [x] } }).flatMap((i) => i.rows).length)).toEqual([2, 0])
  })
})

describe("the words of a payee", () => {
  it("the text that finds the next one is the payee's own, not the bank's", () => {
    const h = home([
      ...Array.from({ length: 7 }, (_, i): Row => [chequing, `2026-${pad(i + 5)}-09`, `POS PURCHASE ${i % 2 ? 1111 : 2222} MOVIEBOX`, -12.99]),
      ...Array.from({ length: 7 }, (_, i): Row => [chequing, `2026-${pad(i + 5)}-18`, `ONLINE BANKING BILL PAYMENT 00${i + 5}731 NORTHSIDE WATER`, -61.4])
    ])
    expect(found(h).map((i) => [i.name, i.matchText])).toEqual([["Northside Water", ["northside water"]], ["Moviebox", ["moviebox"]]])
    const one = scheduled(h, found(h, "Moviebox")[0]!)
    expect(found(one).map((i) => i.name)).toEqual(["Northside Water"])
    const after = bringIn(one, "2026-12-10", [0, "2026-12-09", "POS PURCHASE 1111 CORNER GROCER", -12.99])
    expect(tied(after)).toHaveLength(7)
  })

  it("IM-106: a code joined to a merchant's name doesn't hide it", () => {
    for (const codes of [["K7Q2WZ4R1", "4R8T2W6ZQ", "ABXQ1MNTP", "9H7J5K3LM", "QXLMN2OPA", "P3L5K7J9H"], ["K7Q2WZ4R1", "4R8T2W6ZQ", "ABXQ1MNTP", "9H7J5K3LM", "Q8W4E2R7T", "P3L5K7J9H"]]) {
      const h = home(codes.map((code, i) => [visa, `2026-${pad(6 + i)}-09`, `STREAMBOX*${code} STREAMBOX.CA/BILL ON`, -9.99]))
      expect([found(h).map((i) => [i.name, i.rows.length, i.amount]), label(h, "Streambox")]).toEqual([[["Streambox", 6, 999]], "Monthly on the 9th"])
      expect(tied(scheduled(h, found(h)[0]!)).reduce((n, r) => n + r.amount, 0)).toBe(-5_994)
      // The code alone, with nothing else shared, or in between.
      const bare = home(codes.flatMap((code, i): ReadonlyArray<Row> => [[visa, `2026-${pad(6 + i)}-09`, `STREAMBOX*${code}`, -9.99], [chequing, `2026-${pad(6 + i)}-11`, `STREAMBOX*${code} ON`, -4.99]]))
      expect(found(bare).map((i) => [i.rows.length, i.matchText])).toEqual([[6, ["streambox"]], [6, ["streambox"]]])
    }
    const shops = home([...monthly(visa, "SQ *TIMS KIOSK", -4.5, 3, 6, 11), ...monthly(visa, "SQ *JAVA HUT", -6, 21, 6, 11), ...monthly(visa, "SQ *STUDIO54", -40, 12, 6, 11), ...monthly(visa, "SQ *CAFE7", -7.25, 26, 6, 11)])
    expect(found(shops).map((i) => i.amount)).toEqual([4_000, 725, 600, 450])
  })
})

describe("money between the accounts", () => {
  const months = [6, 7, 8, 9, 10, 11]
  it("is a transfer, listed once from the side it leaves, and a card's payment isn't listed", () => {
    const rows = months.flatMap((m): ReadonlyArray<Row> => [
      [chequing, `2026-${pad(m)}-16`, "TFR-TO 9990001", -300], [savings, `2026-${pad(m)}-16`, "TFR-FROM 5551234", 300],
      [chequing, `2026-${pad(m)}-12`, "VISA PAYMENT", -(900 + m * 37)], [visa, `2026-${pad(m)}-13`, "PAYMENT - THANK YOU", 900 + m * 37],
      [savings, iso(Days.lastOfMonth(2026, m)), "INTEREST PAID", 2.1 + m / 100]
    ])
    const h = home(rows), items = found(h)
    expect(items.map((i) => i.name)).toEqual(["Interest Paid", "Tfr-To"])
    expect([items[1]!.flow, items[1]!.amount]).toEqual([{ kind: "transfer", from: chequing.id, to: savings.id }, 30_000])
    // The forecast works out the interest of an account with a rate.
    const rated: Household = { ...h, ledger: { ...h.ledger, accounts: h.ledger.accounts.map((a) => (a.id === savings.id ? { ...a, rates: { expected: 0.025 } } : a)) } }
    expect(found(rated).map((i) => i.name)).toEqual(["Tfr-To"])

    // Scheduled, its sides are one move each, and the next statement's are too, whichever comes first.
    const move = scheduled(h, items[1]!), all = move.ledger.entries.filter((e) => e.kind === "recorded" && e.payee.startsWith("TFR"))
    expect(all.map((e) => e.kind === "recorded" && [e.isMove, accountPostings(e).length, accountPostings(e).some((p) => p.needsReview)])).toEqual(Array(6).fill([true, 2, false]))
    expect(tied(move)).toHaveLength(6)
    const arrives = bringIn(move, "2026-12-17", [2, "2026-12-16", "TFR-FROM 5551234", 300]), both = bringIn(arrives, "2026-12-18", [0, "2026-12-16", "TFR-TO 9990001", -300])
    expect([tied(both).length, register(both.ledger).filter((r) => r.day === d("2026-12-16") as Day).every((r) => r.isMove && accountPostings(both.ledger.entries.find((e) => e.id === r.entry) as never).length === 2)]).toEqual([7, true])
  })

  it("nor are payments of it from before or after its own rows", () => {
    const paid = monthly(chequing, "VISA PAYMENT", -640, 12, 6, 11), hydro = monthly(chequing, "HYDRO PAYMENT", -88, 20, 6, 11)
    const card = (day: string, dollars: number): Row => [visa, day, "PAYMENT - THANK YOU", dollars]
    const short = home([...paid, ...hydro, card("2026-11-13", 640), [visa, "2026-11-08", "CORNER GROCER", -20]])
    expect(found(short).map((i) => i.name)).toEqual(["Hydro Payment"])
    // While the card's rows go on, one it doesn't have went elsewhere.
    expect(found(home([...paid, ...hydro, card("2026-06-13", 640), [visa, "2026-06-08", "CORNER GROCER", -20]])).map((i) => i.name)).toEqual(["Visa Payment", "Hydro Payment"])
  })
  it("rent and a pension that are as much aren't a transfer, once they've a category", () => {
    const rows = months.flatMap((m): ReadonlyArray<Row> => [[chequing, `2026-${pad(m)}-02`, "MAPLE PROPERTY RENT", -1000], [savings, `2026-${pad(m)}-02`, "MADE-UP PENSION", 1000]]), h = home(rows)
    expect(found(h).map((i) => i.flow.kind)).toEqual(["transfer"])
    const [anyCategory] = h.ledger.categories
    const filed: Household = { ...h, ledger: { ...h.ledger, entries: h.ledger.entries.map((e) => (e.kind !== "recorded" ? e : { ...e, postings: e.postings.map((p) => (p.to === "account" ? p : { to: "category" as const, amount: p.amount, category: anyCategory!.id })) })) } }
    expect(found(filed).map((i) => i.flow.kind).toSorted()).toEqual(["expense", "income"])
  })

  it("the same words for two of the accounts are two transfers", () => {
    const holiday = account("Holiday Fund", 0, "2026-01-01", { kind: "savings" })
    const h = home(months.flatMap((m): ReadonlyArray<Row> => [
      [chequing, `2026-${pad(m)}-05`, "TFR-TO 9990001", -300], [savings, `2026-${pad(m)}-05`, "TFR-FROM 5551234", 300],
      [chequing, `2026-${pad(m)}-20`, "TFR-TO 9990002", -300], [holiday, `2026-${pad(m)}-20`, "TFR-FROM 5551234", 300]
    ]), [holiday])
    const facts = (h: Household) => found(h).map((i) => [i.flow.kind === "transfer" && i.flow.to, scheduleLabel(i.schedule), i.matchText[0], i.rows.length]).toSorted((a, b) => String(a[2]).localeCompare(String(b[2])))
    expect(facts(h)).toEqual([[savings.id, "Monthly on the 5th", "tfr-to 9990001", 6], [holiday.id, "Monthly on the 20th", "tfr-to 9990002", 6]])
    const one = scheduled(h, found(h).find((i) => i.flow.kind === "transfer" && i.flow.to === savings.id)!)
    expect(facts(one)).toEqual([[holiday.id, "Monthly on the 20th", "tfr-to 9990002", 6]])
    expect(found(scheduled(one, found(one)[0]!))).toEqual([])
  })

  it("IM-107: out of an investment or a loan it's found once, with both statements in", () => {
    const rrif = account("RRIF", 0, "2026-01-01", { kind: "investment" }), credit = account("Line of Credit", 0, "2026-01-01", { kind: "loan" })
    const paydays = ["05-20", "06-19", "07-20", "08-20", "09-18", "10-20", "11-20"].map((x) => `2026-${x}`), draws = ["06-05", "07-06", "08-05", "09-08", "10-05", "11-05"].map((x) => `2026-${x}`)
    const arriving = onDays(chequing, "RRIF PAYMENT FROM 7770001", 1500, ...paydays), leaving = onDays(rrif, "RRIF PAYMENT TO 5551234", -1500, ...paydays)
    const alone = home(arriving)
    expect(found(alone, "Rrif").map((i) => [i.flow.kind, i.amount])).toEqual([["income", 150_000]])
    const h = home([...arriving, ...leaving, ...onDays(credit, "TFR-TO 5551234", -400, ...draws), ...onDays(chequing, "TFR-FROM 6660001", 400, ...draws)], [rrif, credit])
    expect(found(h).map((i) => [i.flow, i.amount, i.rows.length])).toEqual([[{ kind: "transfer", from: rrif.id, to: chequing.id }, 150_000, 7], [{ kind: "transfer", from: credit.id, to: chequing.id }, 40_000, 6]])
    expect([label(h, "Rrif"), found(h)[0]!.matchText]).toEqual(["Monthly on the 20th · business day before if needed", ["rrif payment to 5551234"]])
    const done = scheduled(h, found(h)[0]!)
    expect([tied(done).every((r) => r.account === rrif.id), found(done).length]).toEqual([true, 1])
    // Scheduled as income before the other statement came: that adds nothing to count twice.
    const both = home([...arriving, ...leaving], [rrif]), income = scheduled(alone, found(alone, "Rrif")[0]!)
    expect(found({ ...both, scheduling: income.scheduling })).toEqual([])
    const saved = home([...arriving, ...onDays(savings, "RRIF PAYMENT TO 5551234", -1500, ...paydays)])
    expect(found(saved).map((i) => i.flow.kind)).toEqual(["transfer"])
    expect(found({ ...saved, scheduling: income.scheduling })).toEqual([])
  })
})

describe("scheduling one", () => {
  it("ties its rows to their dates, and the next one that comes in is matched", () => {
    const h = home(onDays(chequing, "RENT MAPLE COURT", -1650, "2026-06-15", "2026-07-15", "2026-08-17", "2026-09-15", "2026-10-15", "2026-11-16")), after = scheduled(h, found(h, "Rent")[0]!)
    const [rent] = after.scheduling.items
    expect([rent!.name, rent!.flow, rent!.amount, rent!.matchText, rent!.isEstimate, iso(rent!.schedule.start)]).toEqual(["Rent Maple Court", { kind: "expense", account: chequing.id }, { kind: "fixed", amount: 165_000 }, ["rent maple court"], false, "2026-06-15"])
    expect(tied(after).map((r) => [iso(r.day), iso(r.posting.settles!.nominal!)])).toContainEqual(["2026-08-17", "2026-08-15"])
    // It has no category to give, so they go on waiting for one.
    expect([tied(after).length, tied(after).every((r) => r.posting.needsReview), found(after)]).toEqual([6, true, []])
    expect(tied(bringIn(after, "2026-12-16", [0, "2026-12-15", "RENT MAPLE COURT", -1650])).map((r) => iso(r.posting.settles!.nominal!))).toContain("2026-12-15")
  })

  it("rows without a category take the one most of them have", () => {
    const h = home(monthly(chequing, "IRON GYM", -42, 14, 6, 11)), gym = h.ledger.categories.find((c) => c.name === "Health & wellness")!.id
    let left = 4
    const filed: Household = { ...h, ledger: { ...h.ledger, entries: h.ledger.entries.map((e) => (e.kind !== "recorded" || e.payee !== "IRON GYM" || left-- <= 0 ? e
      : { ...e, postings: [{ ...accountPostings(e)[0]!, needsReview: false }, { to: "category", category: gym, amount: $(42) }] })) } }
    const after = scheduled(filed, found(filed)[0]!)
    expect([after.scheduling.items[0]!.category, tied(after).every((r) => r.category === gym && !r.posting.needsReview)]).toEqual([gym, true])
  })

  it("IM-108: one that varies each month is a bill that varies, and a shop each week an estimate", () => {
    const h = home([
      ...[80, 110, 95, 100, 90, 180].map((n, i): Row => [chequing, `2026-${pad(6 + i)}-23`, "PRAIRIE HYDRO", -n]),
      ...[142.1, 158.75, 133.4, 160.2, 149.9, 155.6, 141.15, 152.3].map((n, i): Row => [chequing, iso(Days.addDays(d("2026-10-10"), 7 * i)), "VALLEY GROCER", -n])
    ])
    const hydro = scheduled(h, found(h, "Prairie")[0]!).scheduling.items[0]!, shop = scheduled(h, found(h, "Valley")[0]!).scheduling.items[0]!
    expect([hydro.isEstimate, hydro.amountVaries, hydro.amount]).toEqual([false, true, { kind: "fixed", amount: 10_000 }])
    expect([shop.isEstimate, shop.amountVaries, isEverydaySpending(found(h, "Valley")[0]!)]).toEqual([true, undefined, true])
    const next = bringIn(scheduled(h, found(h, "Prairie")[0]!), "2026-12-24", [0, "2026-12-23", "PRAIRIE HYDRO", -126.5])
    expect(tied(next).map((r) => iso(r.posting.settles!.nominal!))).toContain("2026-12-23")
  })

  it("IM-109: deleted, its payments keep their figures and it's offered again", () => {
    const h = home(monthly(chequing, "IRON GYM MEMBERSHIP", -60, 15, 6, 11)), after = scheduled(h, found(h)[0]!), it = after.scheduling.items[0]!.id
    const gone = Result.getOrThrow(change(after, { domain: "scheduling", command: { kind: "removeItems", items: [it] } }))
    expect(register(gone.ledger).map((r) => [r.row, r.day, r.amount, r.category])).toEqual(register(after.ledger).map((r) => [r.row, r.day, r.amount, r.category]))
    expect(found(gone).map((i) => [i.name, i.rows.length])).toEqual([["Iron Gym Membership", 6]])
    // Paused, they stay its own.
    const paused = Result.getOrThrow(change(after, { domain: "scheduling", command: { kind: "editItem", item: it, edit: { isActive: false }, today: d("2026-12-07") } }))
    expect(found(paused)).toEqual([])
  })
})
