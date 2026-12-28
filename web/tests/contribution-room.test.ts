import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { carriedOver, contributionRoom, rrspDeadline, setTfsaRoom } from "../src/application/investments/room.ts"
import { rrspUsed } from "../src/application/pay/year-tax.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { newLink, type TaxFigures, tfsaRoomCarried, type WealthsimpleLink } from "../src/contexts/investments/index.ts"
import { type Day, Days, type Moment, Money } from "../src/shared-kernel/index.ts"
import { $, d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* The room a year starts with, from the year before. Every amount is made up. */

const figures = (year: number, put = 0, taken = 0, rrsp = 0): TaxFigures => ({ year, rrspContributions: $(rrsp), interest: Money.zero, dividends: Money.zero, ...(put ? { tfsaContributions: $(put) } : {}), ...(taken ? { tfsaWithdrawals: $(taken) } : {}) })
const said = (year: number, room: number, ...tax: ReadonlyArray<TaxFigures>): WealthsimpleLink => ({ ...newLink, tfsaRoom: $(room), tfsaRoomYear: year, tax })
/** Moments here are days, so the day of one is easily read. */
const dayOf = (at: Moment): Day => at as unknown as Day, on = (iso: string): Moment => d(iso) as unknown as Moment

describe("a TFSA's room as a year begins", () => {
  it("is what was left, the new limit, and what was taken out", () => {
    expect(tfsaRoomCarried(said(2026, 31_500, figures(2026, 5500, 1200)), 2027)).toEqual({ leftOver: $(26_000), limit: $(7500), takenOut: $(1200), room: $(34_700) })
  })
  it("is less by what went in over the last year's room", () => {
    expect(tfsaRoomCarried(said(2026, 5000, figures(2026, 6000)), 2027)).toMatchObject({ leftOver: $(-1000), room: $(6500) })
  })
  it("goes on through a year for which nobody said it", () => {
    expect(tfsaRoomCarried(said(2025, 10_000, figures(2025, 4000), figures(2026, 1000, 500)), 2027)?.room).toBe($(10_000 - 4000 + 7000 - 1000 + 500 + 7500))
  })
  it("isn't guessed without a room said before, a year that was read, or the year's limit", () => {
    expect(tfsaRoomCarried(undefined, 2027)).toBeUndefined()
    expect(tfsaRoomCarried({ ...newLink, tax: [figures(2026, 1)] }, 2027)).toBeUndefined()
    expect(tfsaRoomCarried(said(2026, 5000), 2027)).toBeUndefined()
    expect(tfsaRoomCarried(said(2025, 5000, figures(2026)), 2027)).toBeUndefined()
    expect(tfsaRoomCarried(said(2098, 5000, figures(2098)), 2099)).toBeUndefined()
    expect(tfsaRoomCarried(said(2027, 5000, figures(2026)), 2027)).toBeUndefined()
  })
})

describe("what the year before left", () => {
  const h = demo(), today = d("2027-01-04")

  /** Brought in from a day on, and last read on another. */
  const read = (lastSync: string | undefined, from = "2025-01-01", more: Partial<WealthsimpleLink> = {}): Household => {
    const { lastSync: _, ...link } = h.investments.wealthsimple!
    return { ...h, investments: { ...h.investments, wealthsimple: { ...link, importFrom: d(from), ...(lastSync ? { lastSync: on(lastSync) } : {}), ...more } } }
  }
  const told = (home: Household, day = "2027-01-04") => { const { rrsp, tfsa } = carriedOver(home, d(day), dayOf); return [rrsp?.told, tfsa?.told] }

  it("waits for a sync from this year before it's whole", () => {
    expect([told(read("2026-12-31")), told(read(undefined)), told(read("2027-01-01"))]).toEqual([["syncFirst", "syncFirst"], ["syncFirst", "syncFirst"], ["all", "all"]])
    expect(carriedOver(read("2027-01-01"), today, dayOf).tfsa?.room).toBe($(33_500))
  })
  it("isn't sure of it when no sync reads the end of last year any more", () => {
    // Connected in September, a sync from May on only reads this year.
    expect([told(read("2027-04-30", "2026-09-01"), "2027-05-10"), told(read("2027-05-10", "2026-09-01"), "2027-05-10"), told(read("2026-12-10", "2026-09-01"), "2027-05-10")]).toEqual([["all", "all"], ["unsure", "unsure"], ["unsure", "unsure"]])
    expect(told(read("2027-05-10"), "2027-05-10")).toEqual(["all", "all"])
  })
  it("isn't sure of a room from two years ago unless every year since is still read", () => {
    const older = { tfsaRoom: $(10_000), tfsaRoomYear: 2025 }
    expect([told(read("2027-01-02", "2026-01-01", older))[1], told(read("2027-01-02", "2025-01-01", older))[1]]).toEqual(["unsure", "all"])
  })
  it("takes what's put in this year off the RRSP room that was left, up to today", () => {
    const left = Money.subtract(h.payroll.main!.rrspRoom!, rrspUsed(h, 2026)), first = carriedOver(h, d("2027-01-01"), dayOf).rrsp!, later = carriedOver(h, d("2027-02-20"), dayOf).rrsp!
    expect([first.leftOver, first.since, first.left]).toEqual([left, 0, left])
    expect(later.since).toBeGreaterThan(0)
    expect(later.left).toBe(left - later.since)
    const more: Household = { ...h, investments: { ...h.investments, wealthsimple: { ...h.investments.wealthsimple!, tax: [...h.investments.wealthsimple!.tax, figures(2027, 0, 0, 300)] } } }
    expect(carriedOver(more, d("2027-01-01"), dayOf).rrsp!.since).toBe($(300))
  })
  it("has the RRSP's last day until it's gone by: the 60th, or the Monday after", () => {
    expect([2025, 2026, 2027, 2028].map((y) => Days.toIso(rrspDeadline(y)))).toEqual(["2025-03-03", "2026-03-02", "2027-03-01", "2028-02-29"])
    expect([d("2027-03-01"), d("2027-03-02")].map((day) => carriedOver(h, day, dayOf).rrsp?.deadline)).toEqual([d("2027-03-01"), undefined])
  })
  it("has nothing for a limit from longer ago, or without one", () => {
    expect(carriedOver(h, d("2028-01-04"), dayOf).rrsp).toBeUndefined()
    expect(carriedOver({ ...h, payroll: { main: { ...h.payroll.main!, rrspRoom: Money.zero } } }, today, dayOf).rrsp).toBeUndefined()
  })
  it("is this year's room once it's used", () => {
    const { room } = carriedOver(h, today, dayOf).tfsa!, after = Result.getOrThrow(change(h, Result.getOrThrow(setTfsaRoom(h, 2027, room)).command))
    expect(contributionRoom(after, 2027).tfsa).toMatchObject({ room: $(33_500), left: $(33_500) })
    expect(carriedOver(after, today, dayOf).tfsa).toBeUndefined()
  })
})
