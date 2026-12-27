import { trendWords } from "../application/where-it-went.ts"
import type { Trend } from "../contexts/budgeting/index.ts"
import { type Cents, Days, Money } from "../shared-kernel/index.ts"
import { scaleOf } from "./chart-scale.ts"
import { useWidth } from "./use-width.ts"

/* What a category took each month, against its average. The month that goes on is paler. */

const height = 130, top = 16, bottom = 18, left = 44, corner = 3
const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })

export const TrendChart = ({ trend }: { readonly trend: Trend }) => {
  const [box, width] = useWidth(), { average, months } = trend, { lines, to } = scaleOf([0, ...months.map((m) => Math.max(m.spent, 0)), average ?? 0], 2, 1000)
  const foot = height - bottom, slot = Math.max(width - left, 1) / months.length, thick = Math.min(slot * 0.62, 30), y = (c: number) => foot - (Math.max(c, 0) / to) * (foot - top)
  return (
    <figure className="trend">
      <h3>Month by month</h3>
      <div className="chart" ref={box}>
        {width > 0 && (
          <svg width={width} height={height} role="img" aria-label={`Spending by month: ${months.map((m) => `${Days.monthName(m.month)} ${Days.civil(m.month).year} ${whole(m.spent)}${m.isGoingOn ? " so far" : ""}`).join(", ")}`}>
            {lines.filter((l) => l >= 0).map((l) => (
              <g key={l}><line x1={left} x2={width} y1={y(l)} y2={y(l)} stroke="var(--line)" /><text x={left - 8} y={y(l) + 3} className="axis" textAnchor="end">{Money.compactMoney(Money.cents(Math.round(l)))}</text></g>
            ))}
            {months.map((m, i) => {
              const x = left + slot * i + (slot - thick) / 2, at = y(m.spent), tall = foot - at, round = Math.min(corner, tall)
              return (
                <g key={m.month} className="slot">
                  <title>{`${Days.monthYear(m.month)}: ${whole(m.spent)}${m.isGoingOn ? " so far" : ""}`}</title>
                  <rect x={left + slot * i} y={top} width={slot} height={foot - top} fill="transparent" />
                  {tall > 0 && <path className="mark" d={`M${x},${foot}V${at + round}q0,${-round} ${round},${-round}H${x + thick - round}q${round},0 ${round},${round}V${foot}Z`} fill={m.isGoingOn ? "var(--faint)" : "var(--acc)"} opacity={m.isGoingOn ? 0.45 : 0.7} />}
                  {m.isGoingOn && <text x={x + thick / 2} y={Math.min(at, foot) - 4} className="axis" textAnchor="middle">so far</text>}
                  <text x={x + thick / 2} y={height - 4} className="axis" textAnchor="middle">{Days.monthNames[Days.civil(m.month).month - 1]!.slice(0, slot < 26 ? 1 : 3)}</text>
                </g>
              )
            })}
            {average !== undefined && (
              <>
                <line x1={left} x2={width} y1={y(average)} y2={y(average)} stroke="var(--mute)" strokeDasharray="3 3" />
                <text x={left + 2} y={y(average) - 4} className="axis on-pace">average {whole(average)}</text>
              </>
            )}
          </svg>
        )}
      </div>
      <figcaption className="hint">{trendWords(trend)}</figcaption>
    </figure>
  )
}
