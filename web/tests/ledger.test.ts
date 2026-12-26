import { Result } from "effect"
import * as fc from "fast-check"
import { describe, expect, it } from "vitest"
import {
  type Account, balanceOn, countsSinceKnown, emptyLedger, handle, type Ledger, type LedgerCommand, postingsOf, rateFor,
  type RecordedEntry, register, type RowPart, unsound, withOpeningsExplained
} from "../src/contexts/ledger/index.ts"
import { type AccountId, type CategoryId, type Cents, Days, type EntryId, type Moment, Money, type RowId } from "../src/shared-kernel/index.ts"

const d = (iso: string) => Days.fromIso(iso)!
let next = 0
const id = <T extends string>() => `00000000-0000-4000-8000-${String(++next).padStart(12, "0")}` as T
const at = (n: number) => n as Moment

const account = (name: string, amount: number, day: Days.Day, setAt = 0): Account => ({
  id: id<AccountId>(), name, kind: "chequing", includeInCash: true, known: { amount: Money.cents(amount), day, setAt: at(setAt) }
})
const open = (a: Account): LedgerCommand => ({ kind: "openAccount", account: a, entry: id<EntryId>() })
const row = (a: AccountId, amount: number, more: object = {}) =>
  ({ to: "account", account: a, amount: Money.cents(amount), row: id<RowId>(), ...more }) as const
const purchase = (a: AccountId, amount: number, day: Days.Day, recordedAt?: number): LedgerCommand => ({
  kind: "recordEntry",
  adjustments: [id<EntryId>()],
  entry: {
    kind: "recorded", id: id<EntryId>(), day, payee: "Corner Store", memo: "", isMove: false,
    postings: [
      row(a, amount, recordedAt === undefined ? {} : { recordedAt: at(recordedAt) }),
      { to: "unfiled", amount: Money.cents(-amount) }
    ]
  }
})
const run = (...commands: ReadonlyArray<LedgerCommand>): Ledger =>
  commands.reduce((l, c) => Result.getOrThrow(handle(l, c)), emptyLedger)
const refusal = (l: Ledger, c: LedgerCommand) => {
  const r = handle(l, c)
  return Result.isFailure(r) ? r.failure.reason : undefined
}
const total = (l: Ledger): number => l.entries.flatMap(postingsOf).reduce((s, p) => s + p.amount, 0)

