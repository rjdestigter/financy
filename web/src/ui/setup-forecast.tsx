import { useMemo, useRef, useState } from "react"
import { Button, Radio, RadioGroup } from "react-aria-components"
import type { AccountSaid, MadeAccount } from "../application/setup/draft.ts"
import { type FirstForecast, firstForecast } from "../application/setup/first-forecast.ts"
import { foundSince, lowestInWords } from "../application/setup/words.ts"
import { nameInASentence, type Province, provinceNames } from "../contexts/calendar/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { isCash } from "../contexts/ledger/index.ts"
import { ordinal } from "../contexts/scheduling/index.ts"
import { type Day, Days, Money } from "../shared-kernel/index.ts"
import { whenFocusIsLost } from "./focus.ts"
import { Picker } from "./picker.tsx"
import { Problem } from "./problem.tsx"
import { StepHeading } from "./setup-parts.tsx"
import { useWidth } from "./use-width.ts"

const short = (d: Day): string => `${Days.monthNames[Days.civil(d).month - 1]} ${Days.civil(d).day}`
const height = 112, top = 8

/** The balance day by day, with the lowest day marked. */
const Chart = ({ forecast: { account, daily, isFlat, lowest }, today }: { readonly forecast: FirstForecast; readonly today: Day }) => {
  const [ref, width] = useWidth(), least = Math.min(...daily), most = Math.max(...daily), at = lowest.day - today, marks = !isFlat && at > 0
  const x = (i: number) => 6 + (i * (width - 12)) / (daily.length - 1), y = (c: number) => (most === least ? top + height / 2 : top + height * (1 - (c - least) / (most - least)))
  return (
    <div ref={ref} className="chart setup-chart">
      {width > 0 && (
        <svg width={width} height={height + top + 28} role="img" aria-label={`${account.name} over the next six weeks${marks ? `, lowest on ${Days.longDate(lowest.day)}` : ""}`}>
          {least < 0 && most > 0 && <line x1={0} x2={width} y1={y(0)} y2={y(0)} stroke="var(--warn)" strokeDasharray="3 3" strokeOpacity="0.6" />}
          <line x1={0} x2={width} y1={top + height + 6} y2={top + height + 6} stroke="var(--line)" />
          <path className="line" stroke="var(--acc)" d={daily.map((b, i) => `${i === 0 ? "M" : "L"}${x(i)},${y(b)}`).join("")} />
          {marks && <circle cx={x(at)} cy={y(lowest.balance)} r="5" fill="var(--warn)" />}
          {(!marks || x(at) > 90) && <text x={0} y={top + height + 22}>Today</text>}
          {marks && <text className="axis warn" x={Math.min(Math.max(x(at), 22), width - 22)} y={top + height + 22} textAnchor="middle">{short(lowest.day)}</text>}
        </svg>
      )}
    </div>
  )
}

const Lowest = ({ forecast, today }: { readonly forecast: FirstForecast; readonly today: Day }) => {
  const { isWarning, text, title } = lowestInWords(forecast, today), { account, current, goingOut, goingOutNames, hasMovedSince, nextPay } = forecast
  return (
    <section className="setup-box" aria-labelledby="lowest">
      <h2 id="lowest" className={isWarning ? "warn" : ""}>{title}</h2>
      <p className="mute">{text}</p>
      <Chart forecast={forecast} today={today} />
      <dl className="stats">
        <div><dt className="label">Next pay</dt><dd className="figure">{nextPay ? Money.formatMoney(nextPay.amount) : "None scheduled"}</dd><dd className="label">{nextPay ? Days.longDate(nextPay.day) : "Add your pay later on Scheduled"}</dd></div>
        <div>
          <dt className="label">{nextPay ? "Bills before then" : "Bills in six weeks"}</dt><dd className="figure">{Money.formatMoney(goingOut)}</dd>
          <dd className="label">{goingOutNames.length > 0 ? goingOutNames.join(", ") : "Nothing scheduled"}</dd>
        </div>
        <div><dt className="label">In {account.name} today</dt><dd className="figure">{Money.formatMoney(current)}</dd><dd className="label">{hasMovedSince ? "With what's come since your bank's balance" : "From your bank's balance"}</dd></div>
      </dl>
    </section>
  )
}

/** An account that's being set up, and how it's paid when it's a card. */
type Shown = Pick<MadeAccount, "balance" | "id" | "kind" | "name" | "paidFrom" | "payment">
type HowPaid = Pick<AccountSaid, "paidFrom" | "payment">

