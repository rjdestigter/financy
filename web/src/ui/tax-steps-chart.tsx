import { type PointerEvent, useEffect, useRef, useState } from "react"
import { Button } from "react-aria-components"
import { inCents, wholeDollars } from "../application/pay/figures.ts"
import type { PayStory } from "../application/pay/story.ts"
import { stepsReadOut, stepWords, yearsTaxWith } from "../application/pay/what-if-words.ts"
import type { Effect, TaxStep } from "../contexts/payroll/index.ts"
import { shareColours } from "./pay-shares.ts"
import { marksOf, pinched, type Shown, zoomedTo } from "./tax-steps-zoom.ts"
import { useWidth } from "./use-width.ts"

/*
 * The year's taxable income as steps of what each dollar is taxed: the shaded area is the year's tax. What more RRSP takes off is
 * shaded as the tax it saves, and what a raise brings as the tax it pays.
 */

const height = 210, left = 42, right = 8, top = 22, bottom = 22, foot = height - bottom
/** Less than this is a click that slipped. */
const leastDrag = 12

const shortDollars = (d: number, isWide: boolean): string => (d === 0 ? "$0" : isWide ? `$${Number((d / 1000).toFixed(1))}k` : wholeDollars(d))

interface Drag {
  readonly from: number
  readonly to: number
}

