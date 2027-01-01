import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { alikeAfter, fileAlike, offerWords } from "../src/application/alike.ts"
import type { Dealing } from "../src/application/dealing.ts"
import { fileUnder } from "../src/application/review.ts"
import { usualCategories } from "../src/application/usual-categories.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { byRules } from "../src/contexts/importing/index.ts"
import { register, type RegisterRow } from "../src/contexts/ledger/index.ts"
import { type Cents, Days, type Moment, type PartId, type RowId } from "../src/shared-kernel/index.ts"
import { demo } from "./support/fixtures.ts"

const today = Days.fromIso("2026-12-07")!, fresh = () => ({ now: 0 as Moment, id: () => crypto.randomUUID().toUpperCase() })
const does = (h: Household, dealing: Dealing) => Result.getOrThrow(change(h, Result.getOrThrow(dealing).command))
const called = (h: Household, name: string) => h.ledger.categories.find((c) => c.name === name)!.id
const at = (h: Household, row: RowId) => register(h.ledger).find((r) => r.row === row)!
/** A payee with several plain transactions in one category, and the latest of them. */
const several = (h: Household): { readonly last: RegisterRow; readonly all: ReadonlyArray<RegisterRow> } => {
  const groups = Map.groupBy(register(h.ledger).filter((r) => !r.isMove && r.category !== undefined && r.parts.every((p) => !p.line)), (r) => `${r.payee}|${r.category}`)
  const all = [...groups.values()].toSorted((a, b) => b.length - a.length)[0]!
  return { all, last: all.at(-1)! }
}
/** As if it came from a bank, which the ones typed in didn't. */
const imported = (h: Household): Household => ({ ...h, importing: { ...h.importing, payeeRules: [] }, ledger: { ...h.ledger, entries: h.ledger.entries.map((e) => (
  e.kind === "recorded" ? { ...e, postings: e.postings.map((p) => (p.to === "account" ? { ...p, bank: { ...p.bank, description: e.payee } } as typeof p : p)) } : e)) } })

