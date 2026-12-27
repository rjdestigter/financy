import { Result } from "effect"
import { describe, expect, it } from "vitest"
import type { Dealing } from "../src/application/dealing.ts"
import { planForecast, after, answered, answerTheRest, previewOf, questionIn, suggestedTransfers, takenBack, withoutTheApps } from "../src/application/retirement/playing.ts"
import { planOf } from "../src/application/retirement/plan-ahead.ts"
import { clearPlan, completeOldPlan, startPlan } from "../src/application/retirement/starting.ts"
import { accountsFor, draftedTransfer, type Forecast, planGaps, type Question } from "../src/contexts/forecast/index.ts"
import { type Household, type HouseholdCommand } from "../src/contexts/household/index.ts"
import { appMadeTransfers, isAppMade, type ScheduledItem } from "../src/contexts/scheduling/index.ts"
import { type Cents, Days, type ScheduledItemId } from "../src/shared-kernel/index.ts"
import { $, bill, d, income, monthly, on, row, settling, transfer } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* Playing the sample household's plan: stretches with no transfer, questions, answers and taking them back. */

const today = d("2026-12-07")
let made = 0
const id = () => `10000000-0000-4000-9000-${String(++made).padStart(12, "0")}`
const all = (h: Household, commands: ReadonlyArray<HouseholdCommand>) => commands.reduce(after, h)
const dealt = (h: Household, dealing: Dealing) => after(h, Result.getOrThrow(dealing).command)
const withItem = (h: Household, item: ScheduledItem): Household => ({ ...h, scheduling: { ...h.scheduling, items: [...h.scheduling.items, item] } })
const forecast = (h: Household): Forecast => planForecast(h, today, "expected")!
const cleared = () => { const h = demo(); return after(h, withoutTheApps(h)) }
const iso = (day: number) => Days.toIso(d("2000-01-01") + day - d("2000-01-01") as typeof today)
const dollars = (c: Cents) => c / 100
const everyday = (h: Household) => h.ledger.accounts.find((a) => a.kind === "chequing")!
const gaps = (h: Household, f = forecast(h)) => planGaps(f, planOf(h)!, h.ledger.accounts)
const said = (h: Household, f: Forecast, q: Question) => q.accounts.map((a) => {
  const { outcome: o } = previewOf(h, q, a, f, "expected")!
  return [a.name, dollars(o.holds), ...(o.kind === "short" ? [o.first.gross, o.first.held, o.monthly.gross, o.monthly.held] : [o.later]).map(dollars)]
})
const answer = (h: Household, q: Question, account = q.accounts[0]!) => after(h, answered(h, q, account, id)!)
const windfall = (h: Household) => withItem(h, income("Windfall", 300_000, on("2031-12-15"), everyday(h)))
const its = (h: Household) => h.scheduling.items.filter((i) => i.sizing === "asNeeded").map((i) => `${i.name} ${iso(i.schedule.start)} ${i.schedule.end.kind === "on" ? iso(i.schedule.end.day) : "on"}`)