export const TaxStepsChart = ({ effect, story }: { readonly story: PayStory; readonly effect: Effect }) => {
  const steps = [...story.steps, ...story.above], end = steps.at(-1)?.to ?? 0, { taxable } = story.it.working.withholding, now = taxable + effect.change, furthest = Math.max(taxable, now)
  const [box, width] = useWidth(), svg = useRef<SVGSVGElement>(null)
  // Another pay has other steps, so a zoom into the last ones ends with them.
  const [zoom, setZoom] = useState<{ readonly end: number; readonly shown: Shown | undefined }>({ end, shown: undefined })
  const [at, setAt] = useState<number>(), [drag, setDrag] = useState<Drag>()
  const fingers = useRef(new Map<number, number>()), pinch = useRef<{ readonly gap: number; readonly shown: Shown }>(undefined)
  const all: Shown = { from: 0, to: end }, zoomed = zoom.end === end ? zoom.shown : undefined, shown = zoomed ?? all, inner = Math.max(width - left - right, 1), span = shown.to - shown.from
  const show = (to: Shown | undefined) => setZoom({ end, shown: to })
  const x = (d: number) => left + ((d - shown.from) / span) * inner, highest = Math.ceil(Math.max(...steps.map((s) => s.rate)) * 10 + 0.2) / 10, y = (rate: number) => foot - (rate / highest) * (foot - top)
  const inside = (clientX: number) => Math.min(Math.max(clientX - (svg.current?.getBoundingClientRect().left ?? 0), left), left + inner), dollarsAt = (px: number) => shown.from + ((px - left) / inner) * span

  // Pinching on a trackpad comes as a wheel with Control held. React's own wheel events can't keep the page from zooming.
  const onWheel = (e: WheelEvent) => {
    if (!e.ctrlKey) return
    e.preventDefault()
    show(pinched(shown, (inside(e.clientX) - left) / inner, Math.exp(-e.deltaY / 100), end))
  }
  const wheel = useRef(onWheel)
  useEffect(() => {
    wheel.current = onWheel
  })
  const isThere = width > 0
  useEffect(() => {
    const element = svg.current, listen = (e: WheelEvent) => wheel.current(e)
    element?.addEventListener("wheel", listen, { passive: false })
    return () => element?.removeEventListener("wheel", listen)
  }, [isThere])

  const down = (e: PointerEvent<SVGSVGElement>) => {
    if (e.button !== 0) return
    e.currentTarget.setPointerCapture(e.pointerId)
    fingers.current.set(e.pointerId, inside(e.clientX))
    const [a, b] = [...fingers.current.values()]
    if (a !== undefined && b !== undefined) {
      pinch.current = { gap: Math.max(Math.abs(a - b), 1), shown }
      setDrag(undefined)
    } else setDrag({ from: inside(e.clientX), to: inside(e.clientX) })
  }
  const move = (e: PointerEvent<SVGSVGElement>) => {
    const px = inside(e.clientX)
    if (fingers.current.has(e.pointerId)) fingers.current.set(e.pointerId, px)
    const [a, b] = [...fingers.current.values()], from = pinch.current
    if (from && a !== undefined && b !== undefined) return show(pinched(from.shown, ((a + b) / 2 - left) / inner, Math.abs(a - b) / from.gap, end))
    if (drag) setDrag({ ...drag, to: px })
    const { left: edge } = e.currentTarget.getBoundingClientRect(), isOnPlot = e.clientX - edge >= left && e.clientX - edge <= left + inner
    setAt(isOnPlot ? dollarsAt(px) : undefined)
  }
  const up = (e: PointerEvent<SVGSVGElement>, isKept: boolean) => {
    fingers.current.delete(e.pointerId)
    pinch.current = undefined
    if (isKept && drag && Math.abs(drag.to - drag.from) > leastDrag) show(zoomedTo(dollarsAt(Math.min(drag.from, drag.to)), dollarsAt(Math.max(drag.from, drag.to)), end))
    setDrag(undefined)
  }

  const isDragging = drag !== undefined && Math.abs(drag.to - drag.from) > 4
  const pointedAt = at === undefined || isDragging || at > furthest ? undefined : steps.find((s) => at >= s.from && at < s.to)
  const area = (from: number, to: number): ReadonlyArray<{ readonly step: TaxStep; readonly from: number; readonly to: number }> =>
    steps.flatMap((step) => (Math.min(to, step.to) > Math.max(from, step.from) ? [{ step, from: Math.max(from, step.from), to: Math.min(to, step.to) }] : []))
  const fill = (from: number, to: number, colour: string, opacity: number) =>
    area(from, to).map((a) => <rect key={`${colour} ${a.from}`} x={x(a.from)} width={x(a.to) - x(a.from)} y={y(a.step.rate)} height={foot - y(a.step.rate)} fill={colour} opacity={opacity} />)
  const tax = shareColours.incomeTax, average = now > 0 ? yearsTaxWith(story, effect) / now : 0, last = steps.find((s) => now > s.from && now <= s.to), first = steps[0], marks = marksOf(shown), isRound = marks.length > 1 && marks[1]! - marks[0]! >= 1000
  const seen = steps.filter((s) => s.from < furthest), plot = left + inner, hasRoomAfter = x(furthest) + 96 < plot
  return (
    <div className="tax-steps">
      <p className="hint" aria-hidden="true">{pointedAt ? stepWords(pointedAt, furthest) : stepsReadOut(story, effect)}</p>
      <div className="chart" ref={box}>
        <ul className="unseen" aria-label="Tax on each dollar of your year">{seen.map((s) => <li key={s.from}>{stepWords(s, furthest)}</li>)}</ul>
        {isThere && (
          <svg
            ref={svg} width={width} height={height} aria-hidden="true" onPointerDown={down} onPointerMove={move} onPointerUp={(e) => up(e, true)} onPointerCancel={(e) => up(e, false)} onPointerLeave={() => setAt(undefined)}
            onDoubleClick={() => show(undefined)}
          >
            <defs><clipPath id="tax-steps-plot"><rect x={left} y={0} width={inner} height={foot} /></clipPath></defs>
            {Array.from({ length: Math.round(highest * 10) + 1 }, (_, i) => i / 10).map((rate) => (
              <g key={rate}><line x1={left} x2={plot} y1={y(rate)} y2={y(rate)} stroke="var(--line)" /><text x={left - 6} y={y(rate) + 3} className="axis" textAnchor="end">{rate === 0 ? "0" : inCents(rate)}</text></g>
            ))}
            <text x={0} y={10} className="axis">a dollar</text>
            {marks.map((d) => (
              <g key={d}>
                <line x1={x(d)} x2={x(d)} y1={foot} y2={foot + 4} stroke="var(--faint)" />
                <text x={x(d)} y={height - 5} className="axis" textAnchor={x(d) > plot - 24 ? "end" : x(d) < left + 24 && d > 0 ? "start" : "middle"}>{shortDollars(d, isRound)}</text>
              </g>
            ))}
            <g clipPath="url(#tax-steps-plot)">
              {fill(0, Math.min(taxable, now), tax, 0.18)}
              {effect.change < 0 && fill(now, taxable, shareColours.net, 0.5)}
              {effect.change > 0 && fill(taxable, now, "var(--warn)", 0.4)}
              {pointedAt && fill(pointedAt.from, Math.min(pointedAt.to, furthest), tax, 0.25)}
              <path fill="none" stroke={tax} strokeWidth="2" strokeLinejoin="round" d={`M${x(0)},${foot}${seen.map((s) => `L${x(s.from)},${y(s.rate)}H${x(Math.min(s.to, furthest))}`).join("")}`} />
              {now > 0 && <line x1={x(0)} x2={x(now)} y1={y(average)} y2={y(average)} stroke="var(--mute)" strokeWidth="1.5" strokeDasharray="6 4" />}
              {last && <line x1={x(now)} x2={x(now)} y1={y(last.rate)} y2={foot} stroke="var(--ink)" strokeWidth="1.5" />}
              {isDragging && <rect x={Math.min(drag.from, drag.to)} width={Math.abs(drag.to - drag.from)} y={top} height={foot - top} fill={tax} fillOpacity="0.12" stroke={tax} strokeDasharray="3 3" />}
            </g>
            <line x1={left} x2={plot} y1={foot} y2={foot} stroke="var(--faint)" />
            {first?.rate === 0 && Math.min(x(first.to), plot) - Math.max(x(0), left) > 84 && (
              <text x={(Math.min(x(first.to), plot) + Math.max(x(0), left)) / 2} y={foot - 9} className="low-label" textAnchor="middle">No income tax</text>
            )}
            {now > shown.from && (
              <text className="axis on-pace" {...(hasRoomAfter ? { x: Math.max(x(furthest), left) + 6, y: y(average) + 3 } : { x: Math.max(x(0), left) + 4, y: y(average) + 12 })}>average {inCents(average)}</text>
            )}
            {last && now > shown.from && now <= shown.to && <text x={x(now) - 4} y={y(last.rate) - 5} className="axis on-pace" textAnchor={x(now) < left + 90 ? "start" : "end"}>last dollar {inCents(last.rate)}</text>}
          </svg>
        )}
      </div>
      <div className="under-chart"><span className="hint">Drag across the steps, or pinch, to zoom in</span>{zoomed && <Button className="link" onPress={() => show(undefined)}>Zoom out</Button>}</div>
    </div>
  )
}
