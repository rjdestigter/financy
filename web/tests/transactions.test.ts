import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { markAsDone } from "../src/application/dealing.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { beforeDeleting, changeTransaction, deleteTransaction, losesParts, recordTransaction, standsFor } from "../src/application/transactions.ts"
import { fileUnder } from "../src/application/review.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type Account, accountPostings, balanceOn, lineCalled, postingFor, type RecordedEntry, registerRows, type RowPart, tell, type TypedIn, unsound } from "../src/contexts/ledger/index.ts"
import type { ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type CatalogueItemId, type CategoryId, type Cents, Days, type EntryId, type LineId, type Moment, type ReceiptId, type RowId } from "../src/shared-kernel/index.ts"
import { draftOf, readLines } from "../src/ui/split-editor.tsx"
import { $, account, bill, d, ledger, monthly, row, transfer } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

let made = 0
const fresh = (now = 900_000_000) => ({ now: now as Moment, id: () => `FFFFFFFF-0000-4000-9000-${String(++made).padStart(12, "0")}` })
const home = (accounts: ReadonlyArray<Account>, items: ReadonlyArray<ScheduledItem> = [], entries: Parameters<typeof ledger>[1] = []): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return { ...h, ledger: { ...ledger(accounts, entries), categories: h.ledger.categories }, scheduling: { items }, payroll: { ...h.payroll, others: [] } }
}
const uid = (n: number) => `EEEEEEEE-0000-4000-8000-${String(n).padStart(12, "0")}`
const today = d("2026-12-10")
const after = (h: Household, doing: ReturnType<typeof deleteTransaction>): Household => {
  const now = Result.getOrThrow(change(h, Result.getOrThrow(doing).command))
  expect(unsound(now.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(now))).household).toEqual(now)
  return now
}
const why = (doing: ReturnType<typeof deleteTransaction>) => (Result.isFailure(doing) ? doing.failure.message : undefined)
const last = (h: Household): RecordedEntry => h.ledger.entries.findLast((e): e is RecordedEntry => e.kind === "recorded")!
const rowOf = (h: Household): RowId => accountPostings(last(h))[0]!.row
const opened = (h: Household) => tell(h.ledger, rowOf(h))!
const balances = (h: Household, ...of: ReadonlyArray<Account>) => of.map((a) => balanceOn(h.ledger, a.id, today))
const [food, loans] = ["Groceries", "Car loan"].map((name) => demo().ledger.categories.find((c) => c.name === name)!.id) as [CategoryId, CategoryId]

const chequing = () => account("Chequing", 3000, "2026-12-06"), savings = () => account("Savings", 100, "2026-12-06", { kind: "savings" })
const spent = (a: Account, more: Partial<TypedIn> = {}): TypedIn =>
  ({ kind: "spending", account: a.id, amount: $(84.12), day: d("2026-12-09"), category: food, payee: "Corner Grocer", memo: "", ...more })

