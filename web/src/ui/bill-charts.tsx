import { useState } from "react"
import { type BarLabel, barLabels, meterPrices, meterTotal, usedShort } from "../application/bills/history.ts"
import type { BillParts, MeterHistory } from "../contexts/billing/index.ts"
import { type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { scaleOf } from "./chart-scale.ts"
import { useWidth } from "./use-width.ts"

/* What each bill paid for, and how much was used. The table under them says the same in numbers. */

const corner = 3, gap = 2, labelled = 26
const parts = [
  { id: "use", name: "Use", colour: "light-dark(#2f6fd0, #6aa3f0)" }, { id: "fees", name: "Delivery & fees", colour: "light-dark(#9aa3af, #6b7280)" }, { id: "tax", name: "Tax", colour: "light-dark(#c9b48a, #8a7652)" }
] as const
const unitColours: Readonly<Record<string, string>> = { kwh: "light-dark(#b07d12, #e2b54e)", gj: "light-dark(#2f6fd0, #6aa3f0)" }
const colourOf = (unit: string): string => unitColours[unit.toLowerCase()] ?? "light-dark(#2f8c9e, #62c3d6)"

/** A bar between two heights, rounded at its far end when nothing goes on from there. */
export const barPath = (x: number, thick: number, near: number, far: number, isLast: boolean): string => {
  const up = far < near ? 1 : -1, round = isLast ? Math.min(corner, Math.abs(near - far), thick / 2) : 0
  return `M${x},${near}V${far + up * round}Q${x},${far} ${x + round},${far}H${x + thick - round}Q${x + thick},${far} ${x + thick},${far + up * round}V${near}Z`
}

const Labels = ({ at, labels, top }: { readonly labels: ReadonlyArray<BarLabel>; readonly at: (i: number) => number; readonly top: number }) => labels.map((l, i) => (
  <text key={i} x={at(i)} y={top + 12} className="axis" textAnchor="middle" aria-hidden="true">{l.month}{l.year !== undefined && <tspan x={at(i)} dy="11">{l.year}</tspan>}</text>
))

const placesIn = (width: number, count: number) => {
  const slot = Math.max(width, 1) / Math.max(count, 1), thick = Math.min(slot * 0.62, 44)
  return { slot, thick, left: (i: number) => slot * i + (slot - thick) / 2, middle: (i: number) => slot * (i + 0.5), nearest: (x: number) => Math.max(0, Math.min(count - 1, Math.floor(x / slot))) }
}

export const BillMixChart = ({ bills }: { readonly bills: ReadonlyArray<BillParts> }) => {
  const [box, width] = useWidth(), [over, setOver] = useState<number>(), height = 220, top = 8, right = 48, foot = height - labelled
  const stacks = bills.map((b) => parts.reduce<{ readonly up: Cents; readonly down: Cents; readonly bars: ReadonlyArray<{ readonly part: (typeof parts)[number]; readonly from: Cents; readonly to: Cents }> }>((so, part) => {
    const amount = b[part.id], from = amount < 0 ? so.down : so.up, to = Money.add(from, amount)
    return amount === 0 ? so : { ...(amount < 0 ? { up: so.up, down: to } : { up: to, down: so.down }), bars: [...so.bars, { part, from, to }] }
  }, { up: Money.zero, down: Money.zero, bars: [] }))
  const scale = scaleOf([0, ...stacks.flatMap((s) => [s.up, s.down])], 4, 1000), y = (c: number) => top + (1 - (c - scale.from) / (scale.to - scale.from)) * (foot - top)
  const inner = Math.max(width - right, 1), { left, middle, nearest, slot, thick } = placesIn(inner, bills.length), seen = over === undefined ? undefined : bills[over]
  return (
    <>
      <ul className="legend">{parts.map((p) => <li key={p.id}><i className="swatch" style={{ background: p.colour }} />{p.name}</li>)}</ul>
      <div className="chart" ref={box}>
        {width > 0 && (
          <svg width={width} height={height} role="group" aria-label="What each bill paid for" onPointerMove={(e) => setOver(nearest(e.clientX - e.currentTarget.getBoundingClientRect().left))} onPointerLeave={() => setOver(undefined)}>
            {scale.lines.map((c) => <g key={c} aria-hidden="true"><line x2={inner} y1={y(c)} y2={y(c)} stroke="var(--line)" strokeWidth={c === 0 ? 1 : 0.5} /><text x={inner + 8} y={y(c) + 3} className="axis">{Money.compactMoney(Money.cents(Math.round(c)))}</text></g>)}
            {over !== undefined && <rect x={slot * over} y={top} width={slot} height={foot - top} fill="var(--ink)" opacity="0.05" />}
            {stacks.map(({ bars, down, up }, i) => bars.map(({ from, part, to }) => {
              const isLast = to === up || to === down, near = y(from), far = y(to), space = isLast ? 0 : Math.min(gap, Math.abs(near - far) / 2)
              return <path key={`${bills[i]!.bill.id}${part.id}`} role="img" aria-label={`${Days.mediumDate(bills[i]!.bill.date)} bill, ${part.name}, ${Money.formatMoney(bills[i]![part.id])}`} d={barPath(left(i), thick, near, far + (far < near ? space : -space), isLast)} fill={part.colour} />
            }))}
            <Labels labels={barLabels(bills.map((b) => b.bill.date), slot)} at={middle} top={foot} />
          </svg>
        )}
        {seen && over !== undefined && (
          <div className="chart-tooltip" style={{ left: Math.max(0, Math.min(middle(over) - 105, width - 210)) }}>
            <span className="hint">{Days.mediumDate(seen.bill.date)}</span>
            {parts.map((p) => <span key={p.id} className="item"><span>{p.name}</span><span>{Money.formatMoney(seen[p.id])}</span></span>)}
            <span className="item total"><span>Total</span><span>{Money.formatMoney(seen.total)}</span></span>
          </div>
        )}
      </div>
    </>
  )
}

export const UsageChart = ({ use }: { readonly use: MeterHistory }) => {
  const [box, width] = useWidth(), { meter, points } = use, height = 168, top = 16, foot = height - labelled, most = Math.max(...points.map((p) => p.used), 0.001)
  const { left, middle, slot, thick } = placesIn(width, points.length), days: ReadonlyArray<Day> = points.map((p) => p.bill.date), y = (used: number) => foot - (Math.max(used, 0) / most) * (foot - top)
  const isRoomy = points.every((p) => usedShort(p.used).length * 6 <= slot)
  return (
    <figure className="usage">
      <figcaption><strong>{meter.name}</strong><span>{meterTotal(use)}</span><span className="prices">{meterPrices(use)}</span></figcaption>
      <div className="chart" ref={box}>
        {width > 0 && (
          <svg width={width} height={height} role="group" aria-label={`${meter.name} used, bill by bill`}>
            <line x2={width} y1={foot} y2={foot} stroke="var(--line)" />
            {points.map((p, i) => (
              <g key={p.bill.id} role="img" aria-label={`${Days.mediumDate(p.bill.date)} bill, ${usedShort(p.used)} ${meter.unit}`}>
                <title>{`${Days.mediumDate(p.bill.date)}: ${usedShort(p.used)} ${meter.unit}`}</title>
                <rect x={slot * i} y={0} width={slot} height={foot} fill="transparent" />
                {p.used > 0 && <path d={barPath(left(i), thick, foot, y(p.used), true)} fill={colourOf(meter.unit)} />}
                {/* Without room for all of them, the highest alone. */}
                {(isRoomy || p.used === most) && <text x={middle(i)} y={y(p.used) - 4} className="axis" textAnchor="middle">{usedShort(p.used)}</text>}
              </g>
            ))}
            <Labels labels={barLabels(days, slot)} at={middle} top={foot} />
          </svg>
        )}
      </div>
    </figure>
  )
}
