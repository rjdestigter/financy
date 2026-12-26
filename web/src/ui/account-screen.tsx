import { useState } from "react"
import { Button } from "react-aria-components"
import { type AccountView, type ComingUp, daysAhead } from "../application/account-view.ts"
import type { StatementLine } from "../contexts/ledger/index.ts"
import { type Day, Days, Money } from "../shared-kernel/index.ts"
import { MoneyText } from "./money.tsx"

const monthsShown = 3

const relativeDay = (d: Day, today: Day): string =>
  d === today ? "Today" : d === today + 1 ? "Tomorrow" : d === today - 1 ? "Yesterday" : Days.shortDate(d)

const noAmount = { asNeeded: "As needed", fromPay: "From your pay" }

const Coming = ({ all, today }: { readonly all: ReadonlyArray<ComingUp>; readonly today: Day }) => {
  const [open, setOpen] = useState(false)
  const shown = open ? all : all.slice(0, 6)
  return (
    <section aria-labelledby="coming">
      <h2 id="coming">Coming up</h2>
      <p className="subtitle">Scheduled payments in the next {daysAhead} days. Card and mortgage payments, and what all of it does to the balance, come with the forecast, which isn't built yet.</p>
      {all.length === 0 && <p className="none">Nothing is scheduled in this account.</p>}
      <ul className="rows">
        {shown.map(({ amount, payment: p }, i) => (
          <li className="row" key={`${p.item.id}|${p.occurrence.nominal}|${p.occurrence.turn}|${i}`}>
            <span className="marker scheduled" title="Scheduled" />
            <span className="when" title={p.occurrence.movedReason}>{relativeDay(p.day, today)}</span>
            <span className="what">
              <span>{p.item.name}</span>
              {(p.item.detail || p.occurrence.movedReason) && <span className="detail">{p.item.detail || p.occurrence.movedReason}</span>}
            </span>
            <span className="amount">{typeof amount === "string" ? <span className="mute">{noAmount[amount]}</span> : <MoneyText cents={amount} sign />}</span>
          </li>
        ))}
      </ul>
      {all.length > shown.length && <Button className="link" onPress={() => setOpen(true)}>Show all {all.length}</Button>}
    </section>
  )
}

/** What a line says it was: where it was filed, or that it's still to be. */
const filing = (line: Extract<StatementLine, { kind: "row" }>, view: AccountView): string => {
  const { row } = line
  const own = row.category && view.categoryName(row.category)
  if (own) return own
  const parts = new Set(row.parts.flatMap((p) => (p.category ? [view.categoryName(p.category)] : [])))
  if (parts.size > 0) return [...parts].join(", ")
  return row.isMove ? "Transfer" : "Not filed yet"
}

const Line = ({ line, view }: { readonly line: StatementLine; readonly view: AccountView }) => {
  const words = line.kind === "row"
    ? { name: line.row.payee || "No name", detail: filing(line, view) }
    : line.kind === "opening"
    ? { name: "Opening balance", detail: "Before the first transaction here" }
    : { name: "Balance set by hand", detail: "The difference with the transactions here" }
  const unfiled = line.kind === "row" && words.detail === "Not filed yet"
  return (
    <tr>
      <td className="when">{Days.shortDate(line.day)}</td>
      <td className="what"><span>{words.name}</span><span className={`detail${unfiled ? " warn" : ""}`}>{words.detail}</span></td>
      <td className="amount"><MoneyText cents={line.amount} sign /></td>
      <td className="amount"><MoneyText cents={line.balance} quiet /></td>
    </tr>
  )
}

const Past = ({ today, view }: { readonly view: AccountView; readonly today: Day }) => {
  const [everything, setEverything] = useState(false)
  const since = Days.addMonths(today, -monthsShown)
  const recent = view.past.filter((l) => l.day >= since)
  const shown = everything || recent.length === 0 ? view.past : recent
  const months = [...Map.groupBy(shown, (l) => Days.monthYear(l.day))]
  return (
    <section aria-labelledby="past">
      <h2 id="past">Transactions</h2>
      <table className="register">
        <thead><tr><th>Date</th><th>Description</th><th className="amount">Amount</th><th className="amount">Balance</th></tr></thead>
        {months.map(([month, lines]) => (
          <tbody key={month}>
            <tr className="month"><th colSpan={4} scope="rowgroup">{month}</th></tr>
            {lines.map((l) => <Line key={l.kind === "row" ? l.row.row : `${l.kind}|${l.id}`} line={l} view={view} />)}
          </tbody>
        ))}
      </table>
      {shown.length < view.past.length && (
        <Button className="link" onPress={() => setEverything(true)}>
          Show {(view.past.length - shown.length).toLocaleString()} older
        </Button>
      )}
    </section>
  )
}

export const AccountScreen = ({ onUpdateBalance, today, view }: {
  readonly view: AccountView; readonly today: Day; readonly onUpdateBalance: () => void
}) => (
  <>
    <header className="page-header">
      <div>
        <h1>{view.account.name}</h1>
        <p className="subtitle">
          {view.account.waitingForBalance ? "Waiting for its balance" : `Balance last set ${Days.mediumDate(view.account.known.day)}`}
        </p>
      </div>
      <Button className="button" onPress={onUpdateBalance}>Update balance…</Button>
    </header>
    <p className="hero"><span className="label">Today</span><span className="figure">{Money.formatMoney(view.balance)}</span></p>
    <Coming all={view.comingUp} today={today} />
    <Past view={view} today={today} />
  </>
)