describe("typing one in", () => {
  it("counts right away, says what it did, and is called something when nobody says what", () => {
    const a = chequing(), b = savings(), h = home([a, b])
    const said = Result.getOrThrow(recordTransaction(h, spent(a), today, fresh())).says
    expect(said).toBe("Recorded Corner Grocer: −$84.12 from Chequing on Dec 9, 2026.")
    expect(balances(after(h, recordTransaction(h, spent(a), today, fresh())), a)).toEqual([$(2915.88)])
    const moved = after(h, recordTransaction(h, spent(a, { kind: "transfer", to: b.id, amount: $(200), payee: " " }), today, fresh()))
    expect(balances(moved, a, b)).toEqual([$(2800), $(300)])
    expect(last(moved).payee).toBe("Transfer to Savings")
    const names = [spent(a, { payee: "" }), spent(a, { payee: "", category: undefined }), spent(a, { payee: "", kind: "moneyIn" })]
      .map((t) => last(after(h, recordTransaction(h, t, today, fresh()))).payee)
    expect(names).toEqual(["Groceries", "Spending", "Money in"])
  })
  it("is the scheduled payment it fits, filed like it, once", () => {
    const a = chequing(), b = savings(), gym = bill("Gym", 45, monthly(9), a, { category: food }), aside = transfer("Set aside", 200, monthly(10), a, b), h = home([a, b], [gym, aside])
    const expected = (h: Household) => householdForecast(h, today).items.filter((i) => i.source.kind === "scheduled" && i.nominal <= today).map((i) => i.name), typed = spent(a, { payee: "Gym", amount: $(45), category: undefined })
    expect(expected(h)).toEqual(["Gym", "Set aside"])
    const doing = recordTransaction(h, typed, today, fresh()), paid = after(h, doing)
    expect(Result.getOrThrow(doing).says).toBe("Recorded Gym: −$45.00 from Chequing on Dec 9, 2026. Counts as Gym on Dec 9, 2026, so it comes off the forecast.")
    expect([expected(paid), tell(paid.ledger, rowOf(paid))!.typed.category]).toEqual([["Set aside"], food])
    expect(opened(after(paid, recordTransaction(paid, typed, today, fresh()))).settles).toBeUndefined()
    // Neither another kind nor another account to go to is the scheduled one.
    const move = spent(a, { kind: "transfer", to: b.id, amount: $(200), payee: "Set aside", category: undefined })
    expect(expected(after(paid, recordTransaction(paid, { ...move, kind: "spending", to: undefined }, today, fresh())))).toEqual(["Set aside"])
    expect(expected(after(paid, recordTransaction(paid, move, today, fresh())))).toEqual([])
  })
  it("not for nothing, not in the future, and not to the same account", () => {
    const a = chequing(), h = home([a])
    const say = (more: Partial<TypedIn>) => why(recordTransaction(h, spent(a, more), today, fresh()))
    expect([say({ amount: $(0) }), say({ day: d("2026-12-11") }), say({ kind: "transfer" }), say({ kind: "transfer", to: a.id })]).toEqual([
      "The amount should be more than zero.", "That's in the future. For something coming up, add it in Scheduled.", "Pick the other account.", "Pick two different accounts."
    ])
  })
})

