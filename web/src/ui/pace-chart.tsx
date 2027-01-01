import type { Cents } from "../shared-kernel/index.ts"
import { useWidth } from "./use-width.ts"

/* A month's day-to-day spending so far, against spending it evenly. */

const height = 150, top = 22, bottom = 20, side = 6

export const PaceChart = ({ isWarning, labels, plan, running, days, today }: {
  /** What's spent by the end of each day so far. */
  readonly running: ReadonlyArray<Cents>
  readonly days: number
  readonly plan: Cents
  /** The day of the month it is. Undefined for a month that's over or still to come. */
  readonly today: number | undefined
  readonly isWarning: boolean
  readonly labels: { readonly spent: string; readonly pace: string | undefined; readonly plan: string | undefined; readonly first: string; readonly last: string }
}) => {
  const [box, width] = useWidth(), spent = running.at(-1) ?? 0, most = Math.max(plan, ...running, 1), inner = Math.max(width - side * 2, 1), foot = height - bottom
  const x = (day: number) => side + (day / days) * inner, y = (amount: number) => foot - (Math.max(amount, 0) / most) * (foot - top)
  const at = running.length, colour = isWarning ? "var(--warn)" : "var(--acc)", even = today === undefined ? 0 : (plan * today) / days
  // To the right of today, or to its left once most of the month is behind.
  const isLate = at > days * 0.7, beside = { x: x(at) + (isLate ? -10 : 10), textAnchor: isLate ? "end" as const : "start" as const }
  const spentAt = Math.min(Math.max(y(spent) - 6, top + 10), foot - 6), isClose = Math.abs(y(even) + 4 - spentAt) < 14
  const paceAt = isClose ? (spentAt + 14 > foot - 4 ? spentAt - 14 : spentAt + 14) : y(even) + 4
  return (
    <div className="chart pace-chart" ref={box}>
      {width > 0 && (
        <svg width={width} height={height} role="img" aria-label={[labels.spent, labels.pace, labels.plan].filter((l) => l !== undefined).join(", ")}>
          <line x1={side} x2={side + inner} y1={foot} y2={foot} stroke="var(--line)" />
          {plan > 0 && <line x1={x(0)} y1={y(0)} x2={x(days)} y2={y(plan)} stroke="var(--faint)" strokeDasharray="3 4" />}
          {today !== undefined && <line x1={x(today)} x2={x(today)} y1={top} y2={foot} stroke="var(--ink)" strokeOpacity="0.18" />}
          {today !== undefined && plan > 0 && (
            <>
              <line x1={x(today)} y1={y(spent)} x2={x(days)} y2={y(plan)} stroke="var(--acc)" strokeOpacity="0.6" strokeWidth="1.5" strokeDasharray="5 4" />
              <circle cx={x(today)} cy={y(even)} r="3" fill="var(--bg)" stroke="var(--faint)" />
            </>
          )}
          {at > 0 && (
            <>
              <polyline points={[`${x(0)},${y(0)}`, ...running.map((r, i) => `${x(i + 1)},${y(r)}`)].join(" ")} fill="none" stroke={colour} strokeWidth="2.5" strokeLinejoin="round" strokeLinecap="round" />
              <circle cx={x(at)} cy={y(spent)} r="4.5" fill={colour} />
              <text {...beside} y={spentAt} className="low-label">{labels.spent}</text>
            </>
          )}
          {labels.pace !== undefined && <text {...beside} y={paceAt} className="axis on-pace">{labels.pace}</text>}
          {plan > 0 && <circle cx={x(days)} cy={y(plan)} r="3.5" fill="var(--acc)" />}
          <text x={side + inner} y={11} className="axis" textAnchor="end">{labels.plan}</text>
          <text x={side} y={height - 4} className="axis">{labels.first}</text>
          {today !== undefined && today > 3 && today < days - 3 && <text x={x(today)} y={height - 4} className="axis" textAnchor="middle">Today</text>}
          <text x={side + inner} y={height - 4} className="axis" textAnchor="end">{labels.last}</text>
        </svg>
      )}
    </div>
  )
}
