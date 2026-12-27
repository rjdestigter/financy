import { Result } from "effect"
import * as fc from "fast-check"
import { describe, expect, it } from "vitest"
import type { Dealt, NotDealt } from "../src/application/dealing.ts"
import { importFile } from "../src/application/import-file.ts"
import {
  changeRule, fileAllLike, fileUnder, keepFiledByRules, newRule, placesNamed, placesToFile, reapplyRules, reviewList, reviewRows, settled, shownAtOnce, suggestions, takeSuggestion, teaching
} from "../src/application/review.ts"
import { changeTransaction, openTransaction } from "../src/application/transactions.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type PayeeRule, textsShown, textsTyped } from "../src/contexts/importing/index.ts"
import { type Account, balancesOn, register, type RegisterRow, type ReviewChoice, unsound } from "../src/contexts/ledger/index.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { type CategoryId, Days, type Moment, type PartId, type RowId } from "../src/shared-kernel/index.ts"
import { account, d, ledger } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* Clearing what an import left, and the rules that come of it. */

let made = 0
const id = () => `ABCDEFAB-0000-4000-A000-${String(++made).padStart(12, "0")}`
const fresh = { now: 900_000_000 as Moment, id }, today = d("2026-12-07"), learns = { learns: true }
const category = (name: string): CategoryId => demo().ledger.categories.find((c) => c.name === name)!.id
const groceries = category("Groceries"), coffee = category("Coffee"), to = (c: CategoryId): ReviewChoice => ({ kind: "category", category: c })
const rule = (contains: string, more: Partial<PayeeRule> = {}): PayeeRule => ({ id: id() as PartId, contains: [contains], isTransfer: false, ...more })
const chequing = (): Account => account("Chequing", 3000, "2026-12-06")
const home = (a: Account, rules: ReadonlyArray<PayeeRule> = []): Household => {
  const { mortgage: _, retirement: __, ...h } = demo()
  return {
    ...h, ledger: { ...ledger([a]), categories: h.ledger.categories }, scheduling: { items: [] }, payroll: {}, billing: [],
    importing: { links: [{ account: a.id, importKey: "cheq-0" }], payeeRules: rules, history: [] }
  }
}
const sound = (h: Household): Household => {
  expect(unsound(h.ledger)).toBeUndefined()
  expect(Result.getOrThrow(read(writeHousehold(h))).household).toEqual(h)
  return h
}
/** Rows as a download has them, the latest first. */
const bring = (h: Household, ...rows: ReadonlyArray<readonly [day: string, words: string, dollars: number]>): Household => {
  const text = `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n${
    rows.map(([day, words, n]) => `"cheq-0",${day.slice(5, 7)}/${day.slice(8)}/${day.slice(0, 4)},"${words}",,${n < 0 ? -n : ""},${n > 0 ? n : ""},`).join("\n")}\n`
  return sound(Result.getOrThrow(change(h, Result.getOrThrow(importFile(h, { name: "download.csv", text }, today, fresh)).command)))
}
const does = (h: Household, doing: Result.Result<Dealt, NotDealt>) => {
  const { command, says } = Result.getOrThrow(doing)
  return { says, h: sound(Result.getOrThrow(change(h, command))) }
}
const whyNot = (doing: Result.Result<Dealt, NotDealt>) => (Result.isFailure(doing) ? doing.failure.message : undefined)
const waiting = (h: Household) => reviewList(h).shown.map((r) => r.payee)
const called = (h: Household, payee: string): RegisterRow => register(h.ledger).find((r) => r.payee === payee)!
const only = (h: Household, ...payees: ReadonlyArray<string>) => new Set(register(h.ledger).filter((r) => payees.includes(r.payee)).map((r) => r.row))
const rulesIn = (h: Household) => h.importing.payeeRules.map((r) => [r.contains.join(), r.whole ?? false, r.categoryID ?? (r.isTransfer ? "transfer" : undefined), r.renameTo])

