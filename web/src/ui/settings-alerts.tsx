import { Checkbox } from "react-aria-components"
import { alertToStart, canRunLow, forecastFor, lookAhead, warnBelow } from "../application/alerts.ts"
import { forecastMonthsRange, lookAheadRange } from "../contexts/household/index.ts"
import { dealNow, send } from "./dealing.tsx"
import { AmountInPlace } from "./in-place.tsx"
import type { OfSettings } from "./settings.tsx"
import { Stepper } from "./stepper.tsx"

export const LowBalances = ({ household, session }: OfSettings) => {
  const accounts = canRunLow(household)
  if (accounts.length === 0) return <p className="none">No chequing or savings account yet.</p>
  return (
    <ul className="alerts">
      {accounts.map(({ id, lowBalanceAlert, name }) => (
        <li key={id}>
          <Checkbox className="checkbox" isSelected={lowBalanceAlert !== undefined} onChange={(isOn) => dealNow(session, warnBelow(household, id, isOn ? alertToStart : undefined))}>
            <span className="box" aria-hidden="true" />{name}
          </Checkbox>
          {lowBalanceAlert !== undefined && (
            <><span className="mute" aria-hidden="true">Warn below</span><AmountInPlace label={`Warn when ${name} drops below`} hidesLabel value={lowBalanceAlert} onSave={(amount) => send(session, warnBelow(household, id, amount))} /></>
          )}
        </li>
      ))}
    </ul>
  )
}

export const HowFarAhead = ({ household, session }: OfSettings) => {
  const { lookAheadDays, projectionMonths } = household.preferences
  return (
    <div className="steppers">
      <Stepper label="Look for low balances over the next" value={lookAheadDays} {...lookAheadRange} say={(n) => `${n} days`} onChange={(n) => dealNow(session, lookAhead(household, n))} />
      <Stepper label="Forecast balances for the next" value={projectionMonths} {...forecastMonthsRange} say={(n) => `${n} months`} onChange={(n) => dealNow(session, forecastFor(household, n))} />
    </div>
  )
}