describe("the sample household, played", () => {
  it("RI-45, RI-49: its two stretches, and the first question with what each answer does", () => {
    const h = cleared(), f = forecast(h)
    expect(gaps(h, f).map((g) => [g.kind, g.account.name, iso(g.from), iso(g.to), dollars(g.monthly), dollars(g.most)])).toEqual([
      ["piling", "Everyday Chequing", "2029-06-01", "2049-04-30", 1900, 457_286.04],
      ["short", "Everyday Chequing", "2055-03-01", "2080-04-30", 4600, 864_690]
    ])
    const q = questionIn(h, f)!
    expect(q).toMatchObject({ kind: "extra", on: d("2029-06-01"), monthly: $(1900) })
    expect(said(h, f, q)).toEqual([
      ["High-Interest Savings", 21_705.82, 330_049.64], ["TFSA", 65_990.24, 468_599.25], ["RRSP", 51_802.5, 399_491.14],
      ["Group RRSP", 49_449.38, 477_847.89], ["Wealthsimple Cash", 2554.26, 270_409.04]
    ])
  }, 30_000)
  it("RI-50: coming up short, with the tax kept from each answer", () => {
    const first = cleared(), h = answer(first, questionIn(first, forecast(first))!), f = forecast(h), q = questionIn(h, f)!
    expect(q).toMatchObject({ kind: "short", on: d("2049-06-01"), monthly: $(7150) })
    expect(said(h, f, q)).toEqual([
      ["High-Interest Savings", 674_513.66, 8030.5, 0, 7233.25, 0], ["Wealthsimple Cash", 2643.26, 2643.26, 0, 0, 0], ["RRSP", 109_423.95, 11_472.15, 3441.64, 9070.59, 2053.69],
      ["Group RRSP", 320_930.59, 11_472.15, 3441.64, 9974.08, 2336.94], ["TFSA", 261_104.61, 8030.5, 0, 7233.25, 0]
    ])
  }, 30_000)
  it("RI-51: a lump, as the household comes", () => {
    const h = windfall(demo()), f = forecast(h), q = questionIn(h, f)!
    expect(q).toMatchObject({ kind: "lump", on: d("2032-01-01"), size: $(270_152.73), onTheDay: $(300_157.83) })
    expect(said(h, f, q)).toEqual([
      ["High-Interest Savings", 378_951.65, 409_276.41], ["TFSA", 86_766.03, 399_097.45], ["RRSP", 57_058.27, 364_623.9], ["Group RRSP", 74_779.18, 389_252.74], ["Wealthsimple Cash", 2565.64, 297_679.96]
    ])
  }, 30_000)
  it("RI-52, RI-54: picking an answer gives what was shown, and taking it back brings its question back", () => {
    const h = windfall(all(cleared(), answerTheRest(cleared(), today, "expected", id))), f = forecast(h), q = questionIn(h, f)!, chosen = q.accounts.at(-1)!
    const shown = previewOf(h, q, chosen, f, "expected")!, before = structuredClone(h), next = answer(h, q, chosen)
    expect(h).toEqual(before)
    expect([...forecast(next).daily]).toEqual([...shown.forecast.daily])
    // It takes over from the sweep before it.
    const transfer = next.scheduling.items.at(-1)!
    expect(transfer.tookOver).toHaveLength(1)
    expect(its(next)).toContain("Everyday Chequing to High-Interest Savings 2029-06-01 2031-12-31")
    const back = after(next, takenBack(transfer.id))
    expect(back.scheduling.items).toEqual(h.scheduling.items.filter((i) => !isAppMade(i) || i.schedule.start <= q.on))
    expect(questionIn(back, forecast(back))).toEqual(q)
  }, 60_000)
  it("RI-53: the rest is answered in the scenario on screen", () => {
    const h = cleared(), next = all(h, answerTheRest(h, today, "conservative", id))
    expect(questionIn(next, planForecast(next, today, "conservative")!)).toBeUndefined()
    expect(answerTheRest(next, today, "conservative", id)).toEqual([])
  }, 60_000)
  it("RI-46: a drafted transfer covers its stretch, and opens no other", () => {
    const h = cleared(), short = gaps(h).find((g) => g.kind === "short")!, [other] = accountsFor(short, planOf(h)!, h.ledger.accounts)
    const drafted = draftedTransfer(short, other!, { everyday: everyday(h).id, id: id() as ScheduledItemId, today })
    expect(drafted).toMatchObject({ sizing: "asNeeded", schedule: { start: short.from, end: { kind: "on", day: short.to } } })
    const left = gaps(withItem(h, drafted))
    expect(left.some((g) => g.kind === "short" && g.from <= short.from)).toBe(false)
    expect(left.filter((g) => g.kind === "piling")).toHaveLength(1)
    // Between two others it's an amount, with room for the tax.
    const rrsp = h.ledger.accounts.find((a) => a.registration === "rrsp")!
    const fixed = draftedTransfer({ ...short, monthly: $(1000) }, rrsp, { everyday: undefined, id: id() as ScheduledItemId, today })
    expect([fixed.sizing, fixed.amount, fixed.rises]).toEqual([undefined, { kind: "fixed", amount: $(1150) }, { from: today }])
  }, 30_000)
  it("RI-55: an account that's emptied on a day is offered until then", () => {
    const h = cleared(), [a, b] = questionIn(h, forecast(h))!.accounts as [Question["accounts"][number], Question["accounts"][number]]
    const emptied = (day: string) => {
      const move = transfer("All of it", 0, on(day), a, b, { sizing: "wholeBalance" }), now = withItem(h, { ...move, schedule: { ...move.schedule, start: today } })
      return questionIn(now, forecast(now))!.accounts.some((x) => x.id === a.id)
    }
    expect([emptied("2031-06-01"), emptied("2028-06-01")]).toEqual([true, false])
    // Skipped, nothing left it.
    const move = transfer("All of it", 0, on("2028-06-01"), a, b, { sizing: "wholeBalance" }), skipped = withItem(h, { ...move, schedule: { ...move.schedule, start: today }, skipped: [d("2028-06-01")] })
    expect(questionIn(skipped, forecast(skipped))!.accounts.some((x) => x.id === a.id)).toBe(true)
  }, 30_000)
})

