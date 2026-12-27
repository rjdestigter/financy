import { Result, Schema } from "effect"
import { describe, expect, it } from "vitest"
import { accountPostings, balancesOn, countsSinceKnown, isBalanced, postingsOf, register } from "../src/contexts/ledger/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { write } from "../src/infrastructure/household-file/json.ts"
import { File5 } from "../src/infrastructure/version-5/index.ts"
import { type AccountId, Days } from "../src/shared-kernel/index.ts"
import { asVersion5 } from "./support/as-version-5.ts"
import { demo, demoText, everyShapeText, golden, goldenText } from "./support/fixtures.ts"

const file = Schema.decodeUnknownSync(File5)(JSON.parse(demoText))
const household = demo()

describe("bringing over a version 5 file", () => {
  it("every account has the same balance on every day from its known one", () => {
    const first = Math.min(...file.accounts.map((a) => a.balanceDate)) as Days.Day
    const last = Math.max(...file.transactions.map((t) => t.date)) + 2
    for (let day = first; day <= last; day = Days.addDays(day, 1)) {
      const ours = balancesOn(household.ledger, day)
      for (const a of file.accounts) {
        if (day < a.balanceDate) continue
        const known = { amount: a.balance, day: a.balanceDate, ...(a.balanceSetAt === undefined ? {} : { setAt: a.balanceSetAt }) }
        const theirs = file.transactions
          .filter((t) => t.accountID === a.id && t.date <= day &&
            countsSinceKnown(known, { day: t.date, ...(t.recordedAt === undefined ? {} : { recordedAt: t.recordedAt }) }))
          .reduce((sum, t) => sum + t.amount, a.balance as number)
        expect([a.name, Days.toIso(day), ours.get(a.id)]).toEqual([a.name, Days.toIso(day), theirs])
      }
    }
  })
  it("gives the balances the Mac app shows on 7 December 2026", () => {
    const ours = balancesOn(household.ledger, Days.fromIso("2026-12-07")!)
    const theirs = golden<Record<AccountId, number>>("demo-balances")
    expect(Object.fromEntries(ours)).toEqual(theirs)
  })
  it("every entry adds up to zero", () => {
    expect(household.ledger.entries.every((e) =>
      e.kind === "recorded" ? isBalanced(e.postings) : postingsOf(e).reduce((s, p) => s + p.amount, 0) === 0)).toBe(true)
  })
  it.each([["the demo", demoText], ["a file with every shape", everyShapeText]])("loses nothing: %s, said back in version 5's words, is the same", (_, text) => {
    const file = Schema.decodeUnknownSync(File5)(JSON.parse(text))
    const household = Result.getOrThrow(read(text)).household
    const linked = new Map<string, string>(file.transactions.flatMap((t) => (t.pairID ? [[t.id, t.pairID] as const] : [])))
    const back = Schema.encodeSync(File5)(asVersion5(household, linked))
    const byId = <T extends { transactions: ReadonlyArray<{ id: string }> }>(f: T) => ({
      ...f, transactions: f.transactions.toSorted((a, b) => (a.id < b.id ? -1 : 1))
    })
    expect(byId(back)).toEqual(byId(JSON.parse(text)))
  })
  it("a move typed in on the Mac is one entry; one whose other side is gone isn't", () => {
    const moves = (text: string) =>
      Result.getOrThrow(read(text)).household.ledger.entries
        .filter((e) => e.kind === "recorded" && e.isMove && accountPostings(e).length === 2).length
    const f = JSON.parse(everyShapeText)
    expect(moves(everyShapeText)).toBe(1)
    f.transactions = f.transactions.filter((t: { amount: number; pairID?: string }) => !(t.pairID && t.amount > 0))
    expect(moves(JSON.stringify(f))).toBe(0)
  })
  it("a scheduled transfer's other side is only looked for in the account it goes to", () => {
    const moves = (...into: ReadonlyArray<number>) => {
      const f = JSON.parse(everyShapeText)
      const { id: ruleID } = f.rules.find((r: { accountID: string; toAccountID?: string }) => r.accountID === f.accounts[1].id && r.toAccountID === f.accounts[0].id)
      const side = (n: number, account: number, amount: number, more: object = {}) => ({
        id: `0000001F-0000-4000-8000-00000000000${n}`, accountID: f.accounts[account].id, amount, date: "2026-12-02", payee: "Transfer", memo: "",
        isTransfer: true, needsReview: false, ...more
      })
      f.transactions = [side(1, 1, -7_777, { ruleID }), ...into.map((account, i) => side(i + 2, account, 7_777))]
      return Result.getOrThrow(read(JSON.stringify(f))).household.ledger.entries.flatMap((e) =>
        e.kind === "recorded" && accountPostings(e).length === 2 ? [accountPostings(e).map((p) => f.accounts.findIndex((a: { id: string }) => a.id === p.account))] : [])
    }
    expect(moves(4)).toEqual([])
    expect(moves(0)).toEqual([[1, 0]])
    // Another of the same amount elsewhere doesn't make it unsure.
    expect(moves(4, 0)).toEqual([[1, 0]])
  })
  it("one with lines, such as a mortgage payment, is one entry too, and keeps them", () => {
    const f = JSON.parse(everyShapeText)
    const from = f.transactions.find((t: { amount: number; pairID?: string }) => t.pairID && t.amount < 0)
    from.lines = [
      { id: "0000001F-0000-4000-8000-000000000001", name: "Interest", amount: 100, categoryID: f.categories[0].id },
      { id: "0000001F-0000-4000-8000-000000000002", name: "Principal", amount: -from.amount - 100 }
    ]
    const h = Result.getOrThrow(read(JSON.stringify(f))).household
    const rows = register(h.ledger).filter((r) => r.entry as string === from.id)
    expect(rows.map((r) => [r.amount, r.parts.map((p) => [p.amount, p.line?.name])])).toEqual([
      [from.amount, [[-100, "Interest"], [from.amount + 100, "Principal"]]],
      [-from.amount, [[-from.amount, undefined]]]
    ])
    const back = asVersion5(h, new Map([[from.id, from.pairID]])).transactions.find((t) => t.id === from.id)
    expect(back?.lines).toEqual(from.lines)
    expect(Result.getOrThrow(read(writeHousehold(h))).household).toEqual(h)
    // What the parts come to is held to the payment.
    expect(Result.isFailure(read(writeHousehold(h).replace('"amount" : -100,', '"amount" : -101,')))).toBe(true)
  })
  it("two transactions with one id are refused, not left out", () => {
    const f = JSON.parse(everyShapeText)
    const to = f.transactions.find((t: { amount: number; pairID?: string }) => t.pairID && t.amount > 0)
    const { pairID: _, ...plain } = to
    f.transactions.push({ ...plain, amount: 5, isTransfer: false })
    expect(Result.isFailure(read(JSON.stringify(f)))).toBe(true)
  })
  it.each([
    ["8 days before, typed in later", "2026-12-02", 200, 10_000],
    ["7 days before, typed in later", "2026-12-03", 200, 9_000],
    ["6 days before, typed in later", "2026-12-04", 200, 9_000],
    ["6 days before, typed in earlier", "2026-12-04", 50, 10_000],
    ["on the day, typed in later", "2026-12-10", 200, 9_000],
    ["on the day, from a statement", "2026-12-10", undefined, 10_000],
    ["the day after, from a statement", "2026-12-11", undefined, 9_000]
  ])("a purchase of $10 on a known $100, %s", (_, date, recordedAt, expected) => {
    const f = JSON.parse(everyShapeText)
    const [first] = f.accounts
    f.accounts[0] = { ...first, balance: 10_000, balanceDate: "2026-12-10", balanceSetAt: 100 }
    f.transactions = [{
      id: "0000000F-0000-4000-8000-000000000001", accountID: first.id, amount: -1_000, date, payee: "Grocer", memo: "",
      isTransfer: false, needsReview: false, ...(recordedAt === undefined ? {} : { recordedAt })
    }]
    const { ledger } = Result.getOrThrow(read(JSON.stringify(f))).household
    expect(balancesOn(ledger, Days.fromIso("2026-12-11")!).get(first.id)).toBe(expected)
  })
  it("gives the same household each time", () => {
    expect(writeHousehold(demo())).toBe(writeHousehold(household))
  })
})

