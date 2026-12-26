import { useState } from "react"
import { Button, Switch } from "react-aria-components"
import { addExtra, editExtra, editTerms, nextExtras, removeExtra } from "../application/mortgage/changing.ts"
import { type ExtraInYear, extraNextYear, type Payoff } from "../application/mortgage/payoff.ts"
import type { Household } from "../contexts/household/index.ts"
import type { ExtraDetails, ExtraPlan } from "../contexts/mortgage/index.ts"
import { scheduleLabel, typicalAmount } from "../contexts/scheduling/index.ts"
import { type Day, Money, type ScheduledItemId } from "../shared-kernel/index.ts"
import { AmountEditor } from "./amount-editor.tsx"
import { dealNow, send } from "./dealing.tsx"
import { Chevron } from "./icons.tsx"
import { TextInPlace } from "./in-place.tsx"
import { MoneyText } from "./money.tsx"
import { ScheduleEditor } from "./schedule-editor.tsx"
import { type Session, useServices } from "./services.ts"

/* What's paid on top of the regular payment, and how that sits with what the lender lets someone pay in a year. */

interface Of { readonly household: Household; readonly session: Session; readonly today: Day }
const whole = (c: Parameters<typeof Money.formatMoney>[0]) => Money.formatMoney(c, { decimals: false })

const Meter = ({ household, next: { isUsual, limit, of, over, planned, says }, session }: Of & { readonly next: ExtraInYear }) => {
  const { fresh } = useServices(), scale = Math.max(planned, limit, 1) * 1.06, share = (n: number) => `${(n / scale) * 100}%`
  return (
    <div className={`limit-meter${over > 0 || isUsual ? " warn" : ""}`}>
      <p className="says"><strong className={over > 0 ? "warn" : ""}>{says}</strong><span className="hint">{of}</span></p>
      <div className="bar" aria-hidden="true"><span className={over > 0 ? "over" : ""} style={{ width: share(planned) }} /><i style={{ left: share(limit) }} /></div>
      {isUsual ? (
        <div className="ask">
          <p className="hint">Closed mortgages usually cap extra payments at 20% of the original amount a year. Add your real limit from the agreement to check against it.</p>
          <Button className="button" onPress={() => dealNow(session, editTerms(household, { prepaymentLimitPerYear: limit }, fresh()))}>Use {whole(limit)}</Button>
        </div>
      ) : over > 0 && <p className="hint warn">Paying more than the limit on a closed term can bring a prepayment charge.</p>}
    </div>
  )
}

const Extra = ({ extra, household, isOpen, onOpen, session, today }: Of & { readonly extra: ExtraPlan; readonly isOpen: boolean; readonly onOpen: () => void }) => {
  const { fresh } = useServices(), { amount, enabled, id, name, schedule } = extra, edit = (details: ExtraDetails) => send(session, editExtra(household, extra, details, fresh()))
  return (
    <li className={enabled ? "extra" : "extra off"}>
      <div className="extra-row">
        <Switch className="switch" aria-label={enabled ? `Leave ${name} out of the projection` : `Include ${name} in the projection`} isSelected={enabled} onChange={(on) => dealNow(session, editExtra(household, extra, { enabled: on }, fresh()))}><span className="track" aria-hidden="true" /></Switch>
        <Button className="plain extra-name" aria-expanded={isOpen} aria-controls={`extra-${id}`} onPress={onOpen}>
          <span className="what"><span className="name">{name}</span><span className="detail">{scheduleLabel(schedule)}</span></span>
          <MoneyText cents={typicalAmount(amount)} quiet={!enabled} /><span className={isOpen ? "turned" : ""}><Chevron /></span>
        </Button>
      </div>
      {isOpen && (
        <div className="editor extra-editor" id={`extra-${id}`}>
          <div className="fields one"><TextInPlace label="Name" value={name} onSave={(to) => edit({ name: to })} /></div>
          <AmountEditor item={extra} matched={[]} today={today} onSave={(to) => edit({ amount: to })} />
          <ScheduleEditor schedule={schedule} dates={nextExtras(household, extra, today)} onSave={(to) => edit({ schedule: to })} />
          <Button className="link warn" onPress={() => dealNow(session, removeExtra(household, extra, fresh()))}>Delete schedule</Button>
        </div>
      )}
    </li>
  )
}

export const ExtraPayments = ({ payoff, ...of }: Of & { readonly payoff: Payoff }) => {
  const { household, session, today } = of, { fresh } = useServices(), [open, setOpen] = useState<ScheduledItemId>(), next = extraNextYear(payoff, today), { extras } = payoff.mortgage
  return (
    <section aria-labelledby="extra-payments">
      <div className="section-title">
        <div>
          <h2 id="extra-payments">Extra payments</h2>
          <p className="subtitle">{whole(next.planned)} planned for {next.year}. Switch a schedule off to see the difference.</p>
        </div>
        <Button
          className="button" onPress={() => {
            const { dealt, id } = addExtra(household, today, fresh())
            dealNow(session, dealt)
            setOpen(id)
          }}
        >
          Add a schedule
        </Button>
      </div>
      <Meter {...of} next={next} />
      {extras.length > 0 && <ul className="extras">{extras.map((x) => <Extra key={x.id} {...of} extra={x} isOpen={open === x.id} onOpen={() => setOpen(open === x.id ? undefined : x.id)} />)}</ul>}
    </section>
  )
}
