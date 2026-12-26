import { Result } from "effect"
import * as fc from "fast-check"
import { describe, expect, it } from "vitest"
import {
  type Account, balanceOn, countsSinceKnown, emptyLedger, handle, type Ledger, type LedgerCommand, postingsOf, rateFor,
  type RecordedEntry
} from "../src/contexts/ledger/index.ts"
import { type AccountId, type Cents, Days, type EntryId, type Moment, Money, type RowId } from "../src/shared-kernel/index.ts"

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
      fc.record({ kind: fc.constant("balance" as const), day: fc.integer({ min: -20, max: 50 }), amount: fc.integer({ min: -100_000, max: 100_000 }) })
    )
    return fc.assert(
      fc.property(fc.array(step, { maxLength: 14 }), (steps) => {
        const a = account("Chequing", 10_000, start)
        let known = a.known
        const rows: Array<{ day: Days.Day; amount: number; recordedAt?: Moment }> = []
        let ledger = run(open(a))
        steps.forEach((s, i) => {
          const day = Days.addDays(start, s.day), now = i + 1
          if (s.kind === "purchase") {
            ledger = Result.getOrThrow(handle(ledger, purchase(a.id, s.amount, day, s.typed ? now : undefined)))
            rows.push({ day, amount: s.amount, ...(s.typed ? { recordedAt: at(now) } : {}) })
          } else {
            known = { amount: Money.cents(s.amount), day, setAt: at(now) }
            ledger = Result.getOrThrow(handle(ledger, { kind: "setKnownBalance", account: a.id, known, adjustment: id<EntryId>(), today: day }))
          }
          for (let on = known.day; on <= start + 62; on = Days.addDays(on, 1)) {
            const expected = rows.filter((r) => r.day <= on && countsSinceKnown(known, r)).reduce((t, r) => t + r.amount, known.amount as number)
            expect([Days.toIso(on), balanceOn(ledger, a.id, on)]).toEqual([Days.toIso(on), expected])
          }
          expect(total(ledger)).toBe(0)
        })
      }),
      { numRuns: 300 }
    )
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