describe("the list", () => {
  const h = () => bring(home(chequing(), [rule("bakery", { categoryID: groceries })]),
    ["2026-12-05", "BAKERY 9", -9], ["2026-12-04", "KIOSK", -4], ["2026-12-04", "BOOKS", -31], ["2026-12-01", "BAKERY 1", -5], ["2026-11-30", "PARKING", -2])
  it("IM-68: what needs a category comes first, then what rules filed, each the latest first", () => {
    const list = reviewList(h())
    expect(list.shown.map((r) => r.payee)).toEqual([expect.stringMatching(/KIOSK|BOOKS/), expect.stringMatching(/KIOSK|BOOKS/), "PARKING", "BAKERY 9", "BAKERY 1"])
    expect(list.says).toBe("New from your imports. 3 need a category. 2 were filed by your rules: check they're right.")
  })
  it("says it for one of each, and nothing when all is done", () => {
    const one = bring(home(chequing(), [rule("bakery", { categoryID: groceries })]), ["2026-12-05", "BAKERY 9", -9], ["2026-12-04", "KIOSK", -4])
    expect(reviewList(one).says).toBe("New from your imports. 1 needs a category. 1 was filed by your rules: check it's right.")
    const kept = does(one, keepFiledByRules(one, fresh))
    expect([kept.says, called(kept.h, "BAKERY 9").category, reviewList(kept.h).says]).toEqual(["Kept BAKERY 9 as your rules filed it.", groceries, "New from your imports. 1 needs a category."])
    const done = does(kept.h, reviewRows(kept.h, only(kept.h, "KIOSK"), { kind: "leaveAsIs" }, fresh, learns))
    expect([done.says, reviewList(done.h), done.h.importing.payeeRules.length]).toEqual([
      "Left KIOSK without a category. It's off the list to review.", { left: 0, shown: [], byRules: 0, says: undefined }, 1
    ])
  })
  it("IM-65: 25 are shown at a time, and the next ones come up", () => {
    const many = bring(home(chequing()), ...Array.from({ length: 30 }, (_, i) => ["2026-12-01", `SHOP ${i}`, -10 - i] as const))
    const first = reviewList(many), after = reviewList(does(many, reviewRows(many, new Set(first.shown.slice(0, 3).map((r) => r.row)), to(groceries), fresh, learns)).h)
    expect([first.shown.length, first.left, after.shown.length, after.left]).toEqual([shownAtOnce, 30, shownAtOnce, 27])
  })
  it("all that's shown looks right at once, and what comes up next waits for its own look", () => {
    const many = bring(home(chequing(), [rule("shop", { categoryID: groceries })]), ...Array.from({ length: 30 }, (_, i) => ["2026-12-01", `SHOP ${i}`, -10 - i] as const))
    const { h: now, says } = does(many, keepFiledByRules(many, fresh)), { left, shown } = reviewList(now)
    expect([says, left, shown.length]).toEqual([`Kept ${shownAtOnce} transactions as your rules filed them.`, 5, 5])
    expect(shown.some((r) => reviewList(many).shown.some((x) => x.row === r.row))).toBe(false)
  })
  it("IM-66: no choice changes an amount, a day, an account or a balance", async () => {
    const start = h(), rows = reviewList(start).shown.map((r) => r.row)
    const money = (x: Household) => [register(x.ledger).map((r) => [r.row, r.account, r.day, r.amount]), [...balancesOn(x.ledger, today)]]
    const choices: ReadonlyArray<ReviewChoice> = [to(groceries), to(coffee), { kind: "transfer" }, { kind: "leaveAsIs" }]
    await fc.assert(fc.property(fc.array(fc.tuple(fc.subarray(rows, { minLength: 1 }), fc.constantFrom(...choices)), { maxLength: 6 }), (made) => {
      const end = made.reduce((now, [some, choice]) => {
        const doing = reviewRows(now, new Set(some), choice, fresh, learns)
        return Result.isSuccess(doing) ? does(now, doing).h : now
      }, start)
      expect(money(end)).toEqual(money(start))
    }), { numRuns: 40 })
  })
  it("a transfer has no category, and can be picked for several", () => {
    const start = h(), { h: now, says } = does(start, reviewRows(start, only(start, "KIOSK", "BAKERY 9"), { kind: "transfer" }, fresh, learns))
    expect([says, called(now, "KIOSK").isMove, called(now, "BAKERY 9").category, now.importing.payeeRules.length]).toEqual(["Filed 2 transactions as transfers between your accounts.", true, undefined, 1])
  })
  it("places are found by every word typed, whatever the case and accents", () => {
    const places = placesToFile(demo())
    expect(placesNamed(places, "FOOD groc").map((p) => p.name)).toEqual(["Food › Groceries"])
    expect(placesNamed(places, "tránsfer my").map((p) => p.id)).toEqual(["transfer"])
    expect(placesNamed(places, " ").length).toBe(places.length)
  })
})