describe("changing one", () => {
  it("a typed-in one changes as a whole, and a balance set since still has it", () => {
    const a = chequing(), h = home([a])
    const typed = after(h, recordTransaction(h, spent(a, { day: d("2026-12-08") }), today, fresh(100)))
    const set = Result.getOrThrow(change(typed, {
      domain: "ledger",
      command: { kind: "setKnownBalance", account: a.id, known: { amount: $(2900), day: d("2026-12-09"), setAt: 200 as Moment }, adjustment: fresh().id() as EntryId, today }
    }))
    const now = after(set, changeTransaction(set, opened(set), spent(a, { day: d("2026-12-08"), amount: $(90), payee: "Grocer" }), today, fresh(300)))
    expect(balances(now, a)).toEqual([$(2900)])
    expect(tell(now.ledger, rowOf(now))).toMatchObject({ recordedAt: 100, typed: { payee: "Grocer", amount: $(90), category: food } })
    // From one kind to another, and to another account.
    const b = savings(), two = home([a, b]), one = after(two, recordTransaction(two, spent(a), today, fresh()))
    const moved = after(one, changeTransaction(one, opened(one), spent(a, { kind: "transfer", to: b.id, category: undefined }), today, fresh()))
    expect(balances(moved, a, b)).toEqual([$(2915.88), $(184.12)])
    expect(balances(after(moved, changeTransaction(moved, opened(moved), spent(b), today, fresh())), a, b)).toEqual([$(3000), $(15.88)])
  })
  it("FC-72: a loan payment keeps its category when only its note changes, and still stands for its payment", () => {
    const a = chequing(), car = account("Car", -5000, "2026-12-06", { kind: "loan" })
    const h = home([a, car], [{ ...transfer("Car payment", 150, monthly(10), a, car), category: loans }])
    const due = householdForecast(h, today).items.find((i) => i.name === "Car payment")!
    const paid = after(h, markAsDone(h, due, today, fresh()))
    const opened = tell(paid.ledger, accountPostings(last(paid))[1]!.row)!
    expect(opened.typed).toMatchObject({ kind: "transfer", account: a.id, to: car.id, amount: $(150) })
    expect(standsFor(paid, opened)).toBe("Counts as Car payment on Dec 10, 2026, so it comes off the forecast.")
    // Typed in, it's filed the same.
    const [typedIn] = accountPostings(last(after(h, recordTransaction(h, spent(a, { kind: "transfer", to: car.id, amount: $(150), day: today, payee: "Car payment", category: undefined }), today, fresh()))))
    expect([typedIn!.filedUnder, typedIn!.settles]).toEqual([loans, accountPostings(last(paid))[0]!.settles])
    const noted = after(paid, changeTransaction(paid, opened, { ...opened.typed, memo: "early" }, today, fresh()))
    const [left, arrived] = accountPostings(last(noted))
    expect([left!.filedUnder, left!.settles?.item, arrived!.filedUnder]).toEqual([loans, h.scheduling.items[0]!.id, undefined])
    const unlinked = after(paid, changeTransaction(paid, opened, opened.typed, today, fresh(), { unlink: true }))
    expect(householdForecast(unlinked, today).items.some((i) => i.nominal === today)).toBe(true)
  })
  it("one changed only in its note is otherwise what it was, whatever it's made of", () => {
    const a = chequing(), b = savings()
    const noteOnly = (e: RecordedEntry) => {
      const h = home([a, b], [], [e]), was = opened(h)
      const now = after(h, changeTransaction(h, was, { ...was.typed, memo: "new" }, today, fresh()))
      const { id: _, ...entry } = last(now)
      expect(balances(now, a, b)).toEqual(balances(h, a, b))
      return entry
    }
    const side = (account: Account, amount: number, more = {}) =>
      ({ to: "account" as const, account: account.id, amount: $(amount), row: uid(account.name.length) as RowId, recordedAt: 5 as Moment, ...more })
    const line = (amount: number, name: string) => ({ amount: $(amount), category: food, line: { id: uid(name.length) as LineId, name } })
    const base = { kind: "recorded" as const, id: uid(1) as EntryId, day: d("2026-12-08"), payee: "It", memo: "old", isMove: false }
    const all: Array<Omit<RecordedEntry, "id">> = [
      // Seen only where it came in.
      { ...base, isMove: true, postings: [side(a, 500), { to: "transit", amount: $(-500) }] },
      { ...base, isMove: true, postings: [side(a, -500, { filedUnder: loans }), { to: "transit", amount: $(500), category: loans }] },
      // A receipt, all in lines.
      { ...base, postings: [side(a, -30, { filedUnder: food, receipt: uid(3) }), { to: "category", ...line(20, "Apples") }, { to: "category", ...line(10, "Milk") }] },
      { ...base, postings: [side(a, -30, { parts: [line(-20, "Apples"), line(-10, "Milk")] }), { to: "unfiled", amount: $(30) }] },
      // The two sides on different days, in other words.
      { ...base, isMove: true, postings: [side(a, -500), side(b, 500, { day: d("2026-12-09"), payee: "From chequing" })] }
    ]
    all.push(
      // An older one seen from one side, in lines.
      { ...base, isMove: true, postings: [side(a, -30), { to: "transit", ...line(20, "Principal") }, { to: "transit", amount: $(10) }] },
      // Filed where it arrived.
      { ...base, isMove: true, postings: [side(a, -30), side(b, 30, { filedUnder: loans, parts: [line(20, "Apples"), line(10, "Milk")] })] }
    )
    for (const e of all) {
      const { id: _, ...given } = { ...base, ...e }
      // The side that arrived had the entry's note too, and keeps it.
      const expected = { ...given, memo: "new", postings: given.postings.map((p) => p.to === "account" && p.account === b.id ? { ...p } : p) }
      expect(noteOnly({ ...base, ...e })).toEqual(expected)
    }
  })
  it("the tax kept back from a withdrawal stays when its amount or account changes", () => {
    const a = chequing(), b = savings(), other = account("Other", 0, "2026-12-06"), tax = demo().ledger.categories.find((c) => c.role === "incomeTax")!.id
    const h = home([a, b, other], [], [{
      kind: "recorded", id: uid(1) as EntryId, day: d("2026-12-08"), payee: "Withdrawal", memo: "", isMove: true,
      postings: [
        { to: "account", account: b.id, amount: $(-1250), row: uid(2) as RowId, recordedAt: 5 as Moment }, { to: "account", account: a.id, amount: $(1000), row: uid(3) as RowId, recordedAt: 5 as Moment },
        { to: "category", category: tax, amount: $(250) }
      ]
    }]), was = opened(h)
    for (const more of [{ amount: $(1260) }, { to: other.id }]) {
      const now = last(after(h, changeTransaction(h, was, { ...was.typed, ...more }, today, fresh())))
      expect(now.postings).toContainEqual({ to: "category", category: tax, amount: $(250) })
      expect(accountPostings(now)[1]!.amount).toBe((more.amount ?? $(1250)) - $(250))
    }
    expect(why(changeTransaction(h, was, { ...was.typed, amount: $(250) }, today, fresh()))).toBe("$250.00 of it was kept back, so it should be more than that.")
  })
  it("a move seen only where it came in gets its other side, the right way round", () => {
    const a = chequing(), b = savings()
    const h = home([a, b], [], [{
      kind: "recorded", id: uid(1) as EntryId, day: d("2026-12-08"), payee: "", memo: "", isMove: true,
      postings: [{ to: "account", account: a.id, amount: $(500), row: uid(2) as RowId, recordedAt: 5 as Moment }, { to: "transit", amount: $(-500) }]
    }]), was = opened(h)
    const now = after(h, changeTransaction(h, was, { ...was.typed, to: b.id }, today, fresh()))
    expect([balances(h, a, b), balances(now, a, b)]).toEqual([[$(3500), $(100)], [$(3500), $(-400)]])
    expect(last(now).payee).toBe("Transfer from Savings")
  })
  it("a receipt moves along to another account, and stays with its own side of a transfer turned round", () => {
    const a = chequing(), b = savings(), receipts = (x: Household) => accountPostings(last(x)).map((p) => [p.account, p.receipt])
    const side = (of: Account, amount: number, n: number) =>
      ({ to: "account" as const, account: of.id, amount: $(amount), row: uid(n) as RowId, recordedAt: 5 as Moment, receipt: uid(n + 10) as ReceiptId })
    const base = { kind: "recorded" as const, id: uid(1) as EntryId, day: d("2026-12-08"), payee: "It", memo: "" }
    const bought = home([a, b], [], [{ ...base, isMove: false, postings: [side(a, -30, 3), { to: "category", category: food, amount: $(30) }] }])
    expect(receipts(after(bought, changeTransaction(bought, opened(bought), { ...opened(bought).typed, account: b.id }, today, fresh())))).toEqual([[b.id, uid(13)]])
    const moved = home([a, b], [], [{ ...base, isMove: true, postings: [side(a, -30, 3), side(b, 30, 4)] }]), was = opened(moved)
    expect(receipts(after(moved, changeTransaction(moved, was, { ...was.typed, account: b.id, to: a.id }, today, fresh())))).toEqual([[b.id, uid(14)], [a.id, uid(13)]])
    // Seen only where it arrived, until where it's from is told: the receipt is still that side's alone.
    const arrived = home([a, b], [], [{ kind: "recorded", id: uid(9) as EntryId, day: d("2026-12-08"), payee: "Transfer", memo: "", isMove: true, postings: [side(b, 30, 5), { to: "transit", amount: $(-30) }] }])
    const told = after(arrived, changeTransaction(arrived, opened(arrived), { ...opened(arrived).typed, to: a.id }, today, fresh()))
    expect(receipts(told).filter(([, r]) => r !== undefined)).toEqual([[b.id, uid(15)]])
  })
  it("nothing is typed in for a mortgage, but what's there can be changed", () => {
    const a = chequing(), owed = account("Mortgage", -900, "2026-12-06", { kind: "mortgage" })
    const h = home([a, owed], [], [row(a, -100, "2026-12-08", undefined, owed)]), was = opened(h)
    expect(why(recordTransaction(h, spent(owed), today, fresh()))).toContain("Pick another account")
    expect(why(recordTransaction(h, spent(a, { kind: "transfer", to: owed.id }), today, fresh()))).toContain("Pick another account")
    expect(why(changeTransaction(h, was, { ...was.typed, memo: "x" }, today, fresh()))).toBeUndefined()
  })
  it("UA-78: an imported one keeps its amount, day and account, whatever is asked", () => {
    const a = chequing(), h = home([a], [], [row(a, -84.12, "2026-12-08", undefined, undefined, { bank: { fingerprint: "x", description: "GROCER 12" } })])
    const now = after(h, changeTransaction(h, opened(h), spent(a, { amount: $(1), day: d("2026-12-01"), payee: "Grocer" }), today, fresh()))
    expect(balances(now, a)).toEqual(balances(h, a))
    expect(tell(now.ledger, rowOf(now))!.typed).toMatchObject({ amount: $(84.12), day: d("2026-12-08"), payee: "Grocer", category: food })
    expect(tell(after(h, fileUnder(h, rowOf(h), food, fresh(), { learns: false })).ledger, rowOf(h))!.typed.category).toBe(food)
  })
})

