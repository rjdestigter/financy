import { describe, expect, it } from "vitest"
import { groupsToday } from "../src/application/account-view.ts"
import { fitted, usualArrangement } from "../src/application/arrangement.ts"
import { nameProblem, placesFor, putIn, readSections, renamed, type SectionId, sectionOf, type Sections, sidebarGroups, takenOut, withoutSection, withSection, writeSections } from "../src/application/sections.ts"
import type { AccountId } from "../src/shared-kernel/index.ts"
import { d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

const savings: SectionId = "section-1", other: SectionId = "section-2"
const h = demo(), groups = groupsToday(h, d("2026-12-07"))
const id = (name: string): AccountId => h.ledger.accounts.find((a) => a.name === name)!.id
const wealthsimple = id("Wealthsimple Cash"), hisa = id("High-Interest Savings"), visa = id("Rewards Visa")
const two = withSection(withSection([], savings, " Savings "), other, "Travel")
const listed = (all: Sections) => sidebarGroups(groups, all).map((g) => `${g.name}: ${g.accounts.map((a) => a.account.name).join(", ")}`)
const group = (all: Sections, name: string) => sidebarGroups(groups, all).find((g) => g.name === name)

describe("sections someone made in the sidebar", () => {
  it("without any, the sidebar has the groups as they are", () => expect(sidebarGroups(groups, [])).toEqual(groups))
  it("an account put in one leaves its group, and both totals follow", () => {
    const all = putIn(two, wealthsimple, savings), [cash, had] = [group(all, "Cash")!, group([], "Cash")!]
    expect(cash.accounts.map((a) => a.account.name)).toEqual(["Everyday Chequing", "High-Interest Savings"])
    expect(cash.total + group(all, "Savings")!.total).toBe(had.total)
    expect(listed(all).slice(-2)).toEqual(["Savings: Wealthsimple Cash", "Travel: "])
  })
  it("a card in one takes away from its total", () => {
    const all = putIn(putIn(two, hisa, savings), visa, savings), { accounts, total } = group(all, "Savings")!
    expect(accounts[1]!.balance).toBeLessThan(0)
    expect(total).toBe(accounts[0]!.balance + accounts[1]!.balance)
  })
  it("a group with nothing left isn't listed", () => {
    const cash = group([], "Cash")!.accounts.map((a) => a.account.id)
    expect(group(cash.reduce<Sections>((all, a) => putIn(all, a, savings), two), "Cash")).toBeUndefined()
  })
  it("an account is in one at most, and takes the place of the one it's put on", () => {
    const three = [wealthsimple, hisa, visa].reduce<Sections>((all, a) => putIn(all, a, savings), two)
    expect(putIn(three, wealthsimple, savings, visa)[0]!.accounts).toEqual([hisa, visa, wealthsimple])
    expect(putIn(three, visa, savings, wealthsimple)[0]!.accounts).toEqual([visa, wealthsimple, hisa])
    const moved = putIn(three, hisa, other)
    expect(moved.map((s) => s.accounts)).toEqual([[wealthsimple, visa], [hisa]])
    expect(putIn(moved, hisa, savings, visa)[0]!.accounts).toEqual([wealthsimple, hisa, visa])
    expect(putIn(three, hisa, "section-gone")).toBe(three)
  })
  it("goes back to the group of its kind, by itself or with the section gone", () => {
    const all = putIn(two, wealthsimple, savings)
    expect([takenOut(all, wealthsimple), withoutSection(all, savings)].map((x) => sectionOf(x, wealthsimple))).toEqual([undefined, undefined])
    expect(sidebarGroups(groups, withoutSection(withoutSection(all, savings), other))).toEqual(groups)
    const account = h.ledger.accounts.find((a) => a.id === wealthsimple)!
    expect(placesFor(all, account).map((p) => p.name)).toEqual(["Travel", "Cash"])
    expect(placesFor(two, account).map((p) => p.name)).toEqual(["Savings", "Travel"])
  })
  it("has a name of its own", () => {
    expect(nameProblem(two, "  ")).toBe("Give it a name.")
    expect(nameProblem(two, "cash")).toContain("already")
    expect(nameProblem(two, "SAVINGS ")).toContain("already")
    expect(nameProblem(two, "SAVINGS", savings)).toBeUndefined()
    expect(renamed(two, savings, " Rainy day ").map((s) => s.name)).toEqual(["Rainy day", "Travel"])
  })
  it("is read back as it was, accounts of another household too, and forgives what can't be one", () => {
    const all = putIn(putIn(two, wealthsimple, savings), "gone" as AccountId, savings)
    expect(readSections(writeSections(all))).toEqual(all)
    for (const text of [undefined, "", "nonsense", "{}", "null", "[null,3,{}]", "[{\"id\":\"cash\",\"name\":\"X\"}]"]) expect(readSections(text)).toEqual([])
    expect(readSections(JSON.stringify([{ id: savings, name: "A", accounts: ["x", "x", 3] }, { id: savings, name: "B" }, { id: other, name: "C", accounts: ["x", "y"] }])))
      .toEqual([{ id: savings, name: "A", accounts: ["x"] }, { id: other, name: "C", accounts: ["y"] }])
  })
  it("one the order does not have goes after the one it usually follows, and one that's gone leaves the order", () => {
    const usual = ["cash", "loans"], now = { order: ["loans", "cash"], put: new Set(["cash"]) }
    expect(fitted<string>(now, [...usual, savings])).toEqual({ order: ["loans", savings, "cash"], put: new Set(["cash"]) })
    expect(fitted<string>({ order: [savings, "loans", "cash"], put: new Set([savings]) }, usual)).toEqual({ order: ["loans", "cash"], put: new Set() })
    expect(fitted<string>(usualArrangement(usual), [...usual, savings]).order).toEqual([...usual, savings])
  })
})
