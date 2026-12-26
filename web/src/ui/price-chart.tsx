import { useState } from "react"
import { isReturn, type Purchase, unitPrice } from "../contexts/purchases/index.ts"
import { type Day, Days, Money } from "../shared-kernel/index.ts"
import { useWidth } from "./use-width.ts"

/* What one of something cost, each time it was bought. The purchases listed under it say the same in words. */

const height = 120, top = 10, bottom = 20, right = 56, left = 6

/** A little room above and below, in whole cents. It doesn't start at zero: the change is what's looked at. */
const rangeOf = (prices: ReadonlyArray<number>) => {
  const low = Math.min(...prices), high = Math.max(...prices), room = Math.max((high - low) * 0.15, high * 0.02, 1)
  return { from: Math.max(0, low - room), to: high + room }
}

/** Days with room for their names, the first and the last among them. */
const named = (days: ReadonlyArray<Day>, x: (d: Day) => number): ReadonlyArray<Day> => {
  const last = days.at(-1)!
  return [...days.slice(0, -1).reduce<ReadonlyArray<Day>>((so, d) =>
    ((so.length === 0 || x(d) - x(so.at(-1)!) >= 56) && x(last) - x(d) >= 56 ? [...so, d] : so), []), last]
}

interface Its { readonly bought: ReadonlyArray<Purchase>; readonly name: string; readonly say: (p: Purchase) => string }

/** Nothing until there are two prices to compare. */
export const PriceChart = ({ bought, ...rest }: Its) => {
  const points = bought.filter((p) => !isReturn(p))
  return points.length < 2 ? null : <Plot bought={points} {...rest} />
}

const Plot = ({ bought: points, name, say }: Its) => {
  const [box, width] = useWidth(), [over, setOver] = useState<Purchase>(), first = points[0]!, last = points.at(-1)!
  const { from, to } = rangeOf(points.map(unitPrice)), inner = Math.max(1, width - left - right), span = last.day - first.day
  const x = (d: Day) => left + (span === 0 ? inner / 2 : ((d - first.day) / span) * inner)
  const y = (price: number) => top + (1 - (price - from) / (to - from)) * (height - top - bottom)
  const lines = [from + (to - from) * 0.1, (from + to) / 2, to - (to - from) * 0.1]
  const nearest = (at: number) => points.reduce((so, p) => (Math.abs(x(p.day) - at) <= Math.abs(x(so.day) - at) ? p : so))
  return (
    <div className="chart price-chart" ref={box}>
      {width > 0 && (
        <svg
          width={width} height={height} role="img" aria-label={`Price of ${name} over time: ${say(first)} on ${Days.mediumDate(first.day)}, ${say(last)} on ${Days.mediumDate(last.day)}`}
          onPointerMove={(e) => setOver(nearest(e.clientX - e.currentTarget.getBoundingClientRect().left))} onPointerLeave={() => setOver(undefined)}
        >
          {lines.map((price) => (
            <g key={price}>
              <line x1={left} x2={left + inner} y1={y(price)} y2={y(price)} stroke="var(--line)" strokeWidth="0.5" />
              <text x={left + inner + 10} y={y(price) + 3} className="axis">{Money.formatMoney(Money.rounded(price))}</text>
            </g>
          ))}
          {named(points.map((p) => p.day), x).map((d) => (
            <text key={d} x={x(d)} y={height - 4} className="axis" textAnchor={x(d) < 24 ? "start" : "middle"}>{Days.monthDay(d)}</text>
          ))}
          {/* A price holds until the next one. */}
          <path className="line" stroke="var(--acc)" d={points.map((p, i) => (i === 0 ? `M${x(p.day)},${y(unitPrice(p))}` : `H${x(p.day)}V${y(unitPrice(p))}`)).join("")} />
          {points.map((p) => <circle key={p.line} cx={x(p.day)} cy={y(unitPrice(p))} r={over?.line === p.line ? 5 : points.length > 40 ? 2.5 : 3.5} fill="var(--acc)" stroke="var(--bg)" strokeWidth={points.length > 40 ? 0.5 : 1.5} />)}
        </svg>
      )}
      {over && (
        <div className="chart-tooltip" style={{ left: Math.max(0, Math.min(x(over.day) - 105, width - 210)) }}>
          <span className="balance">{say(over)}</span><span className="hint">{Days.mediumDate(over.day)} · {over.payee}</span>
        </div>
      )}
    </div>
  )
}
