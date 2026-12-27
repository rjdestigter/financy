import { useSelector } from "@xstate/react"
import { useMemo, useState } from "react"
import { Button } from "react-aria-components"
import { balanceOverTime, figures, headline, owedToday, paidAhead, paidLately, type PaymentRow, type Payoff, payoffOf, subtitleOf } from "../application/mortgage/payoff.ts"
import type { Household } from "../contexts/household/index.ts"
import { type Cents, type Day, Days } from "../shared-kernel/index.ts"
import { House } from "./icons.tsx"
import { LoanTerms } from "./loan-terms.tsx"
import { MoneyText } from "./money.tsx"
import { MortgageChart } from "./mortgage-chart.tsx"
import { ExtraPayments } from "./mortgage-extras.tsx"
import { Problem } from "./problem.tsx"
import type { Session } from "./services.ts"

/* Mortgage: when it's gone, what extra payments buy, and the bank's interest checked. */

interface Of { readonly household: Household; readonly session: Session; readonly today: Day }

const Amount = ({ cents }: { readonly cents: Cents | undefined }) => <td>{cents === undefined ? "—" : <MoneyText cents={cents} />}</td>

const Row = ({ isPaid, row: r }: { readonly row: PaymentRow; readonly isPaid: boolean }) => (
  <tr className={isPaid ? "paid" : ""}>
    <th scope="row" title={r.movedReason}>{Days.mediumDate(r.day)}</th>
    <td className={r.isExtra ? "kind extra" : "kind"}>{r.isExtra ? "Extra" : "Payment"}</td>
    <Amount cents={r.payment} /><Amount cents={r.interest} />{isPaid ? <Amount cents={r.charged} /> : <td />}<Amount cents={r.principal} /><Amount cents={r.balance} />
  </tr>
)

const usuallyShown = 10

const PaymentSchedule = ({ household, payoff, today }: Omit<Of, "session"> & { readonly payoff: Payoff }) => {
  const [all, setAll] = useState(false), paid = useMemo(() => paidLately(household, payoff.mortgage, today), [household, payoff, today]), ahead = paidAhead(payoff, today)
  return (
    <section aria-labelledby="payment-schedule">
      <h2 id="payment-schedule">Payment schedule</h2>
      <p className="subtitle">Interest accrues daily and is charged with each payment. Extra payments go straight to principal.</p>
      <div className="wide-table" tabIndex={0} role="region" aria-labelledby="payment-schedule">
        <table className="schedule">
          <thead><tr><th scope="col">Date</th><th scope="col">Type</th><th scope="col">Payment</th><th scope="col">Interest (est.)</th><th scope="col">Bank charged</th><th scope="col">Principal</th><th scope="col">Balance</th></tr></thead>
          <tbody>
            {paid.map((r) => <Row key={r.key} row={r} isPaid />)}
            <tr className="today"><th scope="row" colSpan={6}>Today, {Days.shortDate(today)}</th><Amount cents={owedToday(household, payoff.mortgage, today)} /></tr>
            {(all ? ahead : ahead.slice(0, usuallyShown)).map((r) => <Row key={r.key} row={r} isPaid={false} />)}
          </tbody>
        </table>
      </div>
      {ahead.length > usuallyShown && <Button className="link" onPress={() => setAll(!all)}>{all ? "Show fewer" : `Show all ${ahead.length} payments`}</Button>}
    </section>
  )
}

const Loan = ({ payoff, ...of }: Of & { readonly payoff: Payoff }) => {
  const { household, today } = of, { mortgage } = payoff, told = headline(household, payoff), over = useMemo(() => balanceOverTime(household, payoff), [household, payoff])
  return (
    <div className="mortgage">
      <div className="mortgage-main">
        <header className="page-header"><div><h1>Mortgage</h1><p className="subtitle">{subtitleOf(mortgage)}</p></div></header>
        <div className="payoff">
          <p className="hint">Paid off, at the current plan</p>
          <p className="gone"><strong>{told.month ?? "Not in sight"}</strong>{told.early !== undefined && <span className="early">{told.early}</span>}</p>
          {told.warning !== undefined && <Problem text={told.warning} />}
          {told.words.length > 0 && <p className="mute">{told.words.join(" ")}</p>}
        </div>
        <dl className="stats sum">
          {figures(household, mortgage, today).map((f) => <div key={f.label}><dt className="label">{f.label}</dt><dd className="figure">{f.value}</dd><dd className="label">{f.note}</dd></div>)}
        </dl>
        <section aria-labelledby="over-time">
          <h2 id="over-time">Balance over time</h2>
          <MortgageChart over={over} today={today} />
        </section>
        <ExtraPayments {...of} payoff={payoff} />
        <PaymentSchedule household={household} payoff={payoff} today={today} />
      </div>
      <LoanTerms {...of} mortgage={mortgage} />
    </div>
  )
}

/** What's half typed is for the household that's open: another one starts afresh. */
export const MortgageScreen = ({ onConnect, ...of }: Of & { readonly onConnect: () => void }) => {
  const opened = useSelector(of.session, (s) => s.context.opened), payoff = payoffOf(of.household)
  return payoff ? <Loan key={opened} {...of} payoff={payoff} /> : (
    <>
      <h1>Mortgage</h1>
      <div className="card no-job">
        <House /><h2>No mortgage set up</h2>
        <p>An AI assistant connected to Financy can set it up from your mortgage statement. Connect one in Settings › AI assistants › Connect an assistant.</p>
        <Button className="button" onPress={onConnect}>Open Settings</Button>
      </div>
    </>
  )
}
