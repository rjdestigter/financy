import { describe, expect, it } from "vitest"
import { isSamePlace, pageOf, type Place, spotFrom } from "../src/application/places.ts"
import type { AccountId, CategoryId, ScheduledItemId } from "../src/shared-kernel/index.ts"
import { Days } from "../src/shared-kernel/index.ts"

const day = Days.day(2026, 12, 7), calendar: Place = { page: "calendar", looking: { day, span: "week" } }, account = "a1" as AccountId

describe("where someone is", () => {
  it("comes back from the browser's history as it went in", () => {
    for (const place of [calendar, { page: "overview" }, { page: "cashFlow", account: "all" }, { page: "scheduled", scheduled: ["i1" as ScheduledItemId] }, { page: "settings", group: "accounts" }] satisfies ReadonlyArray<Place>) {
      expect(spotFrom(structuredClone({ at: 3, place }))).toEqual({ at: 3, place })
    }
  })
  it("isn't made from anything else that's in there", () => {
    for (const kept of [null, undefined, 1, "calendar", {}, { at: 1 }, { at: -1, place: calendar }, { at: 0.5, place: calendar }, { at: 0, place: { page: "nowhere" } }]) expect(spotFrom(kept)).toBeUndefined()
    expect(spotFrom({ at: 0, place: { page: "calendar", looking: { day: "x", span: "decade" }, scheduled: [1], group: "none" } })).toEqual({ at: 0, place: { page: "calendar", scheduled: [] } })
  })
  it("is a step of its own on another page, day, account or item", () => {
    expect(isSamePlace(calendar, { page: "calendar", looking: { day, span: "week" } })).toBe(true)
    expect(isSamePlace(calendar, { page: "calendar", looking: { day: Days.addDays(day, 1), span: "week" } })).toBe(false)
    expect(isSamePlace({ page: "cashFlow" }, { page: "cashFlow", account })).toBe(false)
  })
  it("scrolls as one page whichever day is looked at, and apart for each account", () => {
    expect(pageOf(calendar)).toBe(pageOf({ page: "calendar" }))
    expect(pageOf({ page: "cashFlow" })).not.toBe(pageOf({ page: "cashFlow", account }))
    expect(pageOf({ page: "cashFlow" })).toBe(pageOf({ page: "cashFlow", category: "any" }))
    expect(pageOf({ page: "cashFlow" })).not.toBe(pageOf({ page: "cashFlow", category: "c1" as CategoryId }))
  })
})
