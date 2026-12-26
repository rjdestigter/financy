import { useState } from "react"
import { Button } from "react-aria-components"
import { type AccountView, type Ahead, type ComingUp } from "../application/account-view.ts"
import { daysAhead } from "../application/household-forecast.ts"
import type { Household } from "../contexts/household/index.ts"
import type { StatementLine } from "../contexts/ledger/index.ts"
import { type Day, Days, Money } from "../shared-kernel/index.ts"
import { RowMenu } from "./dealing.tsx"
import { MoneyText } from "./money.tsx"
import type { Session } from "./services.ts"

const monthsShown = 3

const relativeDay = (d: Day, today: Day): string =>
  d === today ? "Today" : d === today + 1 ? "Tomorrow" : d === today - 1 ? "Yesterday" : Days.shortDate(d)

/** The words under a payment ahead: what it is, whether it's late, and why it isn't on its date. */
const saying = ({ isSkipped, item }: ComingUp): string =>
  [isSkipped ? "Skipped" : "", item.detail, item.isLate ? `Expected ${Days.monthDay(item.lateSince ?? item.moved?.to ?? item.nominal)}, not in your transactions yet` : "", item.movedReason]
    .filter((x) => x).join(" · ")

interface Dealing {
  readonly household: Household
  readonly session: Session
  readonly today: Day
}

const Coming = ({ ahead: { comingUp: all, notCounted, shortDays }, ...dealing }: Dealing & { readonly ahead: Ahead }) => {
  const { today } = dealing
  const [open, setOpen] = useState(false)
  const shown = open ? all : all.slice(0, 6)
  return (
    <section aria-labelledby="coming">
      <h2 id="coming">Coming up</h2>
      <p className="subtitle">
        The next {daysAhead} days, with the balance at the end of each day.
        {notCounted.length > 0 && ` Not counted yet: ${new Intl.ListFormat("en").format(notCounted)}.`}
      </p>
      {shortDays[0] !== undefined && (
        <p className="detail warn">On {Days.shortDate(shortDays[0])} something is due that none of your accounts can pay, so it's left out.</p>
      )}
      {all.length === 0 && <p className="none">Nothing is expected in this account.</p>}
      {all.length > 0 && (
        <table className="register ahead">
          <thead><tr><th>Date</th><th>Description</th><th className="amount">Amount</th><th className="amount">Balance</th><th aria-label="What to do" /></tr></thead>
          <tbody>
            {shown.map((c, i) => (
              // Two equal charges paid on one day have the same id.
              <tr key={`${c.item.id}|${i}`} className={c.isSkipped ? "skipped" : undefined}>
                <td className="when">{relativeDay(c.item.day, today)}</td>
                <td className="what"><span>{c.item.name}</span><span className={`detail${c.item.isLate ? " warn" : ""}`}>{saying(c)}</span></td>
                <td className="amount"><MoneyText cents={c.amount} sign /></td>
                <td className="amount">{!c.isSkipped && <MoneyText cents={c.balance} quiet />}</td>
                <td className="do"><RowMenu coming={c} {...dealing} /></td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      {all.length > shown.length && <Button className="link" onPress={() => setOpen(true)}>Show all {all.length}</Button>}
    </section>
  )
}

const Heading = ({ ahead, balance, today }: AccountView & { readonly today: Day }) => (
  <dl className="stats">
    <div className="hero"><dt className="label">Today</dt><dd className="figure">{Money.formatMoney(balance)}</dd></div>
    {ahead?.low && (
      <div className={ahead.low.isBelowAlert || ahead.low.balance < 0 ? "low" : undefined}>
        <dt className="label">Lowest in {daysAhead} days</dt>
        <dd className="figure">{Money.formatMoney(ahead.low.balance)}</dd>
        <dd className="label">{ahead.low.day === today ? "Today" : `On ${Days.shortDate(ahead.low.day)}`}{ahead.low.isBelowAlert && ", under your alert"}</dd>
      </div>
    )}
    {ahead && (
      <div>
        <dt className="label">In {daysAhead} days</dt>
        <dd className="figure">{Money.formatMoney(ahead.end)}</dd>
        <dd className="label">On {Days.shortDate(Days.addDays(today, daysAhead))}</dd>
      </div>
    )}
  </dl>
)

/** What a line says it was: where it was filed, or that it's still to be. */
const filing = (line: Extract<StatementLine, { kind: "row" }>, view: AccountView): string => {
  const { row } = line
  const own = row.category && view.categoryName(row.category)
  if (own) return own
  if (row.isMove && row.parts.some((p) => !p.category)) return "Transfer"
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

export const AccountScreen = ({ onUpdateBalance, view, ...dealing }: Dealing & {
  readonly view: AccountView; readonly onUpdateBalance: () => void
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
    <Heading {...view} today={dealing.today} />
    {view.ahead && <Coming ahead={view.ahead} {...dealing} />}
    <Past view={view} today={dealing.today} />
  </>
)