describe("the household's file", () => {
  it("DM-10: opened and saved with no change, it's the same bytes", () => {
    const text = writeHousehold(household)
    const again = Result.getOrThrow(read(text))
    expect(again.version).toBe(6)
    expect(writeHousehold(again.household)).toBe(text)
  })
  it("is laid out the way the Mac app lays its own out", () => {
    expect(write(JSON.parse(demoText))).toBe(demoText)
    expect(write(JSON.parse(goldenText("json-layout")))).toBe(goldenText("json-layout"))
  })

  it("writes half a character as its number, and whole ones as they are", () => {
    expect(write("a\ud83d 😀")).toBe('"a\\ud83d 😀"')
  })

  const refusal = (text: string) => {
    const r = read(text)
    return Result.isFailure(r) ? { tag: r.failure._tag, message: r.failure.message } : undefined
  }
  const changed = (change: (f: Record<string, any>) => void): string => {
    const f = JSON.parse(demoText)
    change(f)
    return JSON.stringify(f)
  }
  it("DM-11: a newer version is refused by name, whatever else is in it", () => {
    expect(refusal(`{"version": 99}`)).toEqual({
      tag: "FileNewer",
      message: "This data file was made by a newer Financy (file version 99; this one reads up to 6). Update the app to open it."
    })
  })
  it("a damaged file is refused, and says so", () => {
    for (const text of ["", "{", "[]", demoText.slice(0, 5000), changed((f) => delete f.accounts), changed((f) => { f.accounts[0].kind = "pension" })]) {
      expect(refusal(text)?.tag).toBe("FileUnreadable")
    }
  })
  it("a file from before version 5 is refused with what to do", () => {
    expect(refusal(changed((f) => { f.version = 3 }))?.tag).toBe("FileTooOld")
  })
  it("DM-08: a day that doesn't exist rolls over, as on the Mac", () => {
    const text = changed((f) => { f.accounts[0].balanceDate = "2026-11-31" })
    const h = Result.getOrThrow(read(text)).household
    expect(Days.toIso(h.ledger.accounts[0]!.known.day)).toBe("2026-12-01")
    expect(writeHousehold(h)).toContain("2026-12-01")
  })
  it("DM-12: null reads as missing, and unknown keys are left out", () => {
    const h = Result.getOrThrow(read(changed((f) => { f.mortgage = null; f.somethingNew = 1; f.accounts[0].owner = null }))).household
    expect(h.mortgage).toBeUndefined()
    expect(writeHousehold(h)).not.toContain("somethingNew")
  })
  it("DM-27: a file with no province is Alberta's, and says so", () => {
    expect(Result.getOrThrow(read(changed((f) => delete f.settings.province))).household.daysOff.province).toBe("AB")
    expect(Result.getOrThrow(read(changed((f) => { f.settings.province = "ON" }))).household.daysOff.province).toBe("ON")
  })
  it("a bonus the Mac app took for salary isn't salary any more", () => {
    const payrollOf = (change = (_: any) => {}) => Result.getOrThrow(read(changed((f) => change(f.payroll)))).household.payroll.main!, gross = 395_833
    const now = payrollOf((p) => {
      const last = p.statements.at(-1), regular = last.items.find((i: any) => i.kind === "earning")
      last.items.push({ ...regular, id: crypto.randomUUID().toUpperCase(), name: "Bonus", amount: 500_000 })
      last.net += 500_000
      p.salary.push({ from: last.payDate, gross: gross + 500_000 })
    })
    expect(now.salary.at(-1)!.gross).toBe(gross)
    expect(now.salary).toEqual(payrollOf().salary)
  })
  it.each<[string, (l: { accounts: Array<any>; entries: Array<any>; categories: Array<any> }) => void]>([
    ["an account with no opening", (l) => { l.entries = l.entries.filter((e) => e.kind !== "opening" || e.account !== l.accounts[0].id) }],
    ["an account with two", (l) => { l.entries.push({ ...l.entries.find((e) => e.kind === "opening"), id: crypto.randomUUID().toUpperCase() }) }],
    ["two entries with one id", (l) => { l.entries.push(l.entries.find((e) => e.kind === "recorded")) }],
    ["an entry in an account that isn't there", (l) => { l.entries.find((e) => e.kind === "opening").account = crypto.randomUUID().toUpperCase() }],
    ["an entry in no account", (l) => { l.entries.find((e) => e.kind === "recorded").postings = [] }]
  ])("refuses %s", (_, damage) => {
    const h = JSON.parse(writeHousehold(household))
    damage(h.ledger)
    expect(refusal(JSON.stringify(h))?.tag).toBe("FileUnreadable")
  })
  it("refuses an entry whose sides don't add up to zero", () => {
    const h = JSON.parse(writeHousehold(household))
    h.ledger.entries.find((e: { kind: string }) => e.kind === "recorded").postings[0].amount += 1
    expect(refusal(JSON.stringify(h))?.tag).toBe("FileUnreadable")
  })
})
