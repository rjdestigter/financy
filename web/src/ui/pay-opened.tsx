import { useMemo, useState } from "react"
import { Button, Disclosure, DisclosurePanel, Heading } from "react-aria-components"
import { money } from "../application/pay/figures.ts"
import { partsOf, payStory, type PayStory, shareKinds } from "../application/pay/story.ts"
import {
  againstBefore, datedWords, type Deduction, deductionsOf, howSure, isInQuebec, keptWords, quebecTaxWords, ratesWords, shareName, stepsWords, taxWords, yearsEvents, yearsWords
} from "../application/pay/story-words.ts"
import { effectWords, roomWords, slidTo } from "../application/pay/what-if-words.ts"
import type { Household } from "../contexts/household/index.ts"
import { type Job, type Reach, settledAt, stopsApart, whatIf } from "../contexts/payroll/index.ts"
import { type Day, Days, Money } from "../shared-kernel/index.ts"
import { Chevron } from "./icons.tsx"
import { MoneyText } from "./money.tsx"
import { PayMath } from "./pay-math.tsx"
import { shareColours } from "./pay-shares.ts"
import { TaxStepsChart } from "./tax-steps-chart.tsx"
import { YearsPaysChart } from "./years-pays-chart.tsx"

/* A coming pay, opened: what's deposited and why, where each dollar goes, each thing taken off, and the year around it. */

const Headline = ({ depositedTo, story }: { readonly story: PayStory; readonly depositedTo: string | undefined }) => {
  const against = againstBefore(story)
  return (
    <div>
      <p className="subtitle">{datedWords(story)}</p>
      <p className="net-pay"><span className="display">{money(story.it.pay.net)}</span> <span className="mute">deposited{depositedTo === undefined ? "" : ` to ${depositedTo}`}</span></p>
      {against !== undefined && <p>{against}</p>}
      {story.changes.length > 0 && (
        <ul className="changes" aria-label="What changed">
          {story.changes.map((c) => <li key={c.label} className="chip">{c.label} <span className={c.amount > 0 ? "more" : "less"}>{Money.formatMoney(c.amount, { sign: true })}</span></li>)}
        </ul>
      )}
    </div>
  )
}

const WhereItGoes = ({ story }: { readonly story: PayStory }) => {
  const parts = partsOf(story.it), shown = shareKinds.filter((k) => parts[k] > 0)
  return (
    <div>
      <p>{keptWords(story)}</p>
      <div className="shares" aria-hidden="true">{shown.map((k) => <span key={k} title={`${shareName(story, k)}: ${money(parts[k])}`} style={{ flexGrow: parts[k], background: shareColours[k] }} />)}</div>
      <ul className="legend">
        {shown.map((k) => <li key={k}><span className="swatch" style={{ background: shareColours[k] }} />{shareName(story, k)} {money(story.shares[k])}</li>)}
        <li>of every $100 you earn</li>
      </ul>
    </div>
  )
}

// ── Income tax, and what would change it ────────────────────────────────────────────────────────────────────────────

const RaiseOrRRSP = ({ at, onSlide, reach, says }: { readonly at: number; readonly reach: Reach; readonly onSlide: (to: number) => void; readonly says: string }) => (
  <div className="slide">
    <span className="detail" aria-hidden="true">More RRSP</span>
    <input
      type="range" step="any" min={-reach.rrsp} max={reach.raise} value={at} aria-label="More RRSP or a raise" aria-valuetext={says} onChange={(e) => onSlide(settledAt(reach, e.target.valueAsNumber))}
      onKeyDown={(e) => {
        const way = e.key === "ArrowRight" || e.key === "ArrowUp" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowDown" ? -1 : 0
        if (way === 0) return
        e.preventDefault()
        onSlide(settledAt(reach, at + way * stopsApart(reach, at === 0 ? way : at)))
      }}
    />
    <span className="detail" aria-hidden="true">A raise</span>
    {at !== 0 && <Button className="link" onPress={() => onSlide(0)}>Reset</Button>}
  </div>
)

const IncomeTax = ({ story, thisYear }: { readonly story: PayStory; readonly thisYear: number }) => {
  const [slid, setSlid] = useState(0)
  // Another pay, or less room, has a shorter reach.
  const at = settledAt(story.reach, slid), effect = useMemo(() => whatIf(story.it, at), [story, at])
  if (isInQuebec(story)) return <p className="warn">{quebecTaxWords(story)}</p>
  const room = roomWords(story, thisYear)
  return (
    <>
      <p>{taxWords(story)}</p>
      {story.steps.length > 0 && (
        <>
          <RaiseOrRRSP at={at} reach={story.reach} onSlide={setSlid} says={slidTo(effect.change)} />
          <p className="effect">{effectWords(story, effect)}</p>
          {room !== undefined && <p className="hint">{room}</p>}
          <TaxStepsChart story={story} effect={effect} />
          {stepsWords(story).map((w) => <p key={w}>{w}</p>)}
        </>
      )}
    </>
  )
}

const TakenOff = ({ deduction: { about, amount, id, name, paid, says, share }, story, thisYear }: { readonly deduction: Deduction; readonly story: PayStory; readonly thisYear: number }) => (
  <Disclosure defaultExpanded={id === "incomeTax"} className="taken-off">
    <Heading level={4}>
      <Button slot="trigger"><span className="swatch" style={{ background: shareColours[share] }} /><span className="name">{name}</span><span className="about">{about}</span><MoneyText cents={amount} /><Chevron /></Button>
    </Heading>
    <DisclosurePanel>
      {id === "incomeTax" && <IncomeTax story={story} thisYear={thisYear} />}
      {paid !== undefined && <div className="meter" aria-hidden="true"><span style={{ width: `${paid * 100}%`, background: shareColours[share] }} /></div>}
      {says.map((w) => <p key={w}>{w}</p>)}
    </DisclosurePanel>
  </Disclosure>
)

export const OpenedPay = ({ depositedTo, household, job, payday, today, turn }: {
  readonly household: Household; readonly job: Job; readonly payday: Day; readonly turn: number; readonly today: Day
  /** The account's name. */
  readonly depositedTo: string | undefined
}) => {
  const story = useMemo(() => payStory(household, job, payday, turn), [household, job, payday, turn]), [showsMath, setShowsMath] = useState(false)
  if (!story) return null
  const thisYear = Days.civil(today).year, { year } = Days.civil(story.it.pay.payDate), events = yearsEvents(story), rates = ratesWords(story)
  return (
    <div className="opened-pay">
      <Headline story={story} depositedTo={depositedTo} />
      <WhereItGoes story={story} />
      <div>{deductionsOf(story).map((d) => <TakenOff key={d.id} deduction={d} story={story} thisYear={thisYear} />)}</div>
      {story.year.length > 1 && (
        <div>
          <h4>Every pay in {year}</h4>
          <YearsPaysChart story={story} />
          {events !== "" && <p className="detail">{events}</p>}
          <p>{yearsWords(story)}</p>
        </div>
      )}
      <div className="how-sure">
        <p className="detail">{howSure(story)}</p>
        {rates !== undefined && <p className="detail warn">{rates}</p>}
        <p className="detail">Will you owe tax or get a refund? Tax for the year, below, works that out.</p>
        <Button className="link" aria-expanded={showsMath} onPress={() => setShowsMath(!showsMath)}>{showsMath ? "Hide the math" : "Show the math: every line worked out to the cent"}</Button>
      </div>
      {showsMath && <PayMath household={household} story={story} />}
    </div>
  )
}