describe("the keyboard's place", () => {
  const rows = (...n: ReadonlyArray<number>) => n.map((i) => `r${i}` as RowId), at = (on: number, ...picked: ReadonlyArray<number>) => ({ on: `r${on}` as RowId, picked: new Set(rows(...picked)) })
  it("IM-67: goes to the next one down, else to what came up, else to the nearest above", () => {
    expect(settled(at(2, 2), rows(1, 2, 3), rows(1, 3))).toEqual(at(3, 3))
    expect(settled(at(3, 3), rows(1, 2, 3), rows(1, 2, 4))).toEqual(at(4, 4))
    expect(settled(at(3, 3), rows(1, 2, 3), rows(1, 2))).toEqual(at(2, 2))
    expect(settled(at(1, 1), rows(1), [])).toEqual({ on: undefined, picked: new Set() })
    expect(settled({ on: undefined, picked: new Set() }, [], rows(1, 2))).toEqual(at(1, 1))
  })
  it("picked ones that are still there stay picked", () => expect(settled(at(1, 1, 3), rows(1, 2, 3), rows(2, 3))).toEqual(at(3, 3)))
})

describe("rules learned by filing", () => {
  it("IM-58, UB-39: files exactly those words from then on, and nothing longer", () => {
    const h = bring(home(chequing()), ["2026-12-05", "INDIGO", -20]), { h: now, says } = does(h, reviewRows(h, only(h, "INDIGO"), to(groceries), fresh, learns))
    expect([says, rulesIn(now)]).toEqual(["Filed INDIGO as Groceries. INDIGO will go there on its own from now on.", [["indigo", true, groceries, undefined]]])
    const next = bring(now, ["2026-12-06", "INDIGO", -7], ["2026-12-06", "  Indigo   ", -8], ["2026-12-06", "INDIGO PARKING", -9])
    expect(register(next.ledger).filter((r) => r.day === d("2026-12-06")).map((r) => [r.amount / 100, r.category])).toEqual(expect.arrayContaining([[-7, groceries], [-8, groceries], [-9, undefined]]))
  })
  it("files what else waits with the same words, and says so", () => {
    const h = bring(home(chequing()), ["2026-12-05", "INDIGO", -20], ["2026-12-04", "INDIGO", -5], ["2026-12-03", "INDIGO PARKING", -2])
    const { h: now, says } = does(h, reviewRows(h, new Set([reviewList(h).shown[0]!.row]), to(groceries), fresh, learns))
    expect([says, waiting(now)]).toEqual(["Filed INDIGO as Groceries. INDIGO will go there on its own from now on. 1 more waiting went there too.", ["INDIGO PARKING"]])
  })
  it("IM-59: none is learned where a rule files the payee, from what a rule filed, when it's off, or from words that are too short", () => {
    const own = rule("indigo", { categoryID: coffee }), h = bring(home(chequing(), [own]), ["2026-12-05", "INDIGO", -20], ["2026-12-05", "QX", -3], ["2026-12-05", "KIOSK", -4])
    const refiled = does(h, reviewRows(h, only(h, "INDIGO", "QX"), to(groceries), fresh, learns)).h
    expect([refiled.importing.payeeRules, called(refiled, "INDIGO").category]).toEqual([[own], groceries])
    expect(does(h, reviewRows(h, only(h, "KIOSK"), to(groceries), fresh, { learns: false })).h.importing.payeeRules).toEqual([own])
  })
  it("a later choice teaches nothing that contradicts the first in one go", () => {
    const h = bring(home(chequing()), ["2026-12-05", "INDIGO", -20], ["2026-12-04", "Indigo", -5])
    expect(rulesIn(does(h, reviewRows(h, only(h, "INDIGO", "Indigo"), to(groceries), fresh, learns)).h)).toEqual([["indigo", true, groceries, undefined]])
  })
  it("IM-60: it's learned from the bank's words, not from the name a rule gave", () => {
    const naming = rule("sq *corner", { renameTo: "Corner Café" }), h = bring(home(chequing(), [naming]), ["2026-12-05", "SQ *CORNER 0042", -5])
    expect(rulesIn(does(h, reviewRows(h, only(h, "Corner Café"), to(coffee), fresh, learns)).h).at(-1)).toEqual(["sq *corner 0042", true, coffee, undefined])
  })
  it("filing one from another screen teaches the same, and so does its sheet", () => {
    const h = bring(home(chequing()), ["2026-12-05", "INDIGO", -20]), { row } = called(h, "INDIGO"), was = openTransaction(h, row)!
    const learnt = [["indigo", true, groceries, undefined]]
    expect(rulesIn(does(h, fileUnder(h, row, groceries, fresh, learns)).h)).toEqual(learnt)
    const saved = teaching(h, was, Result.getOrThrow(changeTransaction(h, was, { ...was.typed, category: groceries }, today, fresh)), fresh, learns)
    expect([saved.says, saved.suggests, rulesIn(does(h, Result.succeed(saved)).h)]).toEqual(["Filed INDIGO as Groceries. INDIGO will go there on its own from now on.", undefined, learnt])
    const noted = teaching(h, was, Result.getOrThrow(changeTransaction(h, was, { ...was.typed, memo: "for Sam" }, today, fresh)), fresh, learns)
    expect([noted.says, rulesIn(does(h, Result.succeed(noted)).h)]).toEqual(["Saved INDIGO.", []])
  })
})

