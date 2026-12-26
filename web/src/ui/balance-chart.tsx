import { type MouseEvent, useMemo, useState } from "react"
import { ToggleButton, ToggleButtonGroup } from "react-aria-components"
import { type BalanceLine, type BalancePoint, balanceLine } from "../application/overview.ts"
import type { Household } from "../contexts/household/index.ts"
import type { Account } from "../contexts/ledger/index.ts"
import { type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { MoneyText } from "./money.tsx"
import { useWidth } from "./use-width.ts"

const ranges = [{ days: 90, name: "3 months" }, { days: 182, name: "6 months" }, { days: 365, name: "1 year" }] as const

const height = 240, top = 18, bottom = 20, right = 48
const whole = (c: Cents) => Money.formatMoney(c, { decimals: false })

/** Rounds the range out to friendly steps, so the gridlines land on round numbers. */
const scaleOf = (values: ReadonlyArray<number>) => {
  const low = Math.min(...values), high = Math.max(...values)
  const raw = Math.max(high - low, 10_000) / 4
  const size = 10 ** Math.floor(Math.log10(raw))
  const step = [1, 2, 2.5, 5, 10].map((n) => n * size).find((n) => n >= raw) ?? raw
  const from = Math.floor(low / step) * step, to = Math.max(Math.ceil((high > 0 ? high * 1.04 : high) / step) * step, from + step)
  return { from, to, lines: Array.from({ length: Math.round((to - from) / step) + 1 }, (_, i) => from + i * step) }
}

/** A balance holds until it changes. */
const steps = (points: ReadonlyArray<BalancePoint>, x: (d: Day) => number, y: (c: number) => number): string =>
  points.map(({ balance, day }, i) => (i === 0 ? `M${x(day)},${y(balance)}` : `H${x(day)}V${y(balance)}`)).join("")

const firstsOfMonths = (from: Day, to: Day): ReadonlyArray<Day> => {
  const { month, year } = Days.civil(from)
  return Array.from({ length: 14 }, (_, i) => Days.addMonths(Days.day(year, month, 1), i)).filter((d) => d >= from && d <= to)
}

const Tooltip = ({ at, isPast, items, width, x }: {
  readonly at: BalancePoint; readonly isPast: boolean; readonly items: ReturnType<BalanceLine["itemsOn"]>; readonly x: number; readonly width: number
}) => (
  <div className="chart-tooltip" style={{ left: Math.max(0, Math.min(x - 105, width - 210)) }}>
    <span className="hint">{Days.mediumDate(at.day)}{isPast && " · from statement"}</span>
    <span className="balance"><MoneyText cents={at.balance} /></span>
    {items.slice(0, 3).map((i, n) => <span key={n} className="item"><span>{i.name}</span><MoneyText cents={i.amount} sign /></span>)}
    {items.length > 3 && <span className="hint">and {items.length - 3} more</span>}
  </div>
)

const Chart = ({ alert, days, line, onOpenDay, today, width }: {
  readonly onOpenDay: (day: Day) => void
  readonly line: BalanceLine; readonly alert: Cents | undefined; readonly today: Day; readonly days: number; readonly width: number
}) => {
  const [over, setOver] = useState<Day>()
  const { ahead, low, past } = line
  const from = past[0]?.day ?? today, to = Days.addDays(today, days)
  const scale = scaleOf([...[...past, ...ahead].map((p) => p.balance), alert ?? 0, 0])
  const inner = width - right
  const x = (d: Day) => ((d - from) / (to - from)) * inner
  const y = (c: number) => top + (1 - (c - scale.from) / (scale.to - scale.from)) * (height - top - bottom)
  const points = [...past.slice(0, -1), ...ahead]
  // The balance holds until the next one, so the pointer is on the last change before it.
  const at = over === undefined ? undefined : points.findLast((p) => p.day <= over) ?? points[0]
  const dayAt = (e: MouseEvent<SVGSVGElement>): Day => {
    const along = (e.clientX - e.currentTarget.getBoundingClientRect().left) / inner
    return Days.addDays(from, Math.round(Math.max(0, Math.min(1, along)) * (to - from)))
  }
  const reading = (day: Day): string => {
    const balance = points.findLast((p) => p.day <= day)?.balance
    const items = day < today ? [] : line.itemsOn(day).map((i) => `${i.name} ${Money.formatMoney(i.amount, { sign: true })}`)
    return [`${Days.mediumDate(day)}: ${balance === undefined ? "" : Money.formatMoney(balance)}`, ...items].join(", ")
  }
  const line_ = steps(ahead, x, y)
  // Near the right edge the label sits to the left of the point, clear of the month names.
  const nearEnd = low !== undefined && low.day - today > days * 0.85
  return (
    <div className="chart">
      {/* Reads the chart a day at a time with the arrow keys, and to a screen reader. Enter opens the day. */}
      <input
        type="range" className="unseen" aria-label="Balance on a day" min={from} max={to} step={1} value={over ?? today}
        aria-valuetext={reading(over ?? today)}
        onKeyDown={(e) => { if (e.key === "Enter") onOpenDay(over ?? today) }}
        onFocus={() => setOver((d) => d ?? today)} onBlur={() => setOver(undefined)} onChange={(e) => setOver(Days.addDays(from, Number(e.target.value) - from))}
      />
      <svg
        width={width} height={height} role="img"
        aria-label={low ? `Balance chart. Lowest ${whole(low.balance)} on ${Days.mediumDate(low.day)}` : "Balance chart"}
        onPointerMove={(e) => setOver(dayAt(e))} onPointerLeave={() => setOver(undefined)} onClick={(e) => onOpenDay(dayAt(e))}
      >
        <defs>
          <linearGradient id="ahead" x1="0" x2="0" y1="0" y2="1">
            <stop offset="0" stopColor="var(--acc)" stopOpacity="0.16" /><stop offset="1" stopColor="var(--acc)" stopOpacity="0" />
          </linearGradient>
        </defs>
        {scale.lines.map((c) => (
          <g key={c}>
            <line x2={inner} y1={y(c)} y2={y(c)} stroke={c === 0 && scale.from < 0 ? "var(--mute)" : "var(--line)"} strokeWidth={c === 0 && scale.from < 0 ? 1 : 0.5} />
            <text x={inner + 8} y={y(c) + 3} className="axis">{Money.compactMoney(Money.cents(Math.round(c)))}</text>
          </g>
        ))}
        {firstsOfMonths(from, to).filter((d) => x(d) < inner - 20).map((d) => (
          <text key={d} x={x(d)} y={height - 4} className="axis">{Days.monthNames[Days.civil(d).month - 1]}</text>
        ))}
        <path d={`${line_}V${y(scale.from)}H${x(today)}Z`} fill="url(#ahead)" />
        {alert !== undefined && (
          <>
            <line x2={inner} y1={y(alert)} y2={y(alert)} stroke="var(--warn)" strokeOpacity="0.8" strokeDasharray="3 3" />
            <text x={0} y={y(alert) - 4} className="axis warn">Alert {whole(alert)}</text>
          </>
        )}
        <line x1={x(today)} x2={x(today)} y1={top} y2={height - bottom} stroke="var(--faint)" strokeOpacity="0.7" />
        <text x={Math.max(14, x(today))} y={top - 6} textAnchor="middle" className="axis">Today</text>
        <path d={steps(past, x, y)} className="line" stroke="var(--ink)" />
        <path d={line_} className="line" stroke="var(--acc)" />
        {low && !at && (
          <>
            <circle cx={x(low.day)} cy={y(low.balance)} r="4" fill={low.isBelowAlert ? "var(--warn)" : "var(--acc)"} />
            <text
              x={nearEnd ? x(low.day) - 10 : Math.max(28, x(low.day))} y={nearEnd ? y(low.balance) + 4 : Math.min(y(low.balance) + 18, height - bottom - 3)}
              textAnchor={nearEnd ? "end" : "middle"} className="low-label"
            >Low {whole(low.balance)}</text>
          </>
        )}
        {at && over !== undefined && (
          <>
            <line x1={x(over)} x2={x(over)} y1={top} y2={height - bottom} stroke="var(--ink)" strokeOpacity="0.25" />
            <circle cx={x(over)} cy={y(at.balance)} r="4" fill={over < today ? "var(--ink)" : "var(--acc)"} />
          </>
        )}
      </svg>
      {at && over !== undefined && (
        <Tooltip at={{ ...at, day: over }} isPast={over < today} items={over < today ? [] : line.itemsOn(over)} x={x(over)} width={width} />
      )}
    </div>
  )
}

export const BalanceChart = ({ account, household, onOpenDay, today }: {
  readonly onOpenDay: (day: Day) => void
  readonly household: Household; readonly account: Account; readonly today: Day
}) => {
  const [days, setDays] = useState<number>(ranges[0].days)
  const [box, width] = useWidth()
  const line = useMemo(() => balanceLine(household, account, today, days), [household, account, today, days])
  return (
    <section aria-labelledby="balance">
      <div className="section-title">
        <div>
          <h2 id="balance">{account.name} balance</h2>
          <p className="subtitle">From your statements up to today, then projected</p>
        </div>
        <ToggleButtonGroup
          aria-label="Range" className="segments" selectionMode="single" disallowEmptySelection selectedKeys={[String(days)]}
          onSelectionChange={(keys) => setDays(Number([...keys][0]))}
        >
          {ranges.map((r) => <ToggleButton key={r.days} id={String(r.days)}>{r.name}</ToggleButton>)}
        </ToggleButtonGroup>
      </div>
      <div ref={box} className="chart-box">
        {width > 0 && line.ahead.length > 0 && <Chart line={line} alert={account.lowBalanceAlert} today={today} days={days} width={width} onOpenDay={onOpenDay} />}
      </div>
    </section>
  )
}
