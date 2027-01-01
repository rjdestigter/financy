import { useState } from "react"
import { allMoney, mostYearsOfWorth, type PlanView } from "../application/retirement/plan-view.ts"
import { whole } from "../application/retirement/words.ts"
import type { Worth } from "../contexts/forecast/index.ts"
import { ageOn } from "../contexts/retirement/index.ts"
import { type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { scaleOf } from "./chart-scale.ts"
import { agesUnder, type OfView, Segments } from "./plan-parts.tsx"
import { useWidth } from "./use-width.ts"
import { useKept } from "./kept.ts"

/* All the money at every age, or what everything's worth over the next years. */

const height = 250, top = 24, bottom = 20, right = 48, tooltipWidth = 210
const inside = (x: number, width: number) => Math.max(0, Math.min(x - tooltipWidth / 2, width - tooltipWidth))
const line = (points: ReadonlyArray<readonly [x: number, y: number]>): string => points.map(([x, y], i) => `${i === 0 ? "M" : "L"}${x.toFixed(1)},${y.toFixed(1)}`).join("")

const Grid = ({ lines, inner, y }: { readonly lines: ReadonlyArray<number>; readonly inner: number; readonly y: (c: number) => number }) => (
  <>{lines.map((c) => <g key={c}><line x2={inner} y1={y(c)} y2={y(c)} stroke={c === 0 ? "var(--faint)" : "var(--line)"} strokeWidth="0.5" /><text x={inner + 8} y={y(c) + 3} className="axis">{Money.compactMoney(Money.cents(Math.round(c)))}</text></g>)}</>
)

/** The same plan with the worst returns and the best, as far as they're worked out, and before what's being tried. */
export interface Beside { readonly low: PlanView | undefined; readonly high: PlanView | undefined; readonly before: PlanView | undefined }

const WholePlan = ({ before, high, jobsEnd, low, onPick, picked, plan, view }: OfView & Beside & { readonly jobsEnd: Day | undefined; readonly picked: number; readonly onPick: (age: number) => void }) => {
  const [box, width] = useWidth(), [over, setOver] = useState<number>()
  const { runsOutAt, sale, years } = view, first = years[0]!.age, last = Math.max(years.at(-1)!.age, first + 1), at = (v: PlanView | undefined, age: number) => { const year = v?.years.find((y) => y.age === age); return year && allMoney(year) }
  const now = years.map(allMoney), was = before?.years.map(allMoney) ?? []
  // The band doesn't dig below what the lines show: a worse case that runs out is said in words above.
  const floor = Math.min(0, ...now, ...was), lows = years.map((y) => Math.max(at(low, y.age) ?? allMoney(y), floor)), highs = years.map((y) => Math.max(at(high, y.age) ?? allMoney(y), floor))
  const scale = scaleOf([floor, ...now, ...was, ...highs, 10_000_000]), inner = Math.max(width - right, 1), foot = height - bottom
  const x = (age: number) => ((age - first) / (last - first)) * inner, y = (c: number) => top + (1 - (c - scale.from) / (scale.to - scale.from)) * (foot - top)
  const stopAge = jobsEnd === undefined ? undefined : ageOn(plan.birth, jobsEnd)
  const marks = [
    ...(stopAge !== undefined && stopAge > first ? [{ age: stopAge, name: "Jobs end", isWarning: false }] : []), ...(sale ? [{ age: ageOn(plan.birth, sale.day), name: "Home sold", isWarning: false }] : []),
    ...(runsOutAt === undefined ? [] : [{ age: runsOutAt, name: "Runs out", isWarning: true }])
  ].toSorted((a, b) => a.age - b.age)
  const nearest = (clientX: number, box: Element) => Math.min(last, Math.max(first, Math.round(first + ((clientX - box.getBoundingClientRect().left) / inner) * (last - first))))
  const shown = years.find((year) => year.age === over), peak = years.reduce((most, year) => (allMoney(year) > allMoney(most) ? year : most))
  const said = [...new Set([stopAge, peak.age, years.at(-1)!.age])].flatMap((age) => years.filter((year) => year.age === age))
  return (
    <>
      <ul className="legend">
        <li><svg width="16" height="4" aria-hidden="true"><line x2="16" y1="2" y2="2" stroke="var(--acc)" strokeWidth="2.5" /></svg>With {view.scenario} returns</li>
        <li><svg width="16" height="10" aria-hidden="true"><rect width="16" height="10" rx="2" fill="var(--acc)" opacity="0.18" /></svg>From conservative to optimistic</li>
        {before && <li><svg width="16" height="4" aria-hidden="true"><line x2="16" y1="2" y2="2" stroke="var(--mute)" strokeWidth="1.5" strokeDasharray="5 4" /></svg>Before what you're trying</li>}
      </ul>
      <div className="chart" ref={box}>
        {width > 0 && (
          <>
            <input
              type="range" className="unseen" aria-label="All your money at an age" min={first} max={last} value={picked}
              aria-valuetext={`At ${picked}: ${whole(at(view, picked) ?? Money.zero)}`} onFocus={() => setOver(picked)} onBlur={() => setOver(undefined)}
              onChange={(e) => { onPick(Number(e.target.value)); setOver(Number(e.target.value)) }}
            />
            <svg
              width={width} height={height} role="img"
              aria-label={runsOutAt === undefined ? `All your money by age. ${whole(view.leftAtEnd)} left at ${plan.lifeExpectancy}` : `All your money by age. It runs out at ${runsOutAt}`}
              onPointerMove={(e) => setOver(nearest(e.clientX, e.currentTarget))} onPointerLeave={() => setOver(undefined)} onClick={(e) => onPick(nearest(e.clientX, e.currentTarget))}
            >
              <Grid lines={scale.lines} inner={inner} y={y} />
              {agesUnder(first, last, x).concat(first).map((age) => <text key={age} x={Math.max(x(age), 6)} y={height - 4} textAnchor="middle" className="axis">{age}</text>)}
              <path d={`${line(years.map((year, i) => [x(year.age), y(highs[i]!)]))}L${line(years.map((year, i) => [x(year.age), y(lows[i]!)] as const).toReversed()).slice(1)}Z`} fill="var(--acc)" opacity="0.13" />
              {marks.map((m, i) => {
                const isLeft = (marks[i + 1]?.age ?? 999) - m.age < 8 || x(m.age) > inner - 60
                return (
                  <g key={m.name}>
                    <line x1={x(m.age)} x2={x(m.age)} y1={top - 8} y2={foot} stroke={m.isWarning ? "var(--warn)" : "var(--faint)"} strokeDasharray="3 3" />
                    <text x={x(m.age) + (isLeft ? -4 : 4)} y={top - 12} textAnchor={isLeft ? "end" : "start"} className={m.isWarning ? "axis warn" : "axis"}>{m.name}</text>
                  </g>
                )
              })}
              {before && <path d={line(before.years.filter((year) => year.age >= first && year.age <= last).map((year) => [x(year.age), y(allMoney(year))]))} className="line" stroke="var(--mute)" strokeDasharray="5 4" style={{ strokeWidth: 1.5 }} />}
              <path d={line(years.map((year) => [x(year.age), y(allMoney(year))]))} className="line" stroke="var(--acc)" style={{ strokeWidth: 2.5 }} />
              {shown === undefined
                ? said.map((year) => (
                  <g key={year.age}>
                    <circle cx={x(year.age)} cy={y(allMoney(year))} r="4" fill="var(--acc)" stroke="var(--bg)" strokeWidth="2" />
                    <text x={x(year.age) - (x(year.age) > inner - 30 ? 6 : 0)} y={y(allMoney(year)) - 9} textAnchor={x(year.age) > inner - 30 ? "end" : x(year.age) < 24 ? "start" : "middle"} className="low-label">{Money.compactMoney(allMoney(year))}</text>
                  </g>
                ))
                : <><line x1={x(shown.age)} x2={x(shown.age)} y1={top} y2={foot} stroke="var(--ink)" strokeOpacity="0.25" /><circle cx={x(shown.age)} cy={y(allMoney(shown))} r="4.5" fill="var(--acc)" stroke="var(--bg)" strokeWidth="2" /></>}
            </svg>
            {shown && (
              <div className="chart-tooltip" style={{ left: inside(x(shown.age), width) }}>
                <span className="hint">At {shown.age} · {shown.year}</span>
                <strong>{whole(allMoney(shown))}</strong>
                {before && at(before, shown.age) !== undefined && <span className="hint">Before: {whole(at(before, shown.age)!)}</span>}
                {low && high && <span className="hint">{Money.compactMoney(at(low, shown.age) ?? Money.zero)} to {Money.compactMoney(at(high, shown.age) ?? Money.zero)} across returns</span>}
                <span className="hint">You spend {whole(shown.spending)} that year</span>
                {shown.savings > 0 && <span className="hint">{whole(shown.savings)} of it from savings</span>}
              </div>
            )}
          </>
        )}
      </div>
    </>
  )
}

const parts = [
  { of: "net", name: "Net worth", colour: "var(--acc)" }, { of: "cash", name: "Cash", colour: "var(--worth-cash)" }, { of: "invested", name: "Investments", colour: "var(--worth-invested)" },
  { of: "assets", name: "Home & assets", colour: "var(--worth-assets)" }, { of: "owed", name: "Owed", colour: "var(--worth-owed)" }
] as const satisfies ReadonlyArray<{ readonly of: keyof Worth; readonly name: string; readonly colour: string }>

const NextYears = ({ high, household, low, view, years }: OfView & Beside & { readonly years: number }) => {
  const [box, width] = useWidth(), [over, setOver] = useState<number>()
  const months = years * 12, points = view.worth.slice(0, months + 1), now = points[0]!, then = points.at(-1)!, hasAssets = household.ledger.accounts.some((a) => a.kind === "asset")
  const shown = parts.filter((p) => hasAssets || p.of !== "assets"), lows = low?.worth.slice(0, months + 1).map((w) => w.net), highs = high?.worth.slice(0, months + 1).map((w) => w.net)
  const hasBand = lows !== undefined && highs !== undefined && lows.at(-1) !== highs.at(-1)
  const scale = scaleOf([0, ...points.flatMap((w) => shown.map((p) => w[p.of])), ...(hasBand ? [...lows, ...highs] : [])]), inner = Math.max(width - right, 1), foot = height - bottom, last = Math.max(points.length - 1, 1)
  const x = (i: number) => (i / last) * inner, y = (c: number) => 8 + (1 - (c - scale.from) / (scale.to - scale.from)) * (foot - 8)
  const nearest = (clientX: number, box: Element) => Math.max(0, Math.min(last, Math.round(((clientX - box.getBoundingClientRect().left) / inner) * last))), at = over === undefined ? undefined : points[over]
  const said = (w: Worth) => `${Days.monthYear(w.day)}: ${shown.map((p) => `${p.name} ${whole(w[p.of])}`).join(", ")}`, every = years > 10 ? 2 : 1
  const januaries = points.flatMap((w, i) => { const { month, year } = Days.civil(w.day); return month === 1 && year % every === 0 && x(i) > 14 && x(i) < inner - 12 ? [{ i, year }] : [] })
  const figure = (name: string, amount: Cents, note: string, value = whole(amount)) => <div key={name}><dt className="label">{name}</dt><dd className={amount < 0 ? "figure warn" : "figure"}>{value}</dd><dd className="label">{note}</dd></div>
  return (
    <>
      <dl className="stats sum">
        {shown.map((p) => figure(p.name, then[p.of], p.of === "net" && hasBand ? `${Money.compactMoney(lows.at(-1)!)} to ${Money.compactMoney(highs.at(-1)!)}` : `Today ${whole(now[p.of])}`, p.of === "owed" && then.owed <= 0 ? "Debt-free" : undefined))}
      </dl>
      <ul className="legend">{shown.map((p) => <li key={p.of}><svg width="16" height="4" aria-hidden="true"><line x2="16" y1="2" y2="2" stroke={p.colour} strokeWidth={p.of === "net" ? 3 : 2} /></svg>{p.name}</li>)}</ul>
      <div className="chart" ref={box}>
        {width > 0 && (
          <>
            <input
              type="range" className="unseen" aria-label="Net worth in a month" min={0} max={last} value={over ?? 0} aria-valuetext={said(points[over ?? 0]!)}
              onFocus={() => setOver((i) => i ?? 0)} onBlur={() => setOver(undefined)} onChange={(e) => setOver(Number(e.target.value))}
            />
            <svg width={width} height={height} role="img" aria-label={`Net worth and its parts over ${years} years. ${said(then)}`} onPointerMove={(e) => setOver(nearest(e.clientX, e.currentTarget))} onPointerLeave={() => setOver(undefined)}>
              <Grid lines={scale.lines} inner={inner} y={y} />
              {januaries.map(({ i, year }) => <text key={year} x={x(i)} y={height - 4} textAnchor="middle" className="axis">{year}</text>)}
              {hasBand && <path d={`${line(highs.map((c, i) => [x(i), y(c)]))}L${line(lows.map((c, i) => [x(i), y(c)] as const).toReversed()).slice(1)}Z`} fill="var(--acc)" opacity="0.13" />}
              {shown.toReversed().map((p) => <path key={p.of} d={line(points.map((w, i) => [x(i), y(w[p.of])]))} className="line" stroke={p.colour} style={{ strokeWidth: p.of === "net" ? 2.5 : 1.75 }} />)}
              {at && over !== undefined && (
                <>
                  <line x1={x(over)} x2={x(over)} y1={8} y2={foot} stroke="var(--ink)" strokeOpacity="0.25" />
                  {shown.map((p) => <circle key={p.of} cx={x(over)} cy={y(at[p.of])} r="4" fill={p.colour} stroke="var(--bg)" strokeWidth="2" />)}
                </>
              )}
            </svg>
            {at && over !== undefined && (
              <div className="chart-tooltip" style={{ left: inside(x(over), width) }}>
                <span className="hint">{Days.monthYear(at.day)}</span>
                {shown.map((p) => <span key={p.of} className="item"><span className="name"><span className="swatch" style={{ background: p.colour }} />{p.name}</span><span>{whole(at[p.of])}</span></span>)}
              </div>
            )}
          </>
        )}
      </div>
    </>
  )
}

const ranges = [5, 10, mostYearsOfWorth]
export const AllYourMoney = (of: OfView & Beside & { readonly jobsEnd: Day | undefined; readonly picked: number; readonly onPick: (age: number) => void }) => {
  const { before, plan, today, view } = of, [range, setRange] = useKept("plan.range", "0"), now = ageOn(plan.birth, today), fits = ranges.filter((n) => now + n <= plan.lifeExpectancy)
  const years = fits.find((n) => String(n) === range)
  return (
    <section aria-labelledby="all-your-money">
      <div className="section-title">
        <div>
          <h2 id="all-your-money">{years === undefined ? "All your money" : `Net worth, the next ${years} years`}</h2>
          <p className="subtitle">
            {years === undefined
              ? `Every account together at each age, in today's dollars, with ${view.scenario} returns. The band runs from conservative to optimistic. Click an age to see it on the right.${before ? " The dashed line is before the change you're trying." : ""}`
              : "Month by month, in today's dollars: your accounts, your home and other assets, and what you owe. The band is net worth from conservative to optimistic."}
          </p>
        </div>
        <Segments label="How far ahead" value={years === undefined ? "0" : range} onPick={setRange} options={[...fits.map((n) => ({ id: String(n), name: `${n} years` })), { id: "0", name: "Whole plan" }]} />
      </div>
      {years === undefined ? <WholePlan {...of} /> : <NextYears {...of} years={years} />}
    </section>
  )
}

