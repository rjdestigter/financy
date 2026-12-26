import { useRef, useState } from "react"
import { Button } from "react-aria-components"
import { addPayment, compoundings, editPayment, editTerms, heldWords, paidFrom, paymentsOf, removePayment, setOwed, setOwedOn, setPrepaymentLimit } from "../application/mortgage/changing.ts"
import { rateRows } from "../application/mortgage/payoff.ts"
import type { Household } from "../contexts/household/index.ts"
import { type HeldBalance, heldBalance, type Mortgage, type RegularPayment, type TermDetails, usualPrepaymentLimit } from "../contexts/mortgage/index.ts"
import { type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { dealNow, send } from "./dealing.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { Close } from "./icons.tsx"
import { AmountInPlace, AmountOrNone, CountInPlace, DayInPlace, PercentInPlace, TextInPlace } from "./in-place.tsx"
import { MoneyText } from "./money.tsx"
import { Picker } from "./picker.tsx"
import { type Session, useServices } from "./services.ts"

/* Everything the interest is worked out from, beside the screen. */

interface Of { readonly household: Household; readonly mortgage: Mortgage; readonly session: Session; readonly today: Day }

const Owed = ({ household, mortgage: m, session, today }: Of) => {
  const { fresh } = useServices(), [picked, setPicked] = useState<Day>()
  /** The balance from before this visit's first change: the amount and its day are changed one after the other. */
  const start = useRef<HeldBalance>(undefined), asOfBox = useRef<HTMLDivElement>(null), since = () => (start.current ??= heldBalance(m))
  const owed = (amount: Cents) => {
    setPicked(undefined)
    return send(session, setOwed(household, amount, since(), today, fresh()))
  }
  const asOf = (day: Day) => {
    const why = send(session, setOwedOn(household, day, since(), today, fresh()))
    setPicked(why === undefined ? day : undefined)
    // The field starts afresh with the day it's held as of. Someone who's still in it goes on there.
    whenFocusIsLost(() => asOfBox.current?.querySelector<HTMLElement>("[role=spinbutton]"))
    return why
  }
  return (
    <>
      <AmountInPlace label="Balance" value={m.balance} onSave={owed} />
      <div ref={asOfBox}>
        {/* What was picked can be a later day than the one it's held as of, which is what's shown then. */}
        <DayInPlace key={`${m.balanceDate}|${picked}`} label="As of" value={m.balanceDate} onSave={asOf} />
        {picked !== undefined && picked !== m.balanceDate && <p className="hint" role="status">{heldWords(m.balanceDate)}</p>}
      </div>
    </>
  )
}

const Payment = ({ household, payment, session, when }: Of & { readonly payment: RegularPayment; readonly when: "past" | "now" | "ahead" }) => {
  const { fresh } = useServices(), { amount, from, note } = payment, edit = (some: Partial<RegularPayment>) => send(session, editPayment(household, { ...payment, ...some }, fresh())), about = [...(when === "now" ? ["Current"] : []), ...(note === "" ? [] : [note])].join(" · ")
  return (
    <li className={when}>
      {when === "ahead" ? <DayInPlace label="From" value={from} onSave={(day) => edit({ from: day })} /> : <div><span className="name">{Days.monthYear(from)}</span>{about !== "" && <span className="hint">{about}</span>}</div>}
      {when === "past" ? <MoneyText cents={amount} quiet /> : <AmountInPlace label={when === "now" ? "Payment now" : `Payment from ${Days.mediumDate(from)}`} hidesLabel value={amount} onSave={(to) => edit({ amount: to })} />}
      {when === "ahead" && <Button className="button icon plain" aria-label={`Take out the payment from ${Days.mediumDate(from)}`} onPress={() => dealNow(session, removePayment(household, payment, fresh()))}><Close /></Button>}
    </li>
  )
}

export const LoanTerms = (of: Of) => {
  const { household, mortgage: m, session, today } = of, { fresh } = useServices()
  const edit = (details: TermDetails) => send(session, editTerms(household, details, fresh())), payments = paymentsOf(m, today), current = payments.find((p) => p.when === "now")?.payment
  // The next one's own tax, when the payment is about to change.
  const taxed = payments.filter((p) => p.when !== "past").map((p) => p.payment).toReversed()
  return (
    <aside className="loan-terms" aria-labelledby="loan-terms">
      <h2 id="loan-terms">Loan terms</h2>
      <p className="subtitle">Everything the interest calculation uses</p>
      <div className="fields">
        <Owed {...of} />
        <PercentInPlace label="Annual rate (%)" value={m.annualRate} onSave={(annualRate) => edit({ annualRate })} />
        <CountInPlace label="Days in a year" value={m.daysPerYear} most={366} onSave={(daysPerYear) => edit({ daysPerYear })} />
      </div>
      <Picker label="Compounding" value={m.compounding} options={compoundings} onPick={(compounding) => compounding !== m.compounding && dealNow(session, editTerms(household, { compounding }, fresh()))} />
      <div className="formula">
        <p><code>balance × daily rate × days</code></p>
        <dl>{rateRows(m).map((r) => <div key={r.label}><dt>{r.label}</dt><dd>{r.value}</dd></div>)}</dl>
      </div>
      <h3>Regular payment, from {paidFrom(household, m)}</h3>
      <ul className="payments">{payments.map((p) => <Payment key={p.payment.id} {...of} {...p} />)}</ul>
      <Button className="link" onPress={() => dealNow(session, addPayment(household, today, fresh()))}>Payment changed</Button>
      {taxed.map((p) => (
        <AmountInPlace
          key={p.id} label={p === current ? "Property tax part" : `Property tax part from ${Days.mediumDate(p.from)}`} value={p.taxPortion} onSave={(taxPortion) => send(session, editPayment(household, { ...p, taxPortion }, fresh()))}
          {...(p === taxed[0] ? { hint: "The part of each payment that goes to property tax: the payment, less its interest and principal on your statement." } : {})}
        />
      ))}
      <h3>Term</h3>
      <div className="fields">
        <AmountInPlace label="Original amount" value={m.originalAmount} onSave={(originalAmount) => edit({ originalAmount })} />
        <TextInPlace label="Term" value={m.termName} placeholder="e.g. 2-year closed" onSave={(termName) => edit({ termName })} />
        <DayInPlace label="Renews" value={m.renewalDate} onSave={(renewalDate) => edit({ renewalDate })} onNone={() => { edit({ renewalDate: undefined }) }} />
        <AmountOrNone showsLabel label="Prepay limit a year" value={m.prepaymentLimitPerYear} placeholder={`Usual: ${Money.formatMoney(usualPrepaymentLimit(m), { decimals: false })}`} onSave={(limit) => { send(session, setPrepaymentLimit(household, limit, fresh())) }} />
      </div>
    </aside>
  )
}
