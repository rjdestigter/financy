import { useState } from "react"
import type { BalanceOverTime, OwedAt } from "../application/mortgage/payoff.ts"
import { type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { scaleOf } from "./chart-scale.ts"
import { useWidth } from "./use-width.ts"

/* What's owed over the years: by its statements, as planned, and as it would go without the extra payments. */

const height = 220, top = 22, bottom = 20, right = 48
const whole = (c: Cents) => Money.formatMoney(c, { decimals: false })

const Key = ({ dashed = false, name, stroke }: { readonly name: string; readonly stroke: string; readonly dashed?: boolean }) => (
  <li><svg width="16" height="4" aria-hidden="true"><line x2="16" y1="2" y2="2" stroke={stroke} strokeWidth="2.5" strokeDasharray={dashed ? "3 3" : "none"} /></svg>{name}</li>
)

/** The first of January of some years, with room for each. */
const yearsIn = (from: Day, to: Day, width: number): ReadonlyArray<Day> => {
  const first = Days.civil(from).year + 1, last = Days.civil(to).year, every = [1, 2, 5, 10].find((n) => width / ((last - first + 1) / n) >= 44) ?? 10
  return Array.from({ length: Math.max(last - first + 1, 0) }, (_, i) => first + i).filter((y) => y % every === 0).map((y) => Days.day(y, 1, 1))
}

export const MortgageChart = ({ over: { payoffDay, planned, regularOnly, statements }, today }: { readonly over: BalanceOverTime; readonly today: Day }) => {
  const [box, width] = useWidth(), [at, setAt] = useState<Day>()
  const all = [...statements, ...planned, ...regularOnly], from = all.map((p) => p.day).reduce(Days.earliest, today), to = all.map((p) => p.day).reduce(Days.latest, Days.addMonths(today, 12))
  const scale = scaleOf([0, ...all.map((p) => p.balance)]), inner = Math.max(width - right, 1), foot = height - bottom
  const x = (d: Day) => ((d - from) / (to - from)) * inner, y = (c: number) => top + (1 - (c - scale.from) / (scale.to - scale.from)) * (foot - top)
  const path = (points: ReadonlyArray<OwedAt>) => points.map(({ balance, day }, i) => `${i === 0 ? "M" : "L"}${x(day).toFixed(1)},${y(balance).toFixed(1)}`).join("")
  const owedBy = (points: ReadonlyArray<OwedAt>, day: Day) => points.findLast((p) => p.day <= day)?.balance
  const start = planned[0]!.day, isBefore = at !== undefined && at < start
  const readings = (day: Day) => (day < start ? [{ name: "Statement", owed: owedBy(statements, day) }]
    : [{ name: regularOnly.length > 0 ? "With extra payments" : "Balance", owed: owedBy(planned, day) }, ...(regularOnly.length > 0 ? [{ name: "Regular payments only", owed: owedBy(regularOnly, day) }] : [])]).flatMap(({ name, owed }) => (owed === undefined ? [] : [{ name, owed }]))
  // By the month: that's how far apart the points are.
  const step = (day: Day) => (Days.civil(day).year - Days.civil(from).year) * 12 + Days.civil(day).month - Days.civil(from).month
  const monthAt = (i: number) => {
    const { month, year } = Days.civil(Days.addMonths(Days.day(Days.civil(from).year, Days.civil(from).month, 1), i))
    return Days.earliest(to, Days.lastOfMonth(year, month))
  }
  const said = (day: Day) => `${Days.monthYear(day)}: ${readings(day).map((r) => `${r.name} ${whole(r.owed)}`).join(", ") || "not known"}`
  // Its words go above every line there, which all come down to the right.
  const nearEnd = payoffDay !== undefined && x(payoffDay) > inner - 60, wordsAt = payoffDay === undefined ? 0 : y(owedBy(regularOnly, payoffDay) ?? 0) - (nearEnd ? 36 : 26)
  return (
    <>
      <ul className="legend">
        {statements.length > 0 && <Key name="Statements" stroke="var(--ink)" />}
        <Key name={regularOnly.length > 0 ? "With extra payments" : "As planned"} stroke="var(--acc)" />
        {regularOnly.length > 0 && <Key name="Regular payments only" stroke="var(--mute)" dashed />}
      </ul>
      <div className="chart" ref={box}>
        {width > 0 && (
          <>
            <input
              type="range" className="unseen" aria-label="What's owed in a month" min={0} max={step(to)} step={1} value={step(at ?? today)} aria-valuetext={said(at ?? today)}
              onFocus={() => setAt((d) => d ?? today)} onBlur={() => setAt(undefined)} onChange={(e) => setAt(monthAt(Number(e.target.value)))}
            />
            <svg
              width={width} height={height} role="img" aria-label={`Mortgage balance over time${payoffDay === undefined ? "" : `. Paid off ${Days.monthYear(payoffDay)}`}`}
              onPointerMove={(e) => {
                const along = (e.clientX - e.currentTarget.getBoundingClientRect().left) / inner
                setAt(monthAt(step(Days.addDays(from, Math.round(Math.max(0, Math.min(1, along)) * (to - from))))))
              }}
              onPointerLeave={() => setAt(undefined)}
            >
              <defs><linearGradient id="owed" x1="0" x2="0" y1="0" y2="1"><stop offset="0" stopColor="var(--acc)" stopOpacity="0.16" /><stop offset="1" stopColor="var(--acc)" stopOpacity="0" /></linearGradient></defs>
              {scale.lines.map((c) => (
                <g key={c}><line x2={inner} y1={y(c)} y2={y(c)} stroke="var(--line)" strokeWidth="0.5" /><text x={inner + 8} y={y(c) + 3} className="axis">{Money.compactMoney(Money.cents(Math.round(c)))}</text></g>
              ))}
              {yearsIn(from, to, inner).filter((d) => x(d) < inner - 12).map((d) => <text key={d} x={x(d)} y={height - 4} className="axis" textAnchor="middle">{Days.civil(d).year}</text>)}
              <path d={`${path(planned)}V${foot}H${x(start)}Z`} fill="url(#owed)" />
              <line x1={x(today)} x2={x(today)} y1={top} y2={foot} stroke="var(--faint)" strokeOpacity="0.7" />
              <text x={Math.max(14, x(today))} y={top - 8} textAnchor="middle" className="axis">Today</text>
              {regularOnly.length > 0 && <path d={path(regularOnly)} className="line" stroke="var(--mute)" strokeDasharray="3 3" style={{ strokeWidth: 1.5 }} />}
              <path d={path(statements)} className="line" stroke="var(--ink)" />
              <path d={path(planned)} className="line" stroke="var(--acc)" />
              {payoffDay !== undefined && (
                <>
                  {at === undefined && (
                    <>
                      <line x1={x(payoffDay)} x2={x(payoffDay)} y1={wordsAt + 5} y2={y(0)} stroke="var(--faint)" strokeOpacity="0.7" />
                      <text x={x(payoffDay) + (nearEnd ? 4 : 0)} y={wordsAt} textAnchor={nearEnd ? "end" : "middle"} className="low-label">Paid off {Days.monthYear(payoffDay)}</text>
                    </>
                  )}
                  <circle cx={x(payoffDay)} cy={y(0)} r="4" fill="var(--acc)" stroke="var(--bg)" strokeWidth="2" />
                </>
              )}
              {at !== undefined && (
                <>
                  <line x1={x(at)} x2={x(at)} y1={top} y2={foot} stroke="var(--ink)" strokeOpacity="0.25" />
                  {readings(at).map((r, i) => <circle key={r.name} cx={x(at)} cy={y(r.owed)} r="4" fill={isBefore ? "var(--ink)" : i === 0 ? "var(--acc)" : "var(--mute)"} stroke="var(--bg)" strokeWidth="2" />)}
                </>
              )}
            </svg>
            {at !== undefined && (
              <div className="chart-tooltip" style={{ left: Math.max(0, Math.min(x(at) - 105, width - 210)) }}>
                <span className="hint">{Days.monthYear(at)}</span>
                {readings(at).map((r) => <span key={r.name} className="item"><span>{r.name}</span><span>{whole(r.owed)}</span></span>)}
              </div>
            )}
          </>
        )}
      </div>
    </>
  )
}