describe("the ledger", () => {
  it("OD-06: a purchase typed in long after the balance was set doesn't change it", () => {
    const chequing = account("Chequing", 200_000, d("2026-12-10"))
    const ledger = run(open(chequing), purchase(chequing.id, -3_800, d("2026-11-12"), 100))
    expect(balanceOn(ledger, chequing.id, d("2026-12-11"))).toBe(200_000)
    // It still happened: the day before it, there was that much more.
    expect(balanceOn(ledger, chequing.id, d("2026-11-11"))).toBe(203_800)
  })
  it("only a move is in two accounts: a purchase paid from two is an entry for each", () => {
    const [a, b] = [account("Chequing", 200_000, d("2026-12-10")), account("Cash", 5_000, d("2026-12-10"))], ledger = run(open(a), open(b))
    const entry = { kind: "recorded" as const, id: id<EntryId>(), day: d("2026-12-08"), payee: "Corner Store", memo: "", isMove: false,
      postings: [row(a.id, -3_000), row(b.id, -2_000), { to: "unfiled" as const, amount: 5_000 as Cents }] }
    expect(refusal(ledger, { kind: "recordEntry", adjustments: [id<EntryId>(), id<EntryId>()], entry })).toBe("tooManyAccounts")
    expect(unsound({ ...ledger, entries: [...ledger.entries, entry] })).toBe("an entry is in too many accounts")
  })
  it("a purchase typed in within a week of the balance does", () => {
    const chequing = account("Chequing", 200_000, d("2026-12-10"))
    const ledger = run(open(chequing), purchase(chequing.id, -3_800, d("2026-12-08"), 100))
    expect(balanceOn(ledger, chequing.id, d("2026-12-11"))).toBe(196_200)
  })
  it("OD-03: a balance set by hand holds from its day, and later rows still count", () => {
    const chequing = account("Chequing", 100_000, d("2026-12-01"))
    const ledger = run(
      open(chequing),
      purchase(chequing.id, -5_000, d("2026-12-05")),
      { kind: "setKnownBalance", account: chequing.id, known: { amount: 90_000 as Cents, day: d("2026-12-07"), setAt: at(50) }, adjustment: id<EntryId>(), today: d("2026-12-07") },
      purchase(chequing.id, -1_000, d("2026-12-09"))
    )
    expect(balanceOn(ledger, chequing.id, d("2026-12-06"))).toBe(95_000)
    expect(balanceOn(ledger, chequing.id, d("2026-12-07"))).toBe(90_000)
    expect(balanceOn(ledger, chequing.id, d("2026-12-09"))).toBe(89_000)
    expect(ledger.entries.filter((e) => e.kind === "adjustment").map((e) => e.amount)).toEqual([-5_000])
  })
  it("a move takes from one account what it puts in the other", () => {
    const [a, b] = [account("Chequing", 100_000, d("2026-12-01")), account("Savings", 0, d("2026-12-01"))]
    const move: RecordedEntry = {
      kind: "recorded", id: id<EntryId>(), day: d("2026-12-04"), payee: "To savings", memo: "", isMove: true,
      postings: [row(a.id, -20_000), row(b.id, 20_000, { day: d("2026-12-05") })]
    }
    const ledger = run(open(a), open(b), { kind: "recordEntry", entry: move, adjustments: [id<EntryId>(), id<EntryId>()] })
    expect([balanceOn(ledger, a.id, d("2026-12-04")), balanceOn(ledger, b.id, d("2026-12-04"))]).toEqual([80_000, 0])
    expect([balanceOn(ledger, a.id, d("2026-12-05")), balanceOn(ledger, b.id, d("2026-12-05"))]).toEqual([80_000, 20_000])
  })
  it("refuses what isn't sound, and changes nothing", () => {
    const a = account("Chequing", 0, d("2026-12-01"))
    const ledger = run(open(a))
    const good = purchase(a.id, -100, d("2026-12-02")) as Extract<LedgerCommand, { kind: "recordEntry" }>
    const withPostings = (postings: RecordedEntry["postings"]): LedgerCommand => ({ ...good, entry: { ...good.entry, postings } })
    expect(refusal(ledger, open(a))).toBe("alreadyThere")
    expect(refusal(ledger, purchase(id<AccountId>(), -100, d("2026-12-02")))).toBe("unknownAccount")
    expect(refusal(ledger, withPostings([row(a.id, -100), { to: "unfiled", amount: 99 as Cents }]))).toBe("unbalanced")
    expect(refusal(ledger, withPostings([row(a.id, -100, { parts: [{ amount: -90 as Cents }] }), { to: "unfiled", amount: 100 as Cents }]))).toBe("unbalanced")
    expect(refusal(ledger, withPostings([{ to: "unfiled", amount: 0 as Cents }]))).toBe("noAccount")
    expect(refusal(ledger, withPostings([row(a.id, -100), row(a.id, 100)]))).toBe("sameAccount")
    expect(refusal(run(open(a), good), good)).toBe("alreadyThere")
    // The same rows under another entry, and an id that's taken for the adjustment.
    expect(refusal(run(open(a), good), { ...good, entry: { ...good.entry, id: id<EntryId>() } })).toBe("alreadyThere")
    expect(refusal(ledger, { ...good, adjustments: [ledger.entries[0]!.id] })).toBe("alreadyThere")
    const known = (day: string): LedgerCommand => ({
      kind: "setKnownBalance", account: a.id, known: { amount: 1 as Cents, day: d(day) }, adjustment: id<EntryId>(), today: d("2026-12-05")
    })
    expect([refusal(ledger, known("2026-12-05")), refusal(ledger, known("2026-12-06"))]).toEqual([undefined, "notYet"])
  })

  it("whatever is typed in or set, in any order, every balance is what the known-balance rule gives and nothing is made or lost", () => {
    const start = d("2026-06-01")
    const step = fc.oneof(
      fc.record({ kind: fc.constant("purchase" as const), day: fc.integer({ min: -40, max: 60 }), amount: fc.integer({ min: -50_000, max: 50_000 }), typed: fc.boolean() }),
      fc.record({ kind: fc.constant("balance" as const), day: fc.integer({ min: -20, max: 50 }), amount: fc.integer({ min: -100_000, max: 100_000 }) }),
      fc.record({ kind: fc.constant("takeOut" as const), which: fc.nat({ max: 13 }) })
    )
    return fc.assert(
      fc.property(fc.array(step, { maxLength: 14 }), (steps) => {
        const a = account("Chequing", 10_000, start)
        // The balances that were set, oldest first. One replaces those of its own day and after.
        let set = [a.known]
        let rows: ReadonlyArray<{ id: RowId; day: Days.Day; amount: number; recordedAt?: Moment }> = []
        let ledger = run(open(a))
        steps.forEach((s, i) => {
          const now = i + 1
          if (s.kind === "purchase") {
            const day = Days.addDays(start, s.day)
            ledger = Result.getOrThrow(handle(ledger, purchase(a.id, s.amount, day, s.typed ? now : undefined)))
            rows = [...rows, { id: register(ledger).at(-1)!.row, day, amount: s.amount, ...(s.typed ? { recordedAt: at(now) } : {}) }]
          } else if (s.kind === "balance") {
            const day = Days.addDays(start, s.day), known = { amount: Money.cents(s.amount), day, setAt: at(now) }
            set = [...set.filter((k) => k.day < day), known]
            ledger = Result.getOrThrow(handle(ledger, { kind: "setKnownBalance", account: a.id, known, adjustment: id<EntryId>(), today: day }))
          } else {
            const out = rows[s.which % Math.max(1, rows.length)]
            if (!out) return
            ledger = Result.getOrThrow(handle(ledger, { kind: "removeRow", row: out.id, adjustments: [id<EntryId>()] }))
            rows = rows.filter((r) => r !== out)
          }
          // Each holds from its day until the next one that was set.
          for (let on = set[0]!.day; on <= start + 62; on = Days.addDays(on, 1)) {
            const known = set.findLast((k) => k.day <= on)!
            const expected = rows.filter((r) => r.day <= on && countsSinceKnown(known, r)).reduce((t, r) => t + r.amount, known.amount as number)
            expect([Days.toIso(on), balanceOn(ledger, a.id, on)]).toEqual([Days.toIso(on), expected])
          }
          expect(total(ledger)).toBe(0)
        })
      }),
      { numRuns: 500 }
    )
  })
})

