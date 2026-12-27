import { useState } from "react"
import type { PayStory } from "../application/pay/story.ts"
import { wasPaidFor } from "../application/pay/story-words.ts"
import { wholeMoney } from "../application/pay/figures.ts"
import type { JobPay } from "../contexts/payroll/index.ts"
import { Days, Money } from "../shared-kernel/index.ts"
import { shareColours } from "./pay-shares.ts"
import { useWidth } from "./use-width.ts"

/* What each pay of the year comes to. It doesn't start at zero: the changes are what's looked at. */

const height = 120, top = 10, bottom = 20, left = 64, right = 20
const monthOf = (p: JobPay): string => Days.monthNames[Days.civil(p.pay.payDate).month - 1]!

export const YearsPaysChart = ({ story: { it, next, year } }: { readonly story: PayStory }) => {
  const [box, width] = useWidth(), [over, setOver] = useState<JobPay>()
  const all = [...year, ...(next ? [next] : [])], nets = all.map((p) => p.pay.net), low = Math.min(...nets), high = Math.max(...nets), room = Math.max((high - low) * 0.15, 2000)
  const inner = Math.max(width - left - right, 1), foot = height - bottom, colour = shareColours.net, first = year[0], last = year.at(-1)
  const x = (i: number) => left + (i / Math.max(all.length - 1, 1)) * inner, y = (net: number) => foot - ((net - low + room) / (high - low + room * 2)) * (foot - top)
  const nearest = (at: number) => all.reduce((so, p, i) => (Math.abs(x(i) - at) < Math.abs(x(all.indexOf(so)) - at) ? p : so))
  if (!first || !last) return null
  return (
    <div className="chart years-pays" ref={box}>
      {width > 0 && (
        <svg
          width={width} height={height} role="img" aria-label={`Each pay of the year: ${wholeMoney(first.pay.net)} at first, ${wholeMoney(it.pay.net)} for this one, ${wholeMoney(last.pay.net)} for the last`}
          onPointerMove={(e) => setOver(nearest(e.clientX - e.currentTarget.getBoundingClientRect().left))} onPointerLeave={() => setOver(undefined)}
        >
          {[...new Set([low, high])].map((net) => (
            <g key={net}><line x1={left} x2={width} y1={y(net)} y2={y(net)} stroke="var(--line)" /><text x={left - 8} y={y(net) + 3} className="axis" textAnchor="end">{wholeMoney(Money.cents(net))}</text></g>
          ))}
          {/* A pay holds until the next one. The next year's is on its own. */}
          <path className="line" stroke={colour} strokeWidth="2" d={year.map((p, i) => (i === 0 ? `M${x(i)},${y(p.pay.net)}` : `H${x(i)}V${y(p.pay.net)}`)).join("")} />
          {year.map((p, i) => <circle key={`${p.pay.payDate} ${i}`} cx={x(i)} cy={y(p.pay.net)} r={(p === it ? 5.5 : 3) + (p === over ? 1.5 : 0)} fill={p === it || !p.working ? colour : "var(--bg)"} stroke={colour} strokeWidth="2" />)}
          {next && <circle cx={x(year.length)} cy={y(next.pay.net)} r={next === over ? 5 : 3.5} fill="var(--bg)" stroke={colour} strokeWidth="1.5" strokeDasharray="2 2" />}
          <text x={x(0)} y={height - 4} className="axis" textAnchor="middle">{monthOf(first)}</text>
          {!next && year.length > 1 && <text x={x(year.length - 1)} y={height - 4} className="axis" textAnchor="middle">{monthOf(last)}</text>}
          {next && <text x={x(year.length) + right} y={height - 4} className="axis" textAnchor="end">{monthOf(next)} {Days.civil(next.pay.payDate).year}</text>}
        </svg>
      )}
      {over && <div className="chart-tooltip" style={{ left: Math.max(0, Math.min(x(all.indexOf(over)) - 105, width - 210)) }}><span>{wasPaidFor(over)}{over === next ? `, the first pay of ${Days.civil(over.pay.payDate).year}` : ""}</span></div>}
    </div>
  )
}