describe("rules", () => {
  it("one for all like this goes by the first two words, comes first, and files what waits", () => {
    const h = bring(home(chequing(), [rule("book", { categoryID: coffee, accountID: account("Else", 0, "2026-01-01").id })]),
      ["2026-12-05", "BOOK NOOK 12", -20], ["2026-12-04", "BOOK NOOK 7", -5], ["2026-12-03", "BOOKS", -2])
    const { h: now, says } = does(h, fileAllLike(h, called(h, "BOOK NOOK 12"), { categoryID: groceries, isTransfer: false }, fresh))
    expect(says).toBe("Filed 2 transactions containing “book nook”. Future imports follow the same rule; you can change it under Rules.")
    expect([rulesIn(now)[0], waiting(now)]).toEqual([["book nook", false, groceries, undefined], ["BOOKS"]])
  })
  it("are applied again to what waits, by the first that fits and files", () => {
    const h = bring(home(chequing()), ["2026-12-05", "BOOK NOOK", -20], ["2026-12-04", "KIOSK", -5])
    expect(whyNot(reapplyRules(h))).toBe("No uncategorized transactions match your rules.")
    const ruled = { ...h, importing: { ...h.importing, payeeRules: [rule("book"), rule("book nook", { isTransfer: true }), rule("nook", { categoryID: groceries })] } }
    const { h: now, says } = does(ruled, reapplyRules(ruled))
    expect([says, called(now, "BOOK NOOK").isMove, waiting(now)]).toEqual(["Filed 1 transaction by your rules.", true, ["KIOSK"]])
  })
  it("one that's a transfer files a transfer, whatever else it says", () => {
    const h = bring(home(chequing()), ["2026-12-05", "KIOSK", -5]), ruled = { ...h, importing: { ...h.importing, payeeRules: [rule("kiosk", { isTransfer: true, categoryID: coffee })] } }
    expect(called(does(ruled, reapplyRules(ruled)).h, "KIOSK").isMove).toBe(true)
  })
  it("are added empty, and changed to words long enough to mean one payee", () => {
    const added = does(home(chequing()), newRule(home(chequing()), fresh)).h, [empty] = added.importing.payeeRules
    expect(whyNot(changeRule(added, { ...empty!, contains: ["superstore", "ab"] }))).toBe("“ab” would fit payees you didn't mean. Use 3 letters or more.")
    const old = home(chequing(), [rule("bp")]), [short] = old.importing.payeeRules
    expect(rulesIn(does(old, changeRule(old, { ...short!, categoryID: groceries })).h)).toEqual([["bp", false, groceries, undefined]])
  })
  it("words are typed with a comma after each, and one with a comma of its own keeps it", () => {
    const some = rule("a"), whole = rule("a", { whole: true })
    expect([textsTyped(" superstore, no frills,, ", some), textsTyped("SMITH, JONES", whole)]).toEqual([["superstore", "no frills"], ["SMITH, JONES"]])
    const card = { contains: ["payment, thank you", "payment - thank you", "\"quoted\" one"] }
    expect(textsShown(card)).toBe("\"payment, thank you\", payment - thank you, \"\"\"quoted\"\" one\"")
    expect(textsTyped(textsShown(card), card)).toEqual(card.contains)
    expect(textsTyped(`${textsShown(card)}, bill paid`, card)).toEqual([...card.contains, "bill paid"])
    for (const { contains, ...r } of demo().importing.payeeRules) expect(textsTyped(textsShown({ contains, ...r }), { contains, ...r })).toEqual(contains)
  })
  it("one for all like a renamed payee goes by what the bank calls it, however that's spaced, and leaves it its name", () => {
    const naming = rule("sq *corner", { renameTo: "Corner Café" }), h = bring(home(chequing(), [naming]), ["2026-12-05", "SQ  *CORNER 0042", -5], ["2026-12-04", "SQ *CORNER 0042", -4])
    const { h: now, says } = does(h, fileAllLike(h, called(h, "Corner Café"), { categoryID: coffee, isTransfer: false }, fresh))
    expect([says, waiting(now)]).toEqual(["Filed 2 transactions containing “sq *corner”. Future imports follow the same rule; you can change it under Rules.", []])
    const next = bring(now, ["2026-12-06", "SQ   *CORNER 0042", -7])
    expect(register(next.ledger).filter((r) => r.day === d("2026-12-06")).map((r) => [r.payee, r.category])).toEqual([["Corner Café", coffee]])
  })
  it("one for all like it goes first, and leaves the names other rules give", () => {
    // Nothing here has come in yet that these name.
    const named = [rule("nook 9", { categoryID: coffee, renameTo: "Nook on Ninth" }), rule("book nook 7", { whole: true, renameTo: "Nook on Seventh" }), rule("nook", { renameTo: "A nook" })]
    const h = bring(home(chequing(), named), ["2026-12-05", "BOOK NOOK 12", -20])
    const now = does(h, fileAllLike(h, called(h, "A nook"), { categoryID: groceries, isTransfer: false }, fresh)).h
    expect(rulesIn(now).map(([words]) => words)).toEqual(["book nook", "nook 9", "book nook 7", "nook"])
    const next = bring(now, ["2026-12-06", "BOOK NOOK 7", -7], ["2026-12-06", "BOOK NOOK 9", -8], ["2026-12-06", "BOOK NOOK 12", -9])
    expect(register(next.ledger).filter((r) => r.day === d("2026-12-06")).map((r) => [r.payee, r.category]).toSorted())
      .toEqual([["A nook", groceries], ["Nook on Ninth", groceries], ["Nook on Seventh", groceries]])
  })
  it("none is made for all like one whose words from the bank aren't known", () => {
    const h = bring(home(chequing()), ["2026-12-05", "SQ *CORNER", -5])
    const row = called(h, "SQ *CORNER"), { description: _, ...bank } = row.posting.bank!
    const typed: RegisterRow = { ...row, posting: { ...row.posting, bank }, payee: "Corner Café", memo: "With Sam" }
    expect(whyNot(fileAllLike(h, typed, { categoryID: coffee, isTransfer: false }, fresh))).toBe("Nothing here says what the bank calls “Corner Café”, so a rule can't go by it. File it on its own.")
  })
  it("one with a payee's words and nothing chosen yet gets the category that's picked for it", () => {
    const h = bring(home(chequing(), [rule("indigo", { whole: true })]), ["2026-12-05", "INDIGO", -5])
    const now = does(h, reviewRows(h, new Set([called(h, "INDIGO").row]), to(coffee), fresh, learns)).h
    expect(rulesIn(now)).toEqual([["indigo", true, coffee, undefined]])
  })
  it("apply again to one that was renamed, by what the bank calls it or by its name", () => {
    const naming = rule("sq *corner", { renameTo: "Corner Café" }), h = bring(home(chequing(), [naming]), ["2026-12-05", "SQ *CORNER 0042", -5])
    for (const words of ["*corner 00", "corner café"]) {
      const ruled = { ...h, importing: { ...h.importing, payeeRules: [naming, rule(words, { categoryID: coffee })] } }
      expect(called(does(ruled, reapplyRules(ruled)).h, "Corner Café").category, words).toBe(coffee)
    }
  })
})

