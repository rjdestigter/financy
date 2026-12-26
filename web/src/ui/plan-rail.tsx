import { useState } from "react"
import { Button } from "react-aria-components"
import { allMoney } from "../application/retirement/plan-view.ts"
import { accountsAt, comesIn, isPastTheEnd, takenWords, whole, yearsThatMatter } from "../application/retirement/words.ts"
import { isTakeHomePay } from "../application/pay/take-home.ts"
import { isDebt } from "../contexts/ledger/index.ts"
import { type Cents, Days, Money } from "../shared-kernel/index.ts"
import type { OfView } from "./plan-parts.tsx"
import { Stepper } from "./stepper.tsx"

/* One age: every account and that year's money. And every year, in a table. */

const Line = ({ isTotal = false, name, value }: { readonly name: string; readonly value: string; readonly isTotal?: boolean }) => (
  <div className={isTotal ? "total" : ""}><dt>{name}</dt><dd>{value}</dd></div>
)

export const PlanRail = ({ household, onPick, picked, view }: OfView & { readonly picked: number; readonly onPick: (age: number) => void }) => {
  const now = view.byAge[0]!, last = view.byAge.at(-1)!, at = view.byAge.find((a) => a.age === picked) ?? now, year = view.years.find((y) => y.age === at.age)
  const { money, net, others } = accountsAt(household, now, at), most = Math.max(1, ...money.map((m) => m.amount)), share = (c: Cents) => `${Math.max(0, (c / most) * 100)}%`
  return (
    <aside className="plan-rail" aria-label="At one age">
      <div>
        <Stepper label={at === now ? `Now, at ${at.age}` : `At ${at.age}`} value={at.age} least={now.age} most={last.age} onChange={onPick} />
        <p className="hint">{Days.monthYear(at.day)}, in today's dollars</p>
        <ul className="holds">
          {money.map(({ account, amount }) => (
            <li key={account.id}><span className="name">{account.name}</span><span className={amount < 0 ? "warn" : ""}>{whole(amount)}</span><span className="track" aria-hidden="true"><span style={{ width: share(amount) }} /></span></li>
          ))}
        </ul>
      </div>
      {others.length > 0 && (
        <div>
          <h3>Your home and what you owe</h3>
          <dl className="readout">
            {others.map(({ account, amount }) => <Line key={account.id} name={account.name} value={isDebt(account) ? (amount >= 0 ? "Paid off" : whole(Money.negate(amount))) : whole(amount)} />)}
            <Line name="Net worth" value={whole(net)} isTotal />
          </dl>
        </div>
      )}
      {year && (
        <div>
          <h3>The year you're {year.age}</h3>
          <dl className="readout">
            <Line name="Coming in" value={whole(comesIn(year))} /><Line name="Going out" value={whole(year.spending)} /><Line name="Tax" value={whole(year.tax)} />
            {year.savings > 0 && <Line name="Taken from other accounts" value={whole(year.savings)} />}{year.putAway > 0 && <Line name="Put away" value={whole(year.putAway)} />}
            <Line name="All your money" value={whole(allMoney(year))} isTotal />
          </dl>
        </div>
      )}
    </aside>
  )
}

const orNone = (c: Cents): string => (c > 0 ? whole(c) : "—")
export const YearByYear = ({ household, plan, view }: OfView) => {
  const [every, setEvery] = useState(false), rows = every ? view.years : yearsThatMatter(view), hasTakeHome = household.scheduling.items.some(isTakeHomePay(household))
  return (
    <section aria-labelledby="year-by-year">
      <div className="section-title">
        <div><h2 id="year-by-year">What this does, year by year</h2><p className="subtitle">Nothing here is typed in. It follows from your timeline, in today's dollars.</p></div>
        <Button className="link" onPress={() => setEvery(!every)}>{every ? "Show the years something changes" : "Show every year"}</Button>
      </div>
      <div className="wide-table" tabIndex={0} role="region" aria-labelledby="year-by-year">
        <table className="years">
          <thead><tr><th scope="col">Age</th><th scope="col">You spend</th><th scope="col">Comes in</th><th scope="col">Tax</th><th scope="col">From savings</th><th scope="col" className="from">Taken from</th><th scope="col">All your money</th></tr></thead>
          <tbody>
            {rows.map((y) => (
              <tr key={y.age}>
                <th scope="row">{y.age}</th><td>{whole(y.spending)}</td><td>{whole(comesIn(y))}</td><td>{orNone(y.tax)}</td><td><strong>{orNone(y.savings)}</strong></td>
                <td className={isPastTheEnd(view, y) ? "from warn" : "from"}>{takenWords(household, plan, view, y)}</td><td>{whole(allMoney(y))}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <p className="hint">
        Comes in is before tax: pay, pensions, CPP and OAS, and GIS and the province's seniors' benefit where they're paid (not taxed). Tax is the year's, on the rest and on what's taken from an RRSP or investments.
        {hasTakeHome && " Pay that's only a deposit, with no job on the Pay screen, is take-home: its tax is off already, so none is shown for it."} All your money is at the start of the year.
      </p>
    </section>
  )
}
