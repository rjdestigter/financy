import { type CSSProperties, useEffect, useId, useState } from "react"
import type { PlanTransfer } from "../application/retirement/transfers.ts"
import { exactAge, playedAccounts, type River } from "../contexts/forecast/index.ts"
import { findAccount } from "../contexts/ledger/index.ts"
import type { Day } from "../shared-kernel/index.ts"
import { Money } from "../shared-kernel/index.ts"
import { agesUnder, bandColour, type OfPlan, Swatch } from "./plan-parts.tsx"
import { useWidth } from "./use-width.ts"

/* The accounts as one river over the years, drawn as far as the plan has been played. */

const height = 250, headroom = 30, foot = 18, mostPins = 12

/** How far it's drawn, as a share of the way. New years run in from the left, and an earlier question takes it back at once. */
const usePlayedTo = (target: number) => {
  const [drawn, setDrawn] = useState({ to: 0, seconds: 0 })
  useEffect(() => {
    // Once what was there is on screen, so there's somewhere to run from.
    const frame = requestAnimationFrame(() => setDrawn(({ to }) => ({ to: target, seconds: target - to > 0.002 ? Math.min(1.8, Math.max(0.35, (target - to) * 3.2)) : 0 })))
    return () => cancelAnimationFrame(frame)
  }, [target])
  return drawn
}

/** An area for each account, one on the other. */
const areas = ({ bands }: River, xs: ReadonlyArray<number>, y: (amount: number) => number): ReadonlyArray<string> => bands.reduce<{ readonly under: ReadonlyArray<number>; readonly paths: ReadonlyArray<string> }>(({ paths, under }, { amounts }) => {
  const over = amounts.map((a, i) => a + under[i]!), line = (all: ReadonlyArray<number>, order: ReadonlyArray<number>) => order.map((i) => `${xs[i]!.toFixed(1)},${y(all[i]!).toFixed(1)}`).join("L")
  const forward = xs.map((_, i) => i)
  return { under: over, paths: [...paths, `M${line(over, forward)}L${line(under, forward.toReversed())}Z`] }
}, { under: xs.map(() => 0), paths: [] }).paths

/** The stretches the everyday account is below zero in, from one month to the one after the last. */
const shortStretches = ({ isShort }: River): ReadonlyArray<readonly [from: number, to: number]> => isShort.flatMap((is, i) => {
  if (!is || isShort[i - 1]) return []
  const end = isShort.indexOf(false, i)
  return [[i, end < 0 ? isShort.length - 1 : end] as const]
})