describe("the app's transfers, and yours", () => {
  it("RI-47, RI-48, RI-56, RI-57: yours stay, and so does every payment, without its tie to what's gone", () => {
    const h = demo(), [from, to] = [everyday(h), h.ledger.accounts.find((a) => a.kind === "savings")!]
    const mine = transfer("Sweep", 0, monthly(1, { start: today }), from, to, { sizing: "asNeeded", detail: "Mine" }), theirs = appMadeTransfers(h.scheduling)[0]!
    const paid = row(from, -12.34, "2026-12-01", settling(theirs, "2026-12-01"), to), own = row(from, -5, "2026-12-02", settling(mine, "2026-12-01"), to)
    const now = withItem({ ...h, ledger: { ...h.ledger, entries: [...h.ledger.entries, paid, own] } }, mine)
    const settles = (x: Household, entry: { id: string }) => x.ledger.entries.find((e) => e.id === entry.id)
    for (const gone of [after(now, withoutTheApps(now)), after(now, takenBack(theirs.id)), dealt(now, clearPlan(now))]) {
      expect(gone.scheduling.items.filter((i) => i.id === mine.id || i.id === theirs.id)).toEqual([mine])
      expect(gone.ledger.entries).toHaveLength(now.ledger.entries.length)
      expect(JSON.stringify(settles(gone, paid))).not.toContain(theirs.id)
      expect(settles(gone, own)).toEqual(own)
    }
    expect(dealt(now, clearPlan(now)).retirement).toBeUndefined()
  })
  it("one that starts the day another takes over keeps its one month, and gets its end back", () => {
    const h = cleared(), q: Question = { kind: "extra", on: d("2030-01-01"), monthly: $(100), accounts: h.ledger.accounts.filter((a) => a.kind === "savings" || a.kind === "investment") }
    const first = answer(h, q, q.accounts[0]), second = answer(first, q, q.accounts[1]), earlier = answer(second, { ...q, on: d("2029-01-01") }, q.accounts[2])
    expect(its(second).map((x) => x.split(" ").at(-1))).toEqual(["2030-01-31", "on"])
    // An earlier answer does away with the later ones.
    expect(appMadeTransfers(earlier.scheduling)).toHaveLength(1)
    expect(after(second, takenBack(second.scheduling.items.at(-1)!.id)).scheduling).toEqual(first.scheduling)
  })
})