const CardQuestion = ({ card, household, onSay }: { readonly card: Shown; readonly household: Household; readonly onSay: (more: HowPaid) => void }) => {
  const { name, paidFrom, payment } = card, day = payment?.kind === "inFull" ? payment.day : undefined, payers = household.ledger.accounts.filter(isCash)
  const [lastDay, setLastDay] = useState(day ?? 15)
  return (
    <section className="setup-box">
      <RadioGroup
        className="radios" aria-label={`How do you pay ${name}?`} value={payment?.kind ?? "leftOut"}
        onChange={(kind) => onSay({ payment: kind === "inFull" ? { kind, day: lastDay } : { kind: kind as "asYouGo" | "leftOut" } })}
      >
        <h2>How do you pay {name}?</h2>
        <Radio className="radio" value="inFull">In full each month</Radio>
        <Radio className="radio" value="asYouGo">Each purchase, a few days after</Radio>
        <Radio className="radio" value="leftOut">Another way, or not sure yet</Radio>
      </RadioGroup>
      {payment?.kind === "leftOut"
        ? <p className="hint">Payments to {name} aren't in this forecast.</p>
        : (
          <div className="fields">
            {day !== undefined && (
              <Picker
                label="Paid on" value={String(day)} options={Array.from({ length: 31 }, (_, i) => ({ id: String(i + 1), name: `The ${ordinal(i + 1)}` }))}
                onPick={(d) => {
                  setLastDay(Number(d))
                  onSay({ payment: { kind: "inFull", day: Number(d) } })
                }}
              />
            )}
            {payers.length > 0 && <Picker label="Paid from" value={paidFrom} options={payers.map((a) => ({ id: a.id, name: a.name }))} onPick={(paidFrom) => onSay({ paidFrom })} />}
          </div>
        )}
    </section>
  )
}

const Holidays = ({ onProvince, province }: { readonly province: Province; readonly onProvince: (p: Province) => void }) => {
  const [isChanging, setIsChanging] = useState(false), field = useRef<HTMLDivElement>(null)
  return isChanging
    ? (
      <div ref={field} className="fields">
        <Picker label="Province or territory" value={province} options={(Object.keys(provinceNames) as Array<Province>).map((id) => ({ id, name: provinceNames[id] }))} onPick={onProvince} />
      </div>
    )
    : <p className="mute">Holidays and pay dates follow {nameInASentence(province)}. <Button className="link" aria-label="Change the province" onPress={() => {
      setIsChanging(true)
      whenFocusIsLost(() => field.current?.querySelector("button"))
    }}>Change</Button></p>
}

/** Step 3: the next six weeks of the everyday account, and the day it's lowest. */
export const SetupForecast = <A extends Shown>({ accounts, household, onAccounts, onProvince, onSay, province, today, unseen }: {
  readonly household: Household; readonly accounts: ReadonlyArray<A>; readonly province: Province; readonly today: Day
  /** How many regular items were found since they were looked at. */
  readonly unseen: number
  readonly onSay: (card: A, more: HowPaid) => void; readonly onProvince: (p: Province) => void
  /** To where a balance is typed in, first of all this account's. */
  readonly onAccounts: (first: A["id"]) => void
}) => {
  const forecast = useMemo(() => firstForecast(household, today), [household, today])
  const isUnknown = forecast?.account.waitingForBalance === true
  /** Their payments are in it, but not of what was owed on them already, as nothing says how much that is. */
  const halfKnown = accounts.filter((a) => a.payment && a.payment.kind !== "leftOut" && a.balance === undefined && a.paidFrom === forecast?.account.id), names = halfKnown.map((a) => a.name)
  const [missing] = isUnknown ? [forecast.account.id] : halfKnown.map((a) => a.id)
  if (accounts.length === 0) return <StepHeading step={3} lead="Drop one on the Financy window any time.">You're in. The forecast starts with your first download.</StepHeading>
  return (
    <>
      {isUnknown
        ? (
          <StepHeading step={3} lead={`The files for ${forecast.account.name} don't say what's in it, so there's no telling what will be. Type in its balance today to see your next six weeks.`}>
            One thing is missing.
          </StepHeading>
        )
        : forecast && halfKnown.length > 0
        ? (
          <StepHeading step={3} lead={`The files for ${names.join(" and ")} don't say what you owe on ${halfKnown.length === 1 ? "it" : "them"}, so paying that isn't in this yet. Type in ${halfKnown.length === 1 ? "its balance" : "their balances"} today to count it.`}>
            Your next six weeks, but one thing is missing.
          </StepHeading>
        )
        : forecast ? <StepHeading step={3}>You're set. Here are your next six weeks.</StepHeading>
        : <StepHeading step={3} lead="With no bank account yet, there's no forecast to show. Drop a chequing download on the Financy window any time.">You're set.</StepHeading>}
      {unseen > 0 && <Problem text={foundSince(unseen)} />}
      {missing !== undefined && <Button className="button" onPress={() => onAccounts(missing)}>{!isUnknown && halfKnown.length > 1 ? "Type in the balances" : "Type in the balance"}</Button>}
      {!isUnknown && forecast && <Lowest forecast={forecast} today={today} />}
      {accounts.filter((a) => a.kind === "creditCard" && a.payment).map((a) => <CardQuestion key={a.id} card={a} household={household} onSay={(more) => onSay(a, more)} />)}
      <Holidays province={province} onProvince={onProvince} />
    </>
  )
}
