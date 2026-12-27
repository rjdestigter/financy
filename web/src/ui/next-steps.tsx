import { Button } from "react-aria-components"
import { hideNextSteps, type NextStep, nextSteps } from "../application/setup/next-steps.ts"
import type { Household } from "../contexts/household/index.ts"
import { Check } from "./icons.tsx"
import type { Session } from "./services.ts"

/** What's left to do after setting up. A step is here once there's a screen to do it on. */
export const NextSteps = ({ household, onBudget, onImport, onScheduled, session }: {
  readonly household: Household; readonly session: Session; readonly onImport: () => void; readonly onScheduled: () => void; readonly onBudget: () => void
}) => {
  const ways: { readonly [K in NextStep["kind"]]?: { readonly name: string; readonly go: () => void } } = {
    statements: { name: "Import", go: onImport }, olderDownload: { name: "Import", go: onImport }, regular: { name: "Open Scheduled", go: onScheduled }, budget: { name: "Open Budget", go: onBudget }
  }
  const steps = nextSteps(household, false).filter((s) => ways[s.kind]), done = steps.filter((s) => s.isDone).length
  if (household.preferences.nextSteps !== true || done === steps.length) return null
  return (
    <section className="next-steps" aria-labelledby="next-steps">
      <div className="section-title">
        <h2 id="next-steps">Next steps <span className="count">{done} of {steps.length} done</span></h2>
        <Button className="link" aria-label="Hide next steps" onPress={() => session.send({ type: "change", ...hideNextSteps })}>Hide</Button>
      </div>
      <div className="progress" aria-hidden="true"><span style={{ width: `${(done / steps.length) * 100}%` }} /></div>
      <ul className="rows">
        {steps.map(({ account, detail, isDone, kind, title }) => (
          <li key={`${kind} ${account ?? ""}`}>
            <span className={isDone ? "step done" : "step"}>{isDone && <><Check /><span className="unseen">Done:</span></>}</span>
            <span className="what"><span className="name">{title}</span><span className="detail">{detail}</span></span>
            {!isDone && <Button className="button" aria-label={`${ways[kind]!.name}: ${title}`} onPress={ways[kind]!.go}>{ways[kind]!.name}</Button>}
          </li>
        ))}
      </ul>
    </section>
  )
}
