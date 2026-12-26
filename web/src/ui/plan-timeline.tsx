import { type PointerEvent, useState } from "react"
import { Button } from "react-aria-components"
import { endAgeOf, movedTo, onDay, withTheHome } from "../application/retirement/trying.ts"
import { barAmount, barNote, barWhen, whole } from "../application/retirement/words.ts"
import { type BarEdge, exactAge, type PlanBar } from "../contexts/forecast/index.ts"
import { paidByJobs } from "../contexts/household/index.ts"
import { ageOn } from "../contexts/retirement/index.ts"
import { type Day, Days } from "../shared-kernel/index.ts"
import { Close, House } from "./icons.tsx"
import { DayInPlace } from "./in-place.tsx"
import { useOpenScheduled } from "./open-scheduled.ts"
import { agesUnder, type OfPlan, type OfView, tryOut } from "./plan-parts.tsx"
import { Stepper } from "./stepper.tsx"
import { useWidth } from "./use-width.ts"

/* Every income and expense as a bar over the ages. Its ends are dragged, or stepped in the editor under it. */

interface Drag { readonly bar: string; readonly edge: BarEdge; readonly age: number }

const BarEditor = ({ bar, household, lastAge, onClose, onOpen, plan, session, today }: OfPlan & { readonly bar: PlanBar; readonly lastAge: number; readonly onClose: () => void }) => {
  const openScheduled = useOpenScheduled(), { ends, from, hasNoEnd, name, of, starts, to } = bar, isSale = of.kind === "homeSale", note = barNote(bar)
  const item = of.kind === "item" ? household.scheduling.items.find((i) => i.id === of.item) : undefined, isJob = item !== undefined && paidByJobs(household).has(item.id), isExpense = item?.flow.kind === "expense"
  const isTied = item !== undefined && plan.homeSale?.stops.includes(item.id) === true, end = item?.schedule.end
  const move = (edge: BarEdge) => (age: number) => tryOut(session, movedTo(household, bar, edge, age, today))
  const set = (edge: BarEdge) => (day: Day): string | undefined => {
    if (!item) return undefined
    if (edge === "end" && day < item.schedule.start) return "It can't end before it starts."
    if (edge === "start" && end?.kind === "on" && day > end.day) return "It can't start after it ends."
    tryOut(session, onDay(household, item.id, edge, day, today))
    return undefined
  }
  return (
    <div className="bar-editor" role="group" aria-label={name}>
      <div className="panel-title">
        <h4>{name}</h4><span className="mute">{barAmount(bar)}</span>
        {item && <Button className="link" onPress={() => (isJob ? onOpen("pay") : openScheduled(item.id))}>{isJob ? "Open in Pay" : "Open in Scheduled"}</Button>}
        {of.kind === "mortgage" && <Button className="link" onPress={() => onOpen("mortgage")}>Open Mortgage</Button>}
        <Button className="close" aria-label="Close" onPress={onClose}><Close /></Button>
      </div>
      <div className="edges">
        {starts
          ? <Stepper label={isSale ? "At" : "Starts at"} value={Math.min(Math.max(ageOn(plan.birth, from), starts.least), starts.most)} least={starts.least} most={starts.most} onChange={move("start")} />
          : !isSale && <span className="mute">{from <= today ? "Already started" : `Starts ${Days.mediumDate(from)}`}</span>}
        {starts && item && <DayInPlace label="Starts on" value={item.schedule.start} onSave={set("start")} />}
        {ends
          ? <Stepper label="Ends at" value={Math.min(Math.max(to === undefined ? lastAge + 1 : endAgeOf(plan, to), ends.least), ends.most)} least={ends.least} most={ends.most} say={(age) => (age > lastAge ? "No end" : String(age))} onChange={move("end")} />
          : to !== undefined && !isSale && <span className="mute">Ends {Days.mediumDate(to)}</span>}
        {ends && item && end?.kind === "on" && <DayInPlace label="Last day" value={end.day} onSave={set("end")} />}
      </div>
      {isExpense && item && (
        <div className="end-choices">
          {isTied && <span className="mute">Ends when the home is sold, unless its own end date comes first.</span>}
          {isTied && <Button className="button small" onPress={() => tryOut(session, withTheHome(household, item, false))}>Don't End It with the Home</Button>}
          {!isTied && hasNoEnd && <span className="warn">No end date: this runs for life.</span>}
          {!isTied && plan.homeSale && <Button className="button small" onPress={() => tryOut(session, withTheHome(household, item, true))}>End It When the Home Is Sold</Button>}
          {!isTied && end?.kind !== "never" && <Button className="button small" onPress={() => tryOut(session, onDay(household, item.id, "end", undefined, today))}>Keep It for Life</Button>}
        </div>
      )}
      {note !== undefined && <p className="hint">{note}</p>}
    </div>
  )
}

export const PlanTimeline = ({ jobsEnd, view, ...of }: OfView & { readonly jobsEnd: Day | undefined }) => {
  const { household, plan, session, today } = of, [track, width] = useWidth(), [selected, setSelected] = useState<string>(), [drag, setDrag] = useState<Drag>()
  const first = exactAge(plan, today), lastAge = Math.max(plan.lifeExpectancy, ageOn(plan.birth, today) + 1), last = lastAge + 1
  const x = (age: number) => ((Math.min(Math.max(age, first), last) - first) / (last - first)) * width

  /** Where a bar runs, by age, with a drag that's going on. */
  const span = ({ from, id, of, to }: PlanBar): readonly [number, number] => {
    const its = drag?.bar === id ? drag : undefined, a = its?.edge === "start" ? its.age : Math.max(exactAge(plan, from), first)
    const b = of.kind === "homeSale" ? a : its?.edge === "end" ? its.age : to === undefined ? last : exactAge(plan, Days.addDays(to, 1))
    return [a, Math.min(Math.max(a, b), last)]
  }
  const whileDragged = (bar: PlanBar, [a, b]: readonly [number, number]): string =>
    bar.of.kind === "homeSale" ? `at ${Math.floor(a + 0.001)}` : a <= first + 0.01 ? (b >= last - 0.01 ? "for life" : `to ${Math.floor(b + 0.001)}`) : b >= last - 0.01 ? `from ${Math.floor(a + 0.001)}` : `${Math.floor(a + 0.001)} to ${Math.floor(b + 0.001)}`

  const dragging = (bar: PlanBar, edge: BarEdge) => {
    const range = edge === "start" ? bar.starts : bar.ends
    if (!range) return {}
    const ageAt = (e: PointerEvent<HTMLElement>) => {
      const along = (e.clientX - e.currentTarget.closest(".track")!.getBoundingClientRect().left) / width
      return Math.min(Math.max(Math.round(first + along * (last - first)), range.least), range.most)
    }
    return {
      onPointerDown: (e: PointerEvent<HTMLElement>) => {
        if (e.button !== 0) return
        e.preventDefault()
        e.currentTarget.setPointerCapture(e.pointerId)
      },
      onPointerMove: (e: PointerEvent<HTMLElement>) => {
        if (!e.currentTarget.hasPointerCapture(e.pointerId)) return
        const age = ageAt(e)
        if (drag?.age !== age || drag.bar !== bar.id) setDrag({ bar: bar.id, edge, age })
      },
      // Let go without a move, it's a click on the bar.
      onPointerUp: () => {
        setSelected(bar.id)
        if (drag?.bar === bar.id) tryOut(session, movedTo(household, bar, edge, drag.age, today))
        setDrag(undefined)
      },
      onPointerCancel: () => setDrag(undefined)
    }
  }

  const row = (bar: PlanBar) => {
    const at = span(bar), [from, to] = at, isDragged = drag?.bar === bar.id, isSelected = selected === bar.id, left = x(from), wide = Math.max(x(to) - left, 3), isFixed = !bar.starts && !bar.ends
    const say = `${bar.name}, ${barWhen(bar, plan, today)}, ${barAmount(bar)}${bar.hasNoEnd ? ", no end date" : ""}`, choose = () => setSelected(isSelected ? undefined : bar.id)
    return (
      <li key={bar.id}>
        <div className="bar-row">
          <div className="bar-name">
            <span>{bar.name}</span>
            <span className={isDragged ? "hint dragged" : "hint"}>{isDragged ? whileDragged(bar, at) : barWhen(bar, plan, today)}{bar.hasNoEnd && !isDragged && <span className="warn"> no end date</span>}</span>
          </div>
          <div className="track">
            {jobsEnd !== undefined && <span className="jobs-end" style={{ left: x(exactAge(plan, jobsEnd)) }} />}
            {bar.of.kind === "homeSale"
              ? <span className="sale" style={{ left }} {...dragging(bar, "start")}><Button className={isSelected ? "point selected" : "point"} aria-label={say} aria-expanded={isSelected} onPress={choose}><House /></Button></span>
              : (
                <>
                  <Button className={`bar${bar.isIncome ? " income" : ""}${isFixed ? " fixed" : ""}${isSelected ? " selected" : ""}`} style={{ left, width: wide }} aria-label={say} aria-expanded={isSelected} onPress={choose}>
                    {wide > 64 && <span className="monthly">{whole(bar.monthly)}{isFixed && wide > 230 && bar.note !== undefined && ` · ${bar.note}`}</span>}
                    {bar.hasNoEnd && wide > 170 && <span className="no-end">no end date</span>}
                  </Button>
                  {(["start", "end"] as const).map((edge) => (edge === "start" ? bar.starts : bar.ends) && (
                    <span key={edge} className={`grip${bar.isIncome ? " income" : ""}`} aria-hidden="true" title={`Drag to change when ${bar.name} ${edge}s`} style={{ left: (edge === "start" ? left : left + wide) - 8 }} {...dragging(bar, edge)}>
                      {isDragged && drag.edge === edge && <span className="age">{drag.age > lastAge ? "no end" : drag.age}</span>}
                    </span>
                  ))}
                </>
              )}
          </div>
        </div>
        {isSelected && <BarEditor {...of} bar={bar} lastAge={lastAge} onClose={() => setSelected(undefined)} />}
      </li>
    )
  }
  return (
    <section aria-labelledby="your-timeline">
      <h2 id="your-timeline">Your timeline</h2>
      <p className="subtitle">Every scheduled item that repeats, by its own dates: the same ones as on Scheduled. Drag the end of a bar to move it, or pick a bar to set an exact date. Amounts are a month, in today's dollars.</p>
      <div className="timeline">
        <div className="bar-row ages" aria-hidden="true">
          <span className="hint">Age</span>
          <div ref={track}>{width > 0 && <><span style={{ left: 0 }}>now</span>{agesUnder(first, last, x).map((age) => <span key={age} className="age" style={{ left: x(age) }}>{age}</span>)}</>}</div>
        </div>
        {width > 0 && [true, false].map((isIncome) => {
          const bars = view.bars.filter((b) => b.isIncome === isIncome), title = isIncome ? "Coming in" : "Going out"
          return bars.length > 0 && <div key={title}><h3>{title}</h3><ul aria-label={title}>{bars.map(row)}</ul></div>
        })}
      </div>
    </section>
  )
}