describe("rules suggested by a new name", () => {
  const renamed = (h: Household, row: RowId, payee: string, more: { readonly category?: CategoryId } = {}) => {
    const was = openTransaction(h, row)!, saved = teaching(h, was, Result.getOrThrow(changeTransaction(h, was, { ...was.typed, payee, ...more }, today, fresh)), fresh, learns)
    return { ...does(h, Result.succeed(saved)), suggests: saved.suggests }
  }
  const three = () => bring(home(chequing()), ["2026-12-05", "SQ *CORNER", -20], ["2026-12-04", "SQ *CORNER", -5], ["2026-12-03", "SQ  *Corner", -2], ["2026-12-02", "SQ *CORNER 2", -1])
  it("IM-63, UB-40: gives the ticked ones the name and the bank's words as their note, and changes no money", () => {
    const h = three(), { h: now, says, suggests } = renamed(h, called(h, "SQ *CORNER").row, "Corner Café")
    expect(says).toBe("Renamed it Corner Café. To use this name every time, see Suggested rules on Import.")
    const [offered] = suggestions(now, [suggests!]), [first, second] = offered!.others
    expect([offered!.isOnRule, offered!.others.map((r) => r.amount / 100)]).toEqual([false, expect.any(Array)])
    expect(offered!.others).toHaveLength(2)
    const { h: end, says: told } = does(now, takeSuggestion(now, suggests!, new Set([first!.row]), fresh))
    expect(told).toBe("“SQ *CORNER” will be called Corner Café on every import. Renamed 1 more transaction too.")
    const told2 = (x: Household, row: RowId) => register(x.ledger).filter((r) => r.row === row).map((r) => [r.payee, r.memo])[0]
    expect([told2(end, first!.row), told2(end, second!.row), told2(end, suggests!.row)]).toEqual([
      ["Corner Café", expect.stringMatching(/^SQ +\*CORNER$/i)], [second!.payee, ""], ["Corner Café", "SQ *CORNER"]
    ])
    expect(register(end.ledger).map((r) => [r.row, r.amount, Days.toIso(r.day)])).toEqual(register(h.ledger).map((r) => [r.row, r.amount, Days.toIso(r.day)]))
    // The others wait for a category as they did, and the offer is gone for as long as the rule is there.
    expect([waiting(end).length, suggestions(end, [suggests!]), suggestions(now, [suggests!]).length]).toEqual([4, [], 1])
    expect(called(bring(end, ["2026-12-06", "SQ *CORNER", -8]), "Corner Café")).toBeDefined()
  })
  it("IM-64: named and filed in one save, one rule does both", () => {
    const h = three(), { h: now, suggests } = renamed(h, called(h, "SQ *CORNER").row, "Corner Café", { category: coffee })
    expect(suggestions(now, [suggests!])[0]!.isOnRule).toBe(true)
    const { h: end, says } = does(now, takeSuggestion(now, suggests!, new Set(), fresh))
    expect([rulesIn(end), says]).toEqual([[["sq *corner", true, coffee, "Corner Café"]], "“SQ *CORNER” will be called Corner Café on every import, by the rule that already files it."])
  })
  it("a rule that only names a payee files it too, once it's filed", () => {
    const h = three(), first = renamed(h, called(h, "SQ *CORNER").row, "Corner Café"), named = does(first.h, takeSuggestion(first.h, first.suggests!, new Set(), fresh)).h
    expect(rulesIn(does(named, reviewRows(named, only(named, "Corner Café"), to(coffee), fresh, learns)).h)).toEqual([["sq *corner", true, coffee, "Corner Café"]])
  })
  it("isn't offered for other capitals, too few letters, or words a rule names", () => {
    const h = bring(home(chequing(), [rule("deli", { renameTo: "The Deli" })]), ["2026-12-05", "KIOSK", -20], ["2026-12-04", "QX", -5], ["2026-12-03", "DELI 4", -2])
    expect([renamed(h, called(h, "KIOSK").row, "Kiosk"), renamed(h, called(h, "QX").row, "Quick"), renamed(h, called(h, "The Deli").row, "Sam's")].map((r) => r.suggests)).toEqual([undefined, undefined, undefined])
  })
  it("does nothing once the payee is called something else", () => {
    const h = three(), first = renamed(h, called(h, "SQ *CORNER").row, "Corner Café"), again = renamed(first.h, first.suggests!.row, "Corner Shop")
    expect(suggestions(again.h, [first.suggests!])).toEqual([])
    expect(whyNot(takeSuggestion(again.h, first.suggests!, new Set(), fresh))).toBe("That doesn't fit any more: the payee or its rule was changed since.")
  })
})
