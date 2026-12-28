import { useMemo } from "react"
import { Button } from "react-aria-components"
import { hasNextToPlan, nextToPlan } from "../application/investments/next-to-plan.ts"
import type { InvestmentReport } from "../application/investments/report.ts"
import { atMost, guidelineSays, nextToPlanSays, percent, planLasts, wholeMoney } from "../application/investments/words.ts"
import { planOf } from "../application/retirement/plan-ahead.ts"
import type { Household } from "../contexts/household/index.ts"
import type { Day } from "../shared-kernel/index.ts"
import { Missing, Section } from "./investment-parts.tsx"
import { useWorkedOut } from "./use-planner.ts"

/* The investments next to the retirement plan. Without a plan, or an account it counts, there's nothing to say. */

export const PlanSection = ({ household, onOpenPlan, report, today }: { readonly household: Household; readonly report: InvestmentReport; readonly today: Day; readonly onOpenPlan: () => void }) => {
  const plan = useMemo(() => planOf(household), [household]), scenario = household.preferences.rateScenario ?? "expected", asked = plan && hasNextToPlan(household, report, plan) ? household : undefined
  const its = useWorkedOut("view", asked, today, scenario), low = useWorkedOut("view", scenario === "conservative" ? undefined : asked, today, "conservative"), view = its.latest
  const rows = useMemo(() => (view ? nextToPlan(household, report, view, today) : []), [household, report, today, view])
  if (!plan || !asked || (its.now && rows.length === 0)) return null
  const isStale = its.now === undefined, hasGuideline = rows.some((r) => r.guideline)
  return (
    <Section id="next-to-plan" title="Next to your plan" says="What went into each account, and what your retirement plan counts on." controls={<Button className="button" onPress={onOpenPlan}>Open Plan</Button>}>
      {its.problem !== undefined ? <p className="hint">The plan couldn't be worked out. {its.problem}</p> : !view ? <p className="none" role="status">Working it out…</p> : (
        <div aria-busy={isStale}>
          <p className="plan-lasts">{isStale ? "Working it out…" : planLasts(view, low.now, plan)}</p>
          <div className="wide-table" tabIndex={0} role="region" aria-labelledby="next-to-plan">
            <table className="invested">
              <thead>
                <tr><th scope="col">Account</th><th scope="col">Worth</th><th scope="col">Went in<br />last 12 months</th><th scope="col">Plan counts on<br />next 12 months</th><th scope="col">Growth the plan<br />assumes a year</th>{hasGuideline && <th scope="col">Guideline for what's<br />in it, after costs</th>}</tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.id}>
                    <th scope="row">{r.name}{r.note !== undefined && <span className="hint">{r.note}</span>}</th>
                    <td>{wholeMoney(r.worth)}</td><td>{r.wentIn === undefined ? <Missing /> : wholeMoney(r.wentIn)}</td><td>{wholeMoney(r.countsOn)}</td><td className="mute">{r.rate === undefined ? "None set" : percent(r.rate)}</td>{hasGuideline && <td>{r.guideline ? atMost(percent(r.guideline.rate), r.guideline.isAtMost) : <Missing />}</td>}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <p className="hint">{nextToPlanSays}</p>
          {hasGuideline && <p className="hint">{guidelineSays}</p>}
        </div>
      )}
    </Section>
  )
}
