import { useState } from "react"
import { wholeMoney } from "../application/investments/words.ts"
import type { HistoryPoint, YearsIncome } from "../contexts/investments/index.ts"
import { type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { barPath } from "./bill-charts.tsx"
import { scaleOf } from "./chart-scale.ts"
import { useWidth } from "./use-width.ts"

/* What everything has been worth against what was put in, and what a year's months paid. */

const right = 48, tooltipWidth = 210
const inside = (x: number, width: number): number => Math.max(0, Math.min(x - tooltipWidth / 2, width - tooltipWidth))
const path = (points: ReadonlyArray<HistoryPoint>, x: (d: Day) => number, y: (c: number) => number, of: "value" | "netDeposits"): string =>
  points.map((p, i) => `${i === 0 ? "M" : "L"}${x(p.date).toFixed(1)},${y(p[of]).toFixed(1)}`).join("")

const Grid = ({ inner, lines, y }: { readonly lines: ReadonlyArray<number>; readonly inner: number; readonly y: (c: number) => number }) => lines.map((c) => (
  <g key={c} aria-hidden="true"><line x2={inner} y1={y(c)} y2={y(c)} stroke="var(--line)" strokeWidth={c === 0 ? 1 : 0.5} /><text x={inner + 8} y={y(c) + 3} className="axis">{Money.compactMoney(Money.cents(Math.round(c)))}</text></g>
))

/** The starts of months or years between two days, no more than there's room for. */
const marksBetween = (from: Day, to: Day, room: number): ReadonlyArray<{ readonly day: Day; readonly name: string }> => {
  const { month, year } = Days.civil(from), months = Math.max(1, Math.round(Days.daysBetween(from, to) / 30.4)), every = [1, 2, 3, 6, 12, 24, 60].find((n) => months / n <= room) ?? 120
  return Array.from({ length: months + 2 }, (_, i) => Days.addMonths(Days.day(year, month, 1), i)).filter((d) => {
    const on = Days.civil(d)
    return d >= from && d <= to && (on.year * 12 + on.month - 1) % every === 0
  }).map((day) => ({ day, name: every >= 12 ? String(Days.civil(day).year) : Days.monthYear(day) }))
}

export const ValueChart = ({ points }: { readonly points: ReadonlyArray<HistoryPoint> }) => {
  const [box, width] = useWidth(), [over, setOver] = useState<number>(), height = 220, top = 10, foot = height - 20, last = points.length - 1, end = points[last]!, from = points[0]!.date
  // The lines are told apart by how far apart they are, so the scale begins near the lowest of them, not at nothing.
  const scale = scaleOf(points.flatMap((p) => [p.value, p.netDeposits])), inner = Math.max(width - right, 1), days = Math.max(1, Days.daysBetween(from, end.date))
  const x = (d: Day) => (Days.daysBetween(from, d) / days) * inner, y = (c: number) => top + (1 - (c - scale.from) / (scale.to - scale.from)) * (foot - top)
  const nearest = (clientX: number, chart: Element): number => {
    const day = from + ((clientX - chart.getBoundingClientRect().left) / inner) * days
    return points.reduce((best, p, i) => (Math.abs(p.date - day) < Math.abs(points[best]!.date - day) ? i : best), 0)
  }
  const says = (p: HistoryPoint) => `${Days.mediumDate(p.date)}: worth ${wholeMoney(p.value)}, put in ${wholeMoney(p.netDeposits)}, growth ${wholeMoney(Money.subtract(p.value, p.netDeposits))}`, at = over === undefined ? undefined : points[over]
  return (
    <>
      <ul className="legend">
        <li><svg width="16" height="4" aria-hidden="true"><line x2="16" y1="2" y2="2" stroke="var(--acc)" strokeWidth="2" /></svg>Value</li>
        <li><svg width="16" height="4" aria-hidden="true"><line x2="16" y1="2" y2="2" stroke="var(--mute)" strokeWidth="1.5" strokeDasharray="4 3" /></svg>Put in (deposits less withdrawals)</li>
      </ul>
      <div className="chart" ref={box}>
        {width > 0 && (
          <>
            <input
              type="range" className="unseen" aria-label="Value and what you put in, on a day" min={0} max={last} value={Math.min(over ?? last, last)} aria-valuetext={says(at ?? end)}
              onFocus={() => setOver((i) => i ?? last)} onBlur={() => setOver(undefined)} onChange={(e) => setOver(Number(e.target.value))}
            />
            <svg width={width} height={height} role="img" aria-label={`Value and what you put in. ${says(end)}`} onPointerMove={(e) => setOver(nearest(e.clientX, e.currentTarget))} onPointerLeave={() => setOver(undefined)}>
              <Grid lines={scale.lines} inner={inner} y={y} />
              {marksBetween(from, end.date, Math.max(2, Math.floor(inner / 90))).map(({ day, name }) => <text key={day} x={Math.min(Math.max(x(day), name.length * 3), inner - name.length * 3)} y={height - 4} textAnchor="middle" className="axis">{name}</text>)}
              <path d={`${path(points, x, y, "value")}L${path(points.toReversed(), x, y, "netDeposits").slice(1)}Z`} fill="var(--acc)" opacity="0.1" />
              <path d={path(points, x, y, "netDeposits")} className="line" stroke="var(--mute)" strokeDasharray="4 3" style={{ strokeWidth: 1.5 }} />
              <path d={path(points, x, y, "value")} className="line" stroke="var(--acc)" />
              {at && (
                <>
                  <line x1={x(at.date)} x2={x(at.date)} y1={top} y2={foot} stroke="var(--ink)" strokeOpacity="0.25" />
                  <circle cx={x(at.date)} cy={y(at.netDeposits)} r="4" fill="var(--mute)" stroke="var(--bg)" strokeWidth="2" /><circle cx={x(at.date)} cy={y(at.value)} r="4" fill="var(--acc)" stroke="var(--bg)" strokeWidth="2" />
                </>
              )}
            </svg>
            {at && (
              <div className="chart-tooltip" style={{ left: inside(x(at.date), width) }}>
                <span className="hint">{Days.mediumDate(at.date)}</span>
                <span className="item"><span>Value</span><span>{wholeMoney(at.value)}</span></span><span className="item"><span>Put in</span><span>{wholeMoney(at.netDeposits)}</span></span>
                <span className="item total"><span>Growth</span><span>{wholeMoney(Money.subtract(at.value, at.netDeposits))}</span></span>
              </div>
            )}
          </>
        )}
      </div>
    </>
  )
}

const kinds = [{ of: "dividends", name: "Dividends", colour: "var(--play-1)" }, { of: "interest", name: "Interest", colour: "var(--play-4)" }] as const

export const IncomeChart = ({ income, year }: { readonly income: YearsIncome; readonly year: number }) => {
  const [box, width] = useWidth(), [over, setOver] = useState<number>(), height = 200, top = 8, foot = height - 20
  // What was taken back can leave a month below zero: it goes down from the line.
  const stacks = Array.from({ length: 12 }, (_, i) => kinds.reduce<{ readonly up: Cents; readonly down: Cents; readonly bars: ReadonlyArray<{ readonly kind: (typeof kinds)[number]; readonly from: Cents; readonly to: Cents }> }>((so, kind) => {
    const amount = income[kind.of][i] ?? Money.zero, from = amount < 0 ? so.down : so.up, to = Money.add(from, amount)
    return amount === 0 ? so : { ...(amount < 0 ? { up: so.up, down: to } : { up: to, down: so.down }), bars: [...so.bars, { kind, from, to }] }
  }, { up: Money.zero, down: Money.zero, bars: [] }))
  const scale = scaleOf([0, ...stacks.flatMap((s) => [s.up, s.down])], 4, 1000), inner = Math.max(width - right, 1), slot = inner / 12, thick = Math.min(slot * 0.62, 32)
  const y = (c: number) => top + (1 - (c - scale.from) / (scale.to - scale.from)) * (foot - top), month = (i: number) => `${Days.monthNames[i]} ${year}`
  const says = (i: number) => `${month(i)}: ${kinds.map((k) => `${k.name.toLowerCase()} ${Money.formatMoney(income[k.of][i] ?? Money.zero)}`).join(", ")}`
  return (
    <div>
      <ul className="legend">{kinds.map((k) => <li key={k.of}><i className="swatch" style={{ background: k.colour }} />{k.name}</li>)}</ul>
      <div className="chart" ref={box}>
        {width > 0 && (
          <input
            type="range" className="unseen" aria-label="Dividends and interest, in a month" min={0} max={11} value={over ?? 0} aria-valuetext={says(over ?? 0)}
            onFocus={() => setOver((i) => i ?? 0)} onBlur={() => setOver(undefined)} onChange={(e) => setOver(Number(e.target.value))}
          />
        )}
        {width > 0 && (
          <svg
            width={width} height={height} role="group" aria-label={`Dividends and interest by month in ${year}`}
            onPointerMove={(e) => setOver(Math.max(0, Math.min(11, Math.floor((e.clientX - e.currentTarget.getBoundingClientRect().left) / slot))))} onPointerLeave={() => setOver(undefined)}
          >
            <Grid lines={scale.lines} inner={inner} y={y} />
            {over !== undefined && <rect x={slot * over} y={top} width={slot} height={foot - top} fill="var(--ink)" opacity="0.05" />}
            {stacks.map(({ bars, down, up }, i) => bars.map(({ from, kind, to }) => {
              const isLast = to === up || to === down, near = y(from), far = y(to), space = isLast ? 0 : Math.min(2, Math.abs(near - far) / 2)
              return <path key={`${i}${kind.of}`} role="img" aria-label={`${month(i)}, ${kind.name}, ${Money.formatMoney(Money.subtract(to, from))}`} d={barPath(slot * i + (slot - thick) / 2, thick, near, far + (far < near ? space : -space), isLast)} fill={kind.colour} />
            }))}
            {Days.monthNames.map((name, i) => <text key={name} x={slot * (i + 0.5)} y={height - 4} textAnchor="middle" className="axis" aria-hidden="true">{slot < 30 ? name.slice(0, 1) : name}</text>)}
          </svg>
        )}
        {over !== undefined && (
          <div className="chart-tooltip" style={{ left: inside(slot * (over + 0.5), width) }}>
            <span className="hint">{month(over)}</span>
            {kinds.map((k) => <span key={k.of} className="item"><span>{k.name}</span><span>{Money.formatMoney(income[k.of][over] ?? Money.zero)}</span></span>)}
          </div>
        )}
      </div>
    </div>
  )
}