describe("the others like one that was filed", () => {
  const h = imported(demo()), { all, last } = several(h), to = called(h, "Gifts & donations")
  it("are offered where the first one was, and change only when they're picked", () => {
    const filed = does(h, fileUnder(h, last.row, to, fresh(), { learns: false })), alike = alikeAfter(h, filed)!
    expect([alike.payee, alike.category, alike.others.map((r) => r.row)]).toEqual([last.payee, to, all.slice(0, -1).map((r) => r.row).toReversed()])
    expect(offerWords(alike)).toBe(`Change the other ${all.length - 1} from ${last.payee} too…`)
    const [left, ...picked] = alike.others, done = does(filed, fileAlike(filed, alike, new Set(picked.map((r) => r.row)), false, fresh()))
    expect(picked.map((r) => at(done, r.row).category)).toEqual(picked.map(() => to))
    expect([at(done, left!.row).category, done.importing.payeeRules]).toEqual([last.category, []])
    // No amount, day or balance is any other.
    expect(register(done.ledger).map((r) => [r.amount, r.day, r.payee, r.memo])).toEqual(register(h.ledger).map((r) => [r.amount, r.day, r.payee, r.memo]))
  })
  it("leave alone what changed while the list was open", () => {
    const filed = does(h, fileUnder(h, last.row, to, fresh(), { learns: false })), alike = alikeAfter(h, filed)!, all = new Set(alike.others.map((r) => r.row))
    const [moved, ...rest] = alike.others, elsewhere = called(h, "Groceries"), since = does(filed, fileUnder(filed, moved!.row, elsewhere, fresh(), { learns: false }))
    const dealt = fileAlike(since, alike, all, false, fresh()), done = does(since, dealt)
    expect([at(done, moved!.row).category, ...rest.map((r) => at(done, r.row).category)]).toEqual([elsewhere, ...rest.map(() => to)])
    expect(Result.getOrThrow(dealt).says).toContain("1 changed in the meantime and stays as it is.")
    expect(Result.isFailure(fileAlike(since, alike, new Set([moved!.row]), false, fresh()))).toBe(true)
    expect(Result.getOrThrow(fileAlike(since, alike, new Set([moved!.row]), true, fresh())).says).toBe(`${last.payee} will go to Gifts & donations from now on. 1 changed in the meantime and stays as it is.`)
    // So does one that got a note, though it's where it was.
    const noted = Result.getOrThrow(change(filed, { domain: "ledger", command: { kind: "fileRow", row: moved!.row, payee: moved!.payee, memo: "for the office", parts: moved!.parts } }))
    expect(at(does(noted, fileAlike(noted, alike, all, false, fresh())), moved!.row)).toMatchObject({ category: last.category, memo: "for the office" })
  })
  it("leave out one that's split between categories", () => {
    const other = all[0]!, half = Math.trunc(other.amount / 2) as Cents, parts = [{ amount: half, category: last.category! }, { amount: (other.amount - half) as Cents, category: called(h, "Groceries") }]
    const split = Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "fileRow", row: other.row, payee: other.payee, memo: other.memo, parts } }))
    expect(alikeAfter(split, does(split, fileUnder(split, last.row, to, fresh(), { learns: false })))!.others.map((r) => r.row)).not.toContain(other.row)
  })
  it("go by what the bank calls it, not by a name that was typed along with it", () => {
    const old = { ...h, ledger: { ...h.ledger, entries: h.ledger.entries.map((e) => (e.kind === "recorded" ? { ...e, memo: "", postings: e.postings.map((p) => (p.to === "account" ? { ...p, bank: { fingerprint: `f${e.id}` } } as typeof p : p)) } : e)) } }
    const it = at(old, last.row), filed = Result.getOrThrow(change(old, { domain: "ledger", command: { kind: "fileRow", row: it.row, payee: "My nickname", memo: "", parts: it.parts.map((p) => ({ ...p, category: to })) } }))
    const done = does(filed, fileAlike(filed, alikeAfter(old, filed)!, new Set(), true, fresh()))
    expect(done.importing.payeeRules.map((r) => r.contains)).toEqual([[last.payee.toLowerCase()]])
  })
  it("say when the ones to come go there already, and take the place of a rule that sends them elsewhere", () => {
    const goes = (x: Household) => byRules(x.importing.payeeRules, last.payee, last.account).filedBy?.categoryID
    const learnt = does(h, fileUnder(h, last.row, to, fresh(), { learns: true }))
    expect([goes(learnt), alikeAfter(h, learnt)!.next]).toEqual([to, "already"])
    const wide = { id: "r1" as PartId, contains: [last.payee.slice(0, 4)], isTransfer: false, categoryID: last.category! }
    for (const payeeRules of [[], [wide], [wide, { ...wide, id: "r2" as PartId, contains: [last.payee.toLowerCase()], whole: true }], [{ ...wide, contains: [last.payee.toLowerCase()], whole: true, renameTo: "Shop" }]]) {
      const ruled = { ...h, importing: { ...h.importing, payeeRules } }, filed = does(ruled, fileUnder(ruled, last.row, to, fresh(), { learns: false })), alike = alikeAfter(ruled, filed)!
      expect(alike.next).toBe("ifAsked")
      const done = does(filed, fileAlike(filed, alike, new Set(), true, fresh())), { payeeRules: after } = done.importing
      expect(goes(done)).toBe(to)
      // A rule for more payees than this one is still there for the others, and a name it gives is still given.
      expect(after.filter((r) => r.id === wide.id && r.whole === undefined)).toEqual(payeeRules.filter((r) => r.id === wide.id && !("whole" in r)))
      expect(after.find((r) => r.renameTo)?.renameTo).toBe(payeeRules.some((r) => "renameTo" in r) ? "Shop" : undefined)
    }
  })
  it("keep the name that's given now when a rule for them goes first", () => {
    const wide = { id: "r1" as PartId, contains: [last.payee.slice(0, 4)], isTransfer: false, categoryID: last.category!, renameTo: "Shop" }, exact = { id: "r2" as PartId, contains: [last.payee.toLowerCase()], whole: true, isTransfer: false, renameTo: "Old nickname" }
    const ruled = { ...h, importing: { ...h.importing, payeeRules: [wide, exact] } }, filed = does(ruled, fileUnder(ruled, last.row, to, fresh(), { learns: false }))
    const done = does(filed, fileAlike(filed, alikeAfter(ruled, filed)!, new Set(), true, fresh())), by = byRules(done.importing.payeeRules, last.payee, last.account)
    expect([by.filedBy?.categoryID, by.name]).toEqual([to, "Shop"])
    // And what one account calls them isn't what they're called in another.
    const scoped = { id: "r3" as PartId, contains: [last.payee.toLowerCase()], isTransfer: false, renameTo: "Office", accountID: last.account }, { renameTo: _, ...files } = wide
    const office = { ...h, importing: { ...h.importing, payeeRules: [files, scoped, exact] } }, then = does(office, fileUnder(office, last.row, to, fresh(), { learns: false }))
    const { payeeRules } = does(then, fileAlike(then, alikeAfter(office, then)!, new Set(), true, fresh())).importing, other = h.ledger.accounts.find((a) => a.id !== last.account)!.id
    expect([last.account, other].map((a) => byRules(payeeRules, last.payee, a)).map((b) => [b.filedBy?.categoryID, b.name])).toEqual([[to, "Office"], [to, "Old nickname"]])
  })
  it("aren't offered for a merged category, for a change that files nothing, or once there are none left", () => {
    const merged = Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "mergeCategory", category: last.category!, into: to } }))
    expect([alikeAfter(h, merged), alikeAfter(h, h)]).toEqual([undefined, undefined])
    const before = does(h, fileUnder(h, last.row, to, fresh(), { learns: false })), since = Result.getOrThrow(change(before, { domain: "ledger", command: { kind: "mergeCategory", category: to, into: last.category! } }))
    expect(Result.isFailure(fileAlike(since, alikeAfter(h, before)!, new Set(), true, fresh()))).toBe(true)
    const filed = does(h, fileUnder(h, last.row, to, fresh(), { learns: true })), alike = alikeAfter(h, filed)!
    const done = does(filed, fileAlike(filed, alike, new Set(alike.others.map((r) => r.row)), false, fresh()))
    expect(alikeAfter(filed, done)).toBeUndefined()
  })
})

describe("the likely categories", () => {
  const h = demo(), { last } = several(h)
  it("begin with where its payee went, and never have the one it's in, one put away, or one for money the other way", () => {
    const usual = usualCategories(h, { payee: last.payee.toUpperCase(), amount: last.amount }, today)
    expect([usual[0], usual.length, new Set(usual).size]).toEqual([last.category, 4, 4])
    expect(usualCategories(h, last, today)).not.toContain(last.category)
    const put = { ...h, ledger: { ...h.ledger, categories: h.ledger.categories.map((c) => (c.id === last.category ? { ...c, archived: true } : c)) } }
    expect(usualCategories(put, { payee: last.payee, amount: last.amount }, today)).not.toContain(last.category)
    // The latest is by its day, not by when it was recorded.
    expect(usualCategories({ ...h, ledger: { ...h.ledger, entries: h.ledger.entries.toReversed() } }, { payee: "", amount: last.amount }, today)).toEqual(usualCategories(h, { payee: "", amount: last.amount }, today))
    expect(usualCategories(h, { payee: "", amount: 1 as Cents }, today)).not.toContain(called(h, "Groceries"))
  })
})