describe("split into lines", () => {
  const part = (amount: number, name: string, category?: CategoryId) => ({ amount: $(amount), category, line: { id: uid(name.length + 40) as LineId, name } })
  const partsOf = (h: Household) => registerRows(last(h))[0]!.parts.map((p) => [p.amount / 100, p.category, p.line?.name])
  it("DM-13: what the lines leave over goes with the payment's category, and all of it is told back the same", () => {
    const a = chequing(), h = home([a]), typed = spent(a, { amount: $(20), lines: [part(6.5, "Milk", loans), part(4.25, "Soap")] })
    const now = after(h, recordTransaction(h, typed, today, fresh())), was = opened(now)
    expect(partsOf(now)).toEqual([[-6.5, loans, "Milk"], [-4.25, food, "Soap"], [-9.25, food, undefined]])
    expect(was.typed.lines).toEqual(typed.lines)
    // The line that says "as above" goes along to another category, and the left over with another amount.
    const other = h.ledger.categories.find((c) => c.id !== food && c.id !== loans)!.id
    const moved = after(now, changeTransaction(now, was, { ...was.typed, category: other, amount: $(30) }, today, fresh()))
    expect(partsOf(moved)).toEqual([[-6.5, loans, "Milk"], [-4.25, other, "Soap"], [-19.25, other, undefined]])
    // Without its lines it's one again.
    expect(partsOf(after(now, changeTransaction(now, was, { ...was.typed, lines: undefined }, today, fresh())))).toEqual([[-20, food, undefined]])
    expect(balances(now, a)).toEqual([$(2980)])
  })
  it("lines that are all of it, a discount among them, keep the payment's own category, and money in has them too", () => {
    const a = chequing(), h = home([a]), lines = [part(25, "Shoes", loans), part(-5, "Coupon")]
    for (const kind of ["spending", "moneyIn"] as const) {
      const now = after(h, recordTransaction(h, spent(a, { kind, amount: $(20), lines }), today, fresh())), sign = kind === "moneyIn" ? 1 : -1
      expect(partsOf(now)).toEqual([[25 * sign, loans, "Shoes"], [-5 * sign, food, "Coupon"]])
      expect(opened(now).typed).toMatchObject({ kind, category: food, lines })
      expect(Result.getOrThrow(read(writeHousehold(now))).household).toEqual(now)
    }
  })
  it("UA-79: more than the payment is refused, also for an imported one, whose lines can change", () => {
    const a = chequing(), h = home([a], [], [row(a, -80, "2026-12-08", undefined, undefined, { bank: { fingerprint: "x" } })]), was = opened(h)
    const over = "The lines add up to $90.00, $10.00 more than the $80.00 total."
    expect(why(changeTransaction(h, was, { ...was.typed, lines: [part(90, "TV")] }, today, fresh()))).toBe(over)
    expect(why(recordTransaction(h, spent(a, { amount: $(80), lines: [part(90, "TV")] }), today, fresh()))).toBe(over)
    const split = after(h, changeTransaction(h, was, { ...was.typed, category: food, lines: [part(55, "TV", loans)] }, today, fresh()))
    expect(partsOf(split)).toEqual([[-55, loans, "TV"], [-25, food, undefined]])
    expect(accountPostings(last(split))[0]).toMatchObject({ bank: { fingerprint: "x" }, amount: $(-80) })
  })
  it("a statement's row of nothing, split into what was bought and a discount, keeps which is which", () => {
    const a = chequing(), line = (n: number, name: string) => ({ id: uid(n) as LineId, name })
    const h = home([a], [], [{ kind: "recorded", id: uid(1) as EntryId, day: d("2026-12-08"), payee: "Store", memo: "", isMove: false, postings: [
      { to: "account", account: a.id, amount: $(0), row: uid(2) as RowId, bank: { fingerprint: "x" } },
      { to: "category", category: food, amount: $(20), line: line(3, "Milk") }, { to: "category", category: food, amount: $(-20), line: line(4, "Coupon") }
    ] }]), was = opened(h), had = partsOf(h), lines = was.typed.lines!
    expect(lines.map((l) => l.amount)).toEqual([$(20), $(-20)])
    const more = lines.map((l, i) => (i === 0 ? { ...l, line: { ...l.line, quantity: 2 } } : l))
    expect(partsOf(after(h, changeTransaction(h, was, { ...was.typed, lines: more }, today, fresh())))).toEqual(had)
  })
  it("parts that aren't lines stay with a note, and saving them another way says they become one", () => {
    const a = chequing(), base = { kind: "recorded" as const, id: uid(1) as EntryId, day: d("2026-12-08"), payee: "Roof", memo: "", isMove: false }
    const h = home([a], [], [{ ...base, postings: [
      { to: "account", account: a.id, amount: $(-30), row: uid(2) as RowId }, { to: "category", category: food, amount: $(20) }, { to: "category", category: loans, amount: $(10) }
    ] }]), was = opened(h)
    const loses = (more: Partial<TypedIn>) => losesParts(was, { ...was.typed, ...more })
    expect([was.isInParts, loses({ memo: "x" }), loses({ amount: $(31) }), loses({ category: loans }), loses({ lines: [part(5, "Nails")] })]).toEqual([true, false, true, true, true])
    expect(partsOf(after(h, changeTransaction(h, was, { ...was.typed, memo: "x" }, today, fresh())))).toEqual([[-20, food, undefined], [-10, loans, undefined]])
  })
  it("a line nobody touched is kept to the letter, however it was written", () => {
    const odd = [{ ...part(3, "Milk "), line: { ...part(3, "Milk ").line, unit: "", quantity: 1.23456 } }, part(0, "")]
    expect(readLines(odd.map(draftOf))).toEqual({ lines: odd })
    expect(readLines([{ ...draftOf(odd[0]!), amount: "4" }])).toMatchObject({ lines: [{ amount: $(4), line: { name: "Milk", quantity: 1.23456 } }] })
  })
  it("a quantity that can't be kept is said, on a line with nothing else too", () => {
    const typed = { ...draftOf(part(0, "")), was: undefined, amount: "" }, field = (more: object) => readLines([{ ...typed, ...more }] as never)
    expect(field({})).toEqual({ lines: undefined })
    expect(field({ amount: "0", quantity: "lots" })).toMatchObject({ message: "Type a number." })
    expect(field({ quantity: "lots" })).toMatchObject({ field: expect.stringMatching(/^amount:/) })
    expect(field({ unit: "kg" })).toMatchObject({ field: expect.stringMatching(/^amount:/) })
    expect(field({ name: "Milk", amount: "4", quantity: "9".repeat(309) })).toMatchObject({ message: "Type a number." })
  })
  it("a line by another name isn't the item it was", () => {
    const line = { ...part(1, "Oat milk").line, item: uid(77) as CatalogueItemId, quantity: 2 }
    expect(lineCalled(line, " oat  MILK").item).toBe(line.item)
    expect(lineCalled(line, "Soy milk")).toEqual({ id: line.id, name: "Soy milk", quantity: 2 })
  })
})

