import type { Cents } from "../shared-kernel/index.ts"

/**
 * What's spent and still scheduled against a plan. The whole width stands for the larger of the two, and past the plan it turns to a
 * warning with a gap where the plan ends. What it shows is said in words beside it.
 */
export const ProgressBar = ({ colour, planned, scheduled, spent, tick }: {
  readonly spent: Cents; readonly scheduled: Cents; readonly planned: Cents; readonly colour: string
  /** How far through the month it is, from 0 to 1. */
  readonly tick?: number | undefined
}) => {
  const all = Math.max(spent, 0) + Math.max(scheduled, 0), whole = Math.max(planned, all, 1), share = (n: number) => `${(Math.max(n, 0) / whole) * 100}%`, isOver = all > planned && planned > 0
  return (
    <span className="progress-bar" style={{ color: isOver ? "var(--warn)" : colour }} aria-hidden="true">
      <span className="track">
        <span style={{ width: share(spent) }} /><span className="ahead" style={{ width: share(scheduled) }} />
        {isOver && <span className="plan-ends" style={{ left: share(planned) }} />}
      </span>
      {tick !== undefined && planned > 0 && <span className="tick-mark" style={{ left: share(planned * tick) }} />}
    </span>
  )
}
