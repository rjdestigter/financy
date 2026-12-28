import { describe, expect, it } from "vitest"
import {
  type Arrangement, hiddenScreens, isUsual, moved, neighbour, ontoPlaceOf, readArrangement, type Screen, shownScreens, toggled, usualArrangement,
  usualScreens, withAScreen, writeArrangement
} from "../src/application/arrangement.ts"
import { householdForecast } from "../src/application/household-forecast.ts"
import { groupsToday, mainAccount, moveAccount } from "../src/application/account-view.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { type AccountId, Days } from "../src/shared-kernel/index.ts"
import { Result } from "effect"
import { d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

const usual = ["overview", "cashFlow", "whereItWent", "calendar", "scheduled", "budget"] as const
type Id = (typeof usual)[number]
const start = usualArrangement<Id>(usual), all = () => true
const inOrder = (a: Arrangement<Id>) => a.order.join(" ")

describe("the sidebar's order", () => {
  it("UA-12: moving up trades places with the one above", () => {
    expect(inOrder(moved(start, "budget", -1, all))).toBe("overview cashFlow whereItWent calendar budget scheduled")
    expect(moved(start, "overview", -1, all)).toEqual(start)
  })
  it("UA-14: one dropped on another takes its place", () => {
    expect(inOrder(ontoPlaceOf(start, "overview", "whereItWent"))).toBe("cashFlow whereItWent overview calendar scheduled budget")
    expect(inOrder(ontoPlaceOf(start, "calendar", "cashFlow"))).toBe("overview calendar cashFlow whereItWent scheduled budget")
  })
  it("UA-22: a step goes over what isn't in view, which stays where it is", () => {
    const isInView = (id: Id) => id !== "cashFlow"
    expect(neighbour(start, "whereItWent", -1, isInView)).toBe("overview")
    expect(inOrder(moved(start, "whereItWent", -1, isInView))).toBe("whereItWent cashFlow overview calendar scheduled budget")
  })
  it("UA-15, UA-16: is read back as it was, with what's new after the one it usually follows and what's gone left out", () => {
    const a = toggled(moved(start, "budget", -1, all), "calendar")
    expect(readArrangement(usual, writeArrangement(a))).toEqual(a)
    expect(inOrder(readArrangement(usual, JSON.stringify({ order: ["budget", "gone", "cashFlow", "budget", "overview"], put: ["gone"] }))))
      .toBe("budget cashFlow whereItWent calendar scheduled overview")
    for (const text of [undefined, "", "nonsense", "[]", "{\"order\":3}", "null"]) expect(isUsual(readArrangement(usual, text), usual)).toBe(true)
  })
  it("UA-13: hidden ones are apart, and all of them can't be", () => {
    const a = toggled(usualArrangement<Screen>(usualScreens), "cashFlow")
    expect([shownScreens(a), hiddenScreens(a)]).toEqual([["overview", "whereItWent", "calendar", "scheduled", "budget", "bills", "pay", "investments", "items", "mortgage", "plan", "import", "activity"], ["cashFlow"]])
    const none = { order: usualScreens, put: new Set(usualScreens) }
    expect([shownScreens(none), hiddenScreens(none)]).toEqual([usualScreens, []])
    // The next one hidden is the only one.
    expect(hiddenScreens(toggled(withAScreen(none), "calendar"))).toEqual(["calendar"])
  })
})

describe("the accounts' order", () => {
  const today = d("2026-12-07"), names = (h: Household) => groupsToday(h, today).map((g) => g.accounts.map((a) => a.account.name).join(", "))
  const id = (h: Household, name: string): AccountId => h.ledger.accounts.find((a) => a.name === name)!.id
  const after = (h: Household, name: string, to: Parameters<typeof moveAccount>[2]) => {
    const dealt = moveAccount(h, id(h, name), to)!
    return [Result.getOrThrow(change(h, dealt.command)), dealt.says] as const
  }
  it("UA-18: one moves within its group, and says when Overview follows another", () => {
    const h = demo(), joint = { ...h.ledger.accounts.find((a) => a.name === "Wealthsimple Cash")!, kind: "chequing" as const }
    const two = { ...h, ledger: { ...h.ledger, accounts: h.ledger.accounts.map((a) => (a.id === joint.id ? joint : a)) } }
    const [first, says] = after(two, "Wealthsimple Cash", id(two, "Everyday Chequing"))
    expect(says).toBe("Moved Wealthsimple Cash in Cash. Overview now follows Wealthsimple Cash, your first chequing account.")
    expect(mainAccount(first)?.name).toBe("Wealthsimple Cash")
    const [second, plain] = after(h, "High-Interest Savings", 1)
    expect([plain, names(second)[0]]).toEqual(["Moved High-Interest Savings in Cash.", "Everyday Chequing, Wealthsimple Cash, High-Interest Savings"])
    expect(names(second).slice(1)).toEqual(names(h).slice(1))
  })
  it("UA-20: one never goes to another group, or past the ends of its own", () => {
    const h = demo()
    expect(moveAccount(h, id(h, "Rewards Visa"), id(h, "Everyday Chequing"))).toBeUndefined()
    expect(moveAccount(h, id(h, "Rewards Visa"), -1)).toBeUndefined()
    const forced = change(h, { domain: "ledger", command: { kind: "moveAccount", account: id(h, "Rewards Visa"), onto: id(h, "Everyday Chequing") } })
    expect(Result.isFailure(forced)).toBe(true)
  })
  it("UA-19: no figure in the forecast changes", () => {
    const h = demo(), through = Days.addMonths(today, 24), daily = (x: Household) => new Map(householdForecast(x, today, { through }).daily)
    for (const [name, by] of [["High-Interest Savings", 1], ["Rewards Visa", 1], ["RRSP", -1]] as const) expect(daily(after(h, name, by)[0])).toEqual(daily(h))
  })
})