describe("taking out and refiling", () => {
  it("an opening that doesn't say what it was worked back from still gives back what it took", () => {
    const a = account("Chequing", 200_000, d("2026-12-01")), opened = run(open(a))
    const before: Ledger = {
      ...opened, entries: opened.entries.flatMap((e) => (e.kind === "opening" ? [{ kind: e.kind, id: e.id, account: e.account, amount: e.amount, day: d("2026-11-01") }] : []))
    }
    const spent = purchase(a.id, -3000, d("2026-10-20")), one = Result.getOrThrow(handle(before, spent))
    const none = Result.getOrThrow(handle(one, { kind: "removeRow", row: register(one)[0]!.row, adjustments: [id<EntryId>()] }))
    for (const day of ["2026-11-01", "2026-11-30", "2026-12-01"]) expect(balanceOn(none, a.id, d(day))).toBe(200_000)
  })
  it("a file whose opening still names a balance that a back-dated one replaced keeps that one", () => {
    const a = account("Chequing", 100_000, d("2026-11-29"))
    const now = run(
      open(a), purchase(a.id, -10_000, d("2026-11-03")),
      { kind: "setKnownBalance", account: a.id, known: { amount: 50_000 as Cents, day: d("2026-11-08"), setAt: at(5) }, adjustment: id<EntryId>(), today: d("2026-11-30") }
    )
    const saved: Ledger = { ...now, entries: now.entries.map((e) => (e.kind === "opening" ? { ...e, workedBackFrom: { day: d("2026-11-29") } } : e)) }
    const read = withOpeningsExplained(saved)
    expect(read).toEqual({ ...now, entries: now.entries.map((e) => (e.kind === "opening" ? { ...e, workedBackFrom: { day: d("2026-11-08"), setAt: at(5) } } : e)) })
    const spent = Result.getOrThrow(handle(read, purchase(a.id, -5_000, d("2026-11-20"))))
    expect(["2026-11-08", "2026-11-19", "2026-11-20"].map((x) => balanceOn(spent, a.id, d(x)))).toEqual([50_000, 50_000, 45_000])
  })
  const taken = (l: Ledger, row: RowId) => handle(l, { kind: "removeRow", row, adjustments: [id<EntryId>(), id<EntryId>()] })
  const onDays = (l: Ledger, a: Account) => Array.from({ length: 60 }, (_, i) => balanceOn(l, a.id, Days.addDays(d("2026-11-01"), i)))

  it("DM-75: whatever was typed in, and whenever, taking it out puts every balance back", () => {
    return fc.assert(fc.property(fc.integer({ min: 0, max: 55 }), fc.boolean(), fc.integer({ min: -9_000, max: 9_000 }), (on, typed, amount) => {
      const a = account("Chequing", 200_000, d("2026-12-01"))
      const before = run(open(a), purchase(a.id, -500, d("2026-11-20")))
      const command = purchase(a.id, amount, Days.addDays(d("2026-11-01"), on), typed ? 100 : undefined)
      const with_ = Result.getOrThrow(handle(before, command))
      const { row } = (command as Extract<LedgerCommand, { kind: "recordEntry" }>).entry.postings[0] as { row: RowId }
      const after = Result.getOrThrow(taken(with_, row))
      // The history can start earlier than it did: what was there before it isn't known either way.
      expect(onDays(after, a).slice(19)).toEqual(onDays(before, a).slice(19))
      expect(total(after)).toBe(0)
    }))
  })
  it("two typed in, in either order: taking one out leaves what the other alone would", () => {
    const some = fc.record({ on: fc.integer({ min: 0, max: 40 }), amount: fc.integer({ min: -9_000, max: 9_000 }), at: fc.option(fc.integer({ min: 1, max: 300 }), { nil: undefined }) })
    const then = (l: Ledger, ...all: ReadonlyArray<LedgerCommand>) => all.reduce((x, c) => Result.getOrThrow(handle(x, c)), l)
    return fc.assert(fc.property(some, some, fc.integer({ min: -3, max: 12 }), fc.boolean(), (one, two, later, isSet) => {
      const a = account("Chequing", 200_000, d("2026-12-01"))
      const start = isSet
        ? then(run(open(a)), { kind: "setKnownBalance", account: a.id, known: { amount: 190_000 as Cents, day: Days.addDays(d("2026-12-01"), later), setAt: at(150) }, adjustment: id<EntryId>(), today: d("2026-12-31") })
        : run(open(a))
      const [first, second] = [one, two].map((x) => purchase(a.id, x.amount, Days.addDays(d("2026-11-01"), x.on), x.at))
      const { row } = (first as Extract<LedgerCommand, { kind: "recordEntry" }>).entry.postings[0] as { row: RowId }
      const alone = then(start, second!), from = Math.min(one.on, two.on)
      for (const both of [then(start, first!, second!), then(start, second!, first!)]) {
        // The days the history grew back over can't be compared: nothing was known of them.
        expect(onDays(Result.getOrThrow(taken(both, row)), a).slice(Math.max(from, two.on))).toEqual(onDays(alone, a).slice(Math.max(from, two.on)))
      }
    }), { numRuns: 300 })
  })
  it("one taken out after a new balance was set doesn't change that balance", () => {
    const a = account("Chequing", 200_000, d("2026-12-01")), command = purchase(a.id, -3_000, d("2026-12-05"), 10)
    const l = run(open(a), command, { kind: "setKnownBalance", account: a.id, known: { amount: 150_000 as Cents, day: d("2026-12-08"), setAt: at(20) }, adjustment: id<EntryId>(), today: d("2026-12-08") })
    const { row } = (command as Extract<LedgerCommand, { kind: "recordEntry" }>).entry.postings[0] as { row: RowId }
    expect(balanceOn(Result.getOrThrow(taken(l, row)), a.id, d("2026-12-08"))).toBe(150_000)
  })
  it("both sides of a typed-in move go; a side from a statement stays, on its way somewhere", () => {
    const a = account("Chequing", 200_000, d("2026-12-01")), b = account("Savings", 0, d("2026-12-01"))
    const [out, typed, printed] = [row(a.id, -5_000, { recordedAt: at(9) }), row(b.id, 5_000, { recordedAt: at(9) }), row(b.id, 5_000, { bank: { fingerprint: "x" } })]
    const move = (other: typeof typed | typeof printed): LedgerCommand => ({
      kind: "recordEntry", adjustments: [id<EntryId>(), id<EntryId>()],
      entry: { kind: "recorded", id: id<EntryId>(), day: d("2026-12-04"), payee: "To savings", memo: "", isMove: true, postings: [out, other] }
    })
    const both = Result.getOrThrow(taken(run(open(a), open(b), move(typed)), out.row))
    expect([a, b].map((x) => balanceOn(both, x.id, d("2026-12-31")))).toEqual([200_000, 0])
    const one = Result.getOrThrow(taken(run(open(a), open(b), move(printed)), out.row))
    expect([a, b].map((x) => balanceOn(one, x.id, d("2026-12-31")))).toEqual([200_000, 5_000])
    expect(total(one)).toBe(0)
    expect(Result.isFailure(taken(both, out.row))).toBe(true)
  })
  it("UA-78: filing changes the words and the category, never what the bank said", () => {
    const a = account("Chequing", 200_000, d("2026-12-01")), printed = row(a.id, -8_412, { bank: { fingerprint: "x", description: "GROCER 123" }, needsReview: true }), { needsReview: _, ...kept } = { needsReview: true, ...printed }
    const food = { kind: "top" as const, id: id<CategoryId>(), name: "Food", isIncome: false, isIrregular: false, colorKey: "food" }
    const l: Ledger = { ...run(open(a), {
      kind: "recordEntry", adjustments: [id<EntryId>()],
      entry: { kind: "recorded", id: id<EntryId>(), day: d("2026-12-04"), payee: "GROCER", memo: "", isMove: false, postings: [printed, { to: "unfiled", amount: 8_412 as Cents }] }
    }), categories: [food] }
    const file = (parts: ReadonlyArray<RowPart>) => handle(l, { kind: "fileRow", row: printed.row, payee: "Corner Grocer", memo: "weekly", parts })
    expect(Result.getOrThrow(file([{ amount: -8_412 as Cents, category: food.id }])).entries.at(-1)).toMatchObject({
      day: d("2026-12-04"), payee: "Corner Grocer", memo: "weekly", postings: [kept, { to: "category", category: food.id, amount: 8_412 }]
    })
    expect(Result.isFailure(file([{ amount: -8_000 as Cents }]))).toBe(true)
    expect(Result.isFailure(file([{ amount: -8_412 as Cents, category: id<CategoryId>() }]))).toBe(true)
  })
})

describe("rates", () => {
  it("DM-14: only investments and assets swing between scenarios", () => {
    const rated = (kind: Account["kind"], expected: number): Account => ({ ...account("x", 0, d("2026-12-01")), kind, rates: { expected } })
    const all = (a: Account) => (["conservative", "expected", "optimistic"] as const).map((s) => rateFor(a, s))
    expect(all(rated("investment", 0.06))).toEqual([0.03, 0.06, 0.08])
    expect(all(rated("savings", 0.0175))).toEqual([0.0175, 0.0175, 0.0175])
    expect(all(rated("asset", 0.01))).toEqual([-0.01, 0.01, 0.02])
  })
})