describe("changed elsewhere", () => {
  it("UA-80: a sheet left open doesn't write over what changed since", () => {
    const a = chequing(), h = home([a]), one = after(h, recordTransaction(h, spent(a), today, fresh())), was = opened(one)
    const other = after(one, recordTransaction(one, spent(a, { payee: "Other" }), today, fresh()))
    expect(after(other, changeTransaction(other, was, spent(a, { memo: "x" }), today, fresh())).ledger.entries).toHaveLength(3)
    const changed = after(one, changeTransaction(one, was, spent(a, { amount: $(5) }), today, fresh()))
    expect(why(changeTransaction(changed, was, spent(a), today, fresh()))).toContain("changed somewhere else")
  })
})

describe("deleting one", () => {
  it("puts earlier balances back in a file saved before openings said where they're from", () => {
    const a = chequing(), h = home([a], [], [row(a, -30, "2026-11-10")])
    const old = JSON.parse(writeHousehold(h)) as { ledger: { entries: Array<Record<string, unknown>> } }
    for (const e of old.ledger.entries) delete e["workedBackFrom"]
    const read_ = Result.getOrThrow(read(JSON.stringify(old))).household
    expect(read_).toEqual(h)
    const now = after(read_, deleteTransaction(read_, opened(read_), fresh()))
    expect(["2026-11-10", "2026-11-30", "2026-12-06"].map((x) => balanceOn(now.ledger, a.id, d(x)))).toEqual([$(3000), $(3000), $(3000)])
  })
  it("FC-67: marked and then deleted, everything is what it was", () => {
    const a = chequing(), b = savings()
    const h = home([a, b], [bill("Rent", 1500, monthly(10), a), transfer("Save", 200, monthly(10), a, b)])
    const ahead = (x: Household) => householdForecast(x, today, { through: Days.addMonths(today, 3) })
    for (const name of ["Rent", "Save"]) {
      const marked = after(h, markAsDone(h, ahead(h).items.find((i) => i.name === name)!, today, fresh()))
      expect(after(marked, deleteTransaction(marked, opened(marked), fresh()))).toEqual(h)
    }
  })
  it("filed under another category, a receipt's lines stay, and only those with a category of their own keep it", () => {
    const a = chequing(), line = (name: string) => ({ id: uid(name.length) as LineId, name, quantity: 2 })
    const milk = { amount: $(-10), line: { ...line("Milk"), followsPayment: true } }, soap = { amount: $(-15), category: loans, line: line("Soap!") }
    const made = (cents: Cents, bank: object, parts: ReadonlyArray<RowPart>): RecordedEntry =>
      ({ kind: "recorded", id: uid(1) as EntryId, day: d("2026-12-08"), payee: "Superstore", memo: "", isMove: false, postings: [{ to: "account", account: a.id, amount: cents, row: uid(2) as RowId, ...bank }, ...parts.map(postingFor)] })
    for (const bank of [{ bank: { fingerprint: "x" } }, {}]) {
      const h = home([a], [], [made($(-30), bank, [milk, soap, { amount: $(-5) }])]), id = rowOf(h)
      const filed = [{ ...milk, category: food }, soap, { amount: $(-5), category: food }]
      expect(registerRows(last(after(h, fileUnder(h, id, food, fresh(), { learns: false }))))[0]!.parts).toEqual(filed)
      const was = opened(h), changed = after(h, changeTransaction(h, was, { ...was.typed, category: food }, today, fresh()))
      expect(registerRows(last(changed))[0]!.parts).toEqual(filed)
    }
    // Lines that are all of it: the payment's own category stays known.
    const whole = home([a], [], [made($(-25), {}, [milk, soap])])
    expect(opened(after(whole, fileUnder(whole, rowOf(whole), food, fresh(), { learns: false }))).typed.category).toBe(food)
  })
  it("a transfer whose imported side stays keeps what that was for", () => {
    const a = chequing(), b = savings(), parts = [{ amount: $(-20), category: loans }, { amount: $(-10), category: food }]
    const h = home([a, b], [], [row(a, -30, "2026-12-08", undefined, b, { bank: { fingerprint: "x" }, parts })])
    const arrived = tell(h.ledger, accountPostings(last(h))[1]!.row)!, now = after(h, deleteTransaction(h, arrived, fresh()))
    expect(balances(now, a, b)).toEqual([$(2970), $(100)])
    expect(registerRows(last(now)).map((r) => r.parts)).toEqual([parts])
  })
  it("one changed elsewhere while it was asked about stays", () => {
    const a = chequing(), h = home([a]), one = after(h, recordTransaction(h, spent(a), today, fresh())), was = opened(one)
    const changed = after(one, changeTransaction(one, was, spent(a, { amount: $(5) }), today, fresh()))
    expect(why(deleteTransaction(changed, was, fresh()))).toContain("changed somewhere else")
  })
  it("says what comes of it first", () => {
    const a = chequing(), b = savings(), h = home([a, b], [], [row(a, -5, "2026-12-08", undefined, undefined, { bank: { fingerprint: "x" } })])
    expect(beforeDeleting(tell(h.ledger, rowOf(h))!)).toContain("importing that statement again brings it back")
    const typed = after(h, recordTransaction(h, spent(a, { kind: "transfer", to: b.id }), today, fresh()))
    expect(beforeDeleting(tell(typed.ledger, rowOf(typed))!)).toBe("Balances go back to what they were without it. Both sides of the transfer are removed.")
    expect(why(deleteTransaction(home([a]), opened(h), fresh()))).toBe("That transaction isn't there any more.")
  })
})