export const PlanRiver = ({ foreseen, household, highest, onPick, picked, plan, playedTo, river, transfers }: Pick<OfPlan, "household" | "plan"> & {
  readonly river: River
  /** The years that would follow an answer that's looked at. */
  readonly foreseen: River | undefined
  /** The most any of the answers would come to, so looking at one doesn't change the scale. */
  readonly highest: number
  /** The open question's day. Undefined once the plan plays through. */
  readonly playedTo: Day | undefined
  readonly transfers: ReadonlyArray<PlanTransfer>
  readonly picked: number
  readonly onPick: (age: number) => void
}) => {
  const [box, width] = useWidth(), [at, setAt] = useState<number>(), id = useId()
  const accounts = playedAccounts(plan, household.ledger.accounts), { ages, totals } = river, first = ages[0]!, last = ages.at(-1)!, inner = height - foot
  const x = (age: number) => ((Math.min(Math.max(age, first), last) - first) / (last - first)) * width
  const target = playedTo === undefined ? 1 : (Math.min(exactAge(plan, playedTo), last) - first) / (last - first), drawn = usePlayedTo(target), edge = target * width
  const played = Math.max(...totals.filter((_, i) => x(ages[i]!) <= edge + 1)), top = Math.max(played, highest, 1) * 1.12
  const xs = ages.map(x), y = (amount: number) => inner - (amount / top) * (inner - headroom)
  const now = Math.floor(first), lastPlayed = Math.floor(first + target * (last - first) - (target === 1 ? 0.01 : 0)), nearest = (age: number) => ages.reduce((so, a, i) => (Math.abs(a - age) < Math.abs(ages[so]! - age) ? i : so), 0)
  const said = (age: number) => `Age ${Math.floor(age)} · ${Money.compactMoney(Money.cents(totals[nearest(age)]!))}`
  const pins = transfers.filter((t) => (t.item.sizing === "asNeeded" || t.item.schedule.recurrence.kind === "once") && x(exactAge(plan, t.starts)) <= edge + 1).slice(0, mostPins)
  const everyday = accounts[0]?.id, called = (account: PlanTransfer["other"]) => findAccount(household.ledger, account)?.name ?? "an account"
  const ageUnder = (e: { readonly clientX: number; readonly currentTarget: Element }) => first + ((e.clientX - e.currentTarget.getBoundingClientRect().left) / width) * (last - first)
  const run: CSSProperties = { width: drawn.to * width, transitionDuration: `${drawn.seconds}s` }
  return (
    <>
      <ul className="legend play">{accounts.map((a, i) => <li key={a.id}><Swatch at={i} />{a.name}</li>)}</ul>
      <div className="chart river" ref={box}>
        {width > 0 && (
          <>
            <input
              type="range" className="unseen" aria-label="An age on the river, to see beside it" min={now} max={Math.max(lastPlayed, now)} value={Math.min(picked, Math.max(lastPlayed, now))} aria-valuetext={said(picked)}
              onChange={(e) => onPick(Number(e.target.value))}
            />
            <svg
              width={width} height={height} role="img" aria-label={`Your accounts by age, in today's dollars. ${said(first)}, ${said(first + target * (last - first))}`}
              onPointerMove={(e) => setAt(ageUnder(e))} onPointerLeave={() => setAt(undefined)} onClick={(e) => { const age = ageUnder(e); if (x(age) <= edge) onPick(Math.floor(age)) }}
            >
              <defs>
                <clipPath id={`${id}-played`}><rect className="run" height={inner} style={run} /></clipPath>
                <clipPath id={`${id}-ahead`}><rect x={edge} width={Math.max(0, width - edge)} height={inner} /></clipPath>
              </defs>
              <rect width={width} height={inner} rx="8" fill="var(--side)" />
              {foreseen && <g clipPath={`url(#${id}-ahead)`} opacity="0.38">{areas(foreseen, foreseen.ages.map(x), y).map((d, i) => <path key={foreseen.bands[i]!.account} d={d} fill={bandColour(i)} />)}</g>}
              <g clipPath={`url(#${id}-played)`}>
                {areas(river, xs, y).map((d, i) => <path key={river.bands[i]!.account} d={d} fill={bandColour(i)} stroke="var(--side)" strokeWidth="0.75" />)}
                {shortStretches(river).map(([from, to]) => <rect key={from} x={xs[from]} width={Math.max(xs[to]! - xs[from]!, 2)} height={inner} fill="var(--warn)" opacity="0.22" />)}
              </g>
              {playedTo !== undefined && !foreseen && width - edge > 210 && <text x={(edge + width) / 2} y={inner / 2} textAnchor="middle" className="ahead">The years ahead depend on your answer</text>}
              {pins.map((t, i) => { const px = x(exactAge(plan, t.starts)); return <line key={t.item.id} x1={px} x2={px} y1={26 + (i % 4) * 20} y2={inner} stroke="var(--ink)" strokeOpacity="0.25" strokeDasharray="2 3" /> })}
              {playedTo !== undefined && <g className="run" style={{ transform: `translateX(${drawn.to * width}px)`, transitionDuration: `${drawn.seconds}s` }}><line y2={inner} stroke="var(--ink)" strokeWidth="2" /><circle cy={inner / 2} r="6" fill="var(--ink)" /></g>}
              {at !== undefined && x(at) <= edge && <line x1={x(at)} x2={x(at)} y2={inner} stroke="var(--ink)" strokeOpacity="0.6" />}
              <text x="2" y={height - 4} className="axis">now</text>
              {agesUnder(first, last, x).map((age) => <text key={age} x={Math.min(x(age), width - 8)} y={height - 4} textAnchor="middle" className="axis">{age}</text>)}
            </svg>
            {pins.map((t, i) => {
              const name = `${t.from === everyday ? "to" : "from"} ${called(t.other)}`, wide = Math.min(name.length * 6 + 26, width)
              return (
                <span key={t.item.id} className="pin" aria-hidden="true" style={{ left: Math.max(2, Math.min(x(exactAge(plan, t.starts)) - 4, width - wide)), top: 6 + (i % 4) * 20 }}>
                  <Swatch at={accounts.findIndex((a) => a.id === t.other)} />{name}
                </span>
              )
            })}
            {at !== undefined && x(at) <= edge && <span className="age-there" aria-hidden="true" style={{ left: Math.max(2, Math.min(x(at) + 6, width - 110)) }}>{said(at)}</span>}
          </>
        )}
      </div>
    </>
  )
}
