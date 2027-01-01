import { describe, expect, it } from "vitest"
import { basisOf, countedTwice } from "../src/application/retirement/based-on.ts"
import { planOf } from "../src/application/retirement/plan-ahead.ts"
import { planView } from "../src/application/retirement/plan-view.ts"
import { answerPlan, type PlanAsk } from "../src/application/retirement/planner.ts"
import { after, answered, planForecast, questionIn, withoutTheApps } from "../src/application/retirement/playing.ts"
import { doneWords, planTransfers } from "../src/application/retirement/transfers.ts"
import { endedAt, openEndedJobs } from "../src/application/retirement/trying.ts"
import { answerLine, answerNote, assumedWords, gapsTitle, noEndWords, noLastDayWords, outcomeWords, questionAsks, questionTitle, trialTitle, trialWords, yearsThatMatter } from "../src/application/retirement/words.ts"
import type { Household, HouseholdCommand } from "../src/contexts/household/index.ts"
import type { RateScenario } from "../src/contexts/ledger/index.ts"
import type { FromWorker, ToWorker } from "../src/infrastructure/planner/messages.ts"
import { type PlanWorker, workerPlanner } from "../src/infrastructure/planner/worker-planner.ts"
import { $, d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* What the Plan screen asks and says, and how what it asks is worked out away from the window. */

const today = d("2026-12-07")
const id = () => { let n = 0; return () => `30000000-0000-4000-9000-${String(++n).padStart(12, "0")}` }
const all = (h: Household, commands: ReadonlyArray<HouseholdCommand>): Household => commands.reduce(after, h)

describe("what the plan is asked", () => {
  const startedOver = (h = demo()) => after(h, withoutTheApps(h))

  it("UB-20: the rest is answered for the returns that are looked at", () => {
    const h = startedOver(), scenario = "conservative" satisfies RateScenario
    expect(planView(h, today, scenario)!.question).toBeDefined()
    const done = all(h, answerPlan({ kind: "rest", household: h, today, scenario }, id()) as ReadonlyArray<HouseholdCommand>)
    expect(planView(done, today, scenario)!.question).toBeUndefined()
  }, 60_000)

  it("UB-23: an answer's preview is what picking it gives", () => {
    const h = startedOver(), before = structuredClone(h), previews = answerPlan({ kind: "previews", household: h, today, scenario: "expected" }, id()) as ReadonlyArray<{ account: string; outcome: Parameters<typeof outcomeWords>[1]; river: unknown }>
    expect(h).toEqual(before)
    const forecast = planForecast(h, today, "expected")!, question = questionIn(h, forecast)!, plan = planOf(h)!
    expect(previews.map((p) => p.account)).toEqual(question.accounts.map((a) => a.id))
    expect([questionTitle(question, plan, "Everyday Chequing", today), questionAsks(question, "Everyday Chequing")]).toEqual(["At 42 you have about $1,900 a month left over.", "Left alone it piles up in Everyday Chequing. Where should it go each month?"])
    expect(outcomeWords(question, previews[0]!.outcome, plan)).toEqual(["About $330k in it by 52", "Has $21.7k then"])
    const picked = answered(h, question, question.accounts[0]!, id())!
    expect(planView(after(h, picked), today, "expected")!.river).toEqual(previews[0]!.river)
  }, 60_000)

  it("starts a plan, or says why it can't", () => {
    const { retirement: _, ...h } = demo(), started = answerPlan({ kind: "start", household: h, today, start: { birth: d("1987-04-14"), stopAt: 60 } }, id())
    expect(started).toMatchObject({ says: expect.any(String) })
    expect(answerPlan({ kind: "start", household: h, today, start: { birth: d("2030-01-01"), stopAt: 60 } }, id())).toMatchObject({ refused: expect.any(String) })
  }, 60_000)
})

describe("the plan's words", () => {
  const h = demo(), plan = planOf(h)!, view = planView(h, today, "expected")!, low = planView(h, today, "conservative")!

  it("says whether the money lasts, and with other returns too", () => {
    expect([answerLine(view, plan), answerLine(low, plan)]).toEqual(["Your money lasts past 92", `Your money runs out at ${low.runsOutAt}`])
    expect(answerNote(view, [low], plan)).toMatch(/^With expected returns you'd have \$[\d,]+ left at 92, in today's dollars, counting every account\. With conservative returns: runs out at \d+\.$/)
  })
  it("says what it assumes, and never leaves out what makes the CPP figure a guess or nothing", () => {
    const { cppAt65: _, ...bare } = plan, partner = { name: "Sam", birth: plan.birth, cppStartAge: 65, oasStartAge: 65, yearsInCanada: 40, pensions: [] }
    expect(assumedWords(bare, true)).toBe("Plan to 92 · 2.1% inflation · CPP from 65, estimated from your pay · OAS from 67 · 1 other income · born Apr 14, 1987")
    expect(assumedWords({ ...bare, cppAt65: $(15000) }, true)).toContain("CPP from 65, from your statement")
    expect(assumedWords(bare, false)).toContain("no CPP, as your pay gives nothing to estimate it from")
    expect(assumedWords({ ...bare, cppAt65: $(0) }, false)).toContain("no CPP, by your statement")
    expect(assumedWords({ ...bare, partner }, true)).toContain("with Sam, without their CPP")
  })
  it("says what a trial changes, once it's worked out", () => {
    const trial = { before: h, changes: ["when CPP starts"] }, plans = { before: plan, now: plan }
    expect(trialTitle(trial)).toBe("You're trying a change")
    expect(trialTitle({ ...trial, changes: ["a", "b"] })).toBe("You're trying 2 changes")
    expect(trialWords(trial, view, low, plans)).toMatch(/^You changed when CPP starts\. Before, your money lasted past 92, with \$[\d,]+ left\. Now your money runs out at \d+/)
    expect(trialWords(trial, undefined, view, plans)).not.toContain("Before")
  })
  it("counts what's missing in the singular and the plural", () => {
    expect([gapsTitle(1), gapsTitle(3)]).toEqual(["1 stretch needs a transfer you haven't scheduled", "3 stretches need a transfer you haven't scheduled"])
    expect(noEndWords("expense", [{ monthly: $(20) }, { monthly: $(30) }], 92)).toBe("2 expenses have no end date, so they run for life in this forecast: about $50 a month until 92.")
    expect(noLastDayWords(["Acme"], 65)).toContain("Acme")
  })
  it("the years that matter end with the last one, and stop where it runs out", () => {
    expect(yearsThatMatter(view).at(-1)!.age).toBe(92)
    expect(yearsThatMatter(low).some((y) => y.age === low.runsOutAt)).toBe(true)
  })

  it("UB-21: a transfer someone set up opens, one the app made is changed", () => {
    const transfers = planTransfers(h, plan, view.moved, today), mine = transfers.filter((t) => !t.canChange).map((t) => t.item.name)
    expect(mine).toEqual(["Savings", "TFSA contribution"])
    expect(transfers).toHaveLength(9)
    expect(doneWords(plan, view.river, transfers, today)).toMatchObject({ isDry: false, text: expect.stringContaining("92") })
  })
  it("says every account is empty only when each of them is", () => {
    const short = (left: number) => doneWords(plan, { ages: [70.2, 70.3], isShort: [false, true], totals: [0, 0], bands: [-500_00, left].map((amount, i) => ({ account: h.ledger.accounts[i]!.id, amounts: [0, amount] })) }, [], today)
    expect([short(0), short(200_000_00)]).toEqual([
      { isDry: true, text: expect.stringContaining("From 70 there's nothing left to take from: every account is empty.") },
      { isDry: true, text: expect.stringContaining("From 70 your everyday account runs short, and what's left elsewhere can't cover it then.") }
    ])
  })
  it("says what everything rests on, and finds nothing counted twice in the sample", () => {
    const basis = basisOf(h, plan, view, today)
    expect(basis.map((b) => b.title)).toEqual(expect.arrayContaining(["Your accounts", "Your pay"]))
    expect(basis.every((b) => b.lines.length > 0 && b.lines.every((l) => l.name !== "" && l.text !== ""))).toBe(true)
    expect(countedTwice(h)).toEqual([])
  })

  it("a job with no last day can be ended the day before a birthday", () => {
    expect(openEndedJobs(h)).toEqual([])
    const jobs = h.scheduling.items.filter((i) => i.name === "Prairie Ridge Engineering"), open: Household = { ...h, scheduling: { ...h.scheduling, items: h.scheduling.items.map((i) => (jobs.includes(i) ? { ...i, schedule: { ...i.schedule, end: { kind: "never" } } } : i)) } }
    const found = openEndedJobs(open), ended = all(open, [endedAt(open, found, 65, today)!.command])
    expect(found.map((i) => i.name)).toEqual(["Prairie Ridge Engineering"])
    expect(ended.scheduling.items.find((i) => i.id === found[0]!.id)!.schedule.end).toEqual({ kind: "on", day: d("2052-04-13") })
  })
})

describe("working it out away from the window", () => {
  const h = {} as Household
  const about = (scenario: RateScenario): Extract<PlanAsk, { scenario: RateScenario }> & { kind: "stop" } => ({ kind: "stop", household: h, today, scenario })
  const office = (most: number) => {
    const made: Array<PlanWorker & { readonly asked: Array<ToWorker>; ended: boolean; readonly says: (said: FromWorker) => void }> = []
    const planner = workerPlanner(() => {
      const worker = {
        onmessage: null as PlanWorker["onmessage"], onerror: null as PlanWorker["onerror"], asked: [] as Array<ToWorker>, ended: false,
        postMessage: (ask: ToWorker) => void worker.asked.push(ask), terminate: () => { worker.ended = true }, says: (data: FromWorker) => worker.onmessage?.({ data })
      }
      made.push(worker)
      return worker
    }, most)
    return { made, planner }
  }
  const soon = () => new Promise<void>((resolve) => setTimeout(resolve))
  const never = new AbortController().signal

  it("keeps the rest waiting for a worker that's free, and uses it again", async () => {
    const { made, planner } = office(1), first = planner.ask(about("expected"), never), second = planner.ask(about("optimistic"), never)
    await soon()
    expect(made.map((w) => w.asked.length)).toEqual([1])
    made[0]!.says({ answer: 60 })
    expect(await first).toBe(60)
    expect(made.map((w) => w.asked.length)).toEqual([2])
    made[0]!.says({ answer: 58 })
    expect(await second).toBe(58)
  })
  it("ends the worker of what's given up, and goes on with the next", async () => {
    const { made, planner } = office(1), stop = new AbortController(), first = planner.ask(about("expected"), stop.signal), second = planner.ask(about("optimistic"), never)
    await soon()
    stop.abort()
    await expect(first).rejects.toThrow()
    expect(made.map((w) => w.ended)).toEqual([true, false])
    made[1]!.says({ answer: 61 })
    expect(await second).toBe(61)
  })
  it("never starts what's given up while it waits", async () => {
    const { made, planner } = office(1), stop = new AbortController(), first = planner.ask(about("expected"), never), second = planner.ask(about("optimistic"), stop.signal)
    await soon()
    stop.abort()
    await expect(second).rejects.toThrow()
    made[0]!.says({ answer: 60 })
    await first
    expect([made.length, made[0]!.asked.length, made[0]!.ended]).toEqual([1, 1, false])
  })
  it("says why something couldn't be worked out, and starts afresh after it", async () => {
    const { made, planner } = office(1), first = planner.ask(about("expected"), never)
    await soon()
    made[0]!.says({ failed: "No room." })
    await expect(first).rejects.toThrow("No room.")
    const second = planner.ask(about("expected"), never)
    await soon()
    made[1]!.onerror?.({ message: "Gone." })
    await expect(second).rejects.toThrow("Gone.")
    expect(made.map((w) => w.ended)).toEqual([true, true])
  })
  it("says so when a worker can't be started, and goes on with the rest", async () => {
    let tries = 0
    const planner = workerPlanner(() => { tries += 1; throw new Error("Workers are blocked.") }, 1), both = [planner.ask(about("expected"), never), planner.ask(about("optimistic"), never)]
    expect((await Promise.allSettled(both)).map((r) => r.status === "rejected" && (r.reason as Error).message)).toEqual(["Workers are blocked.", "Workers are blocked."])
    expect(tries).toBe(2)
  })
})