describe("starting a plan", () => {
  const start = { birth: d("1987-04-20"), stopAt: 62 }
  const noPlan = (): Household => {
    const { retirement: _, ...h } = cleared()
    return { ...h, scheduling: { ...h.scheduling, items: h.scheduling.items.filter((i) => !i.name.startsWith("Extra spending: ")) } }
  }
  const job = (h: Household) => h.scheduling.items.find((i) => i.id === h.payroll.main!.ruleID)!
  const endOf = (h: Household, item: ScheduledItem) => h.scheduling.items.find((i) => i.id === item.id)!.schedule.end
  const jobEnding = (h: Household, end: ScheduledItem["schedule"]["end"]): Household =>
    ({ ...h, scheduling: { ...h.scheduling, items: h.scheduling.items.map((i) => (i.id === job(h).id ? { ...i, schedule: { ...i.schedule, end } } : i)) } })

  it("RI-59, RI-60, RI-62: a few transfers, all as needed, work ends, and clearing it leaves yours", () => {
    const h = jobEnding(noPlan(), { kind: "never" }), acct = everyday(h), saving = transfer("Rainy day", 50, monthly(3), acct, h.ledger.accounts.find((a) => a.kind === "savings")!)
    const before = withItem(h, saving), now = dealt(before, startPlan(before, start, today, { id })), added = now.scheduling.items.filter((i) => !before.scheduling.items.some((x) => x.id === i.id))
    expect(added.length).toBeGreaterThan(0)
    expect(added.length).toBeLessThanOrEqual(5)
    expect(added.every((i) => i.sizing === "asNeeded" && isAppMade(i))).toBe(true)
    expect(gaps(now).filter((g) => g.kind === "short")).toEqual([])
    expect([endOf(now, job(now)), endOf(now, saving)]).toEqual([{ kind: "on", day: d("2049-04-19") }, { kind: "on", day: d("2049-04-19") }])
    const gone = dealt(now, clearPlan(now))
    expect([gone.retirement, appMadeTransfers(gone.scheduling), gone.scheduling.items.length]).toEqual([undefined, [], before.scheduling.items.length])
  }, 60_000)
  it("RI-60: a last day of its own is kept", () => {
    const h = jobEnding(noPlan(), { kind: "on", day: d("2040-06-30") })
    expect(endOf(dealt(h, startPlan(h, start, today, { id })), job(h))).toEqual({ kind: "on", day: d("2040-06-30") })
  }, 60_000)
  it("RI-63: pay that's only a deposit ends with work, and isn't taxed again", () => {
    const { payroll: _, ...rest } = noPlan(), paid = income("Payroll deposit", 2600, monthly(15), everyday(rest as Household))
    const h: Household = { ...rest, payroll: {}, scheduling: { items: [paid, bill("Groceries", 1500, monthly(3), everyday(rest as Household))] } }
    const now = dealt(h, startPlan(h, start, today, { id }))
    expect(endOf(now, paid)).toEqual({ kind: "on", day: d("2049-04-19") })
    expect(forecast(now).items.filter((i) => i.source.kind === "yearsTax" && i.day < d("2049-01-01"))).toEqual([])
  }, 60_000)
  it("RI-61: a plan from an older file gets a comfortable amount, and nothing scheduled changes", () => {
    const h = demo(), { moves: _, ...plan } = h.retirement!, { date: __, ...sale } = plan.homeSale!
    const old: Household = { ...h, retirement: { ...plan, homeSale: sale }, scheduling: { items: [bill("Living", 3010, monthly(3), everyday(h)), bill("Once", 9000, on("2027-03-01"), everyday(h))] } }
    const now = after(old, completeOldPlan(old, today)!.command)
    expect(now.retirement).toMatchObject({ birth: plan.birth, moves: { cushion: $(6000), scheduled: true }, homeSale: { date: Days.addMonths(plan.birth, sale.age * 12) } })
    expect(now.scheduling).toEqual(old.scheduling)
    expect(completeOldPlan(now, today)).toBeUndefined()
  })
  it("suggests the same transfers when asked again", () => {
    const h = all(demo(), suggestedTransfers(demo(), today, id)), again = all(h, suggestedTransfers(h, today, id))
    expect(its(h)).toEqual(its(again))
    expect(gaps(h)).toEqual([])
  }, 60_000)
})
