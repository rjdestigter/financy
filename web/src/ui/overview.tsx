import { useMemo } from "react"
import { Button } from "react-aria-components"
import type { Screen } from "../application/arrangement.ts"
import { type BudgetGlance, budgetGlance } from "../application/budget/glance.ts"
import { markAllAsDone, markAsDone } from "../application/dealing.ts"
import type { Expected, Overview } from "../application/overview.ts"
import { type AccountFreshness, lateBehind, mayBeOff, oldestBehind } from "../application/freshness.ts"
import { reviewList } from "../application/review.ts"
import type { Verb } from "../contexts/forecast/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { type AccountId, type Day, Days, Money } from "../shared-kernel/index.ts"
import { BalanceChart } from "./balance-chart.tsx"
import { dotColour } from "./category-colour.ts"
import { dealNow, MarkWithChanges, RowMenu } from "./dealing.tsx"
import { Check, Clock, Tray, Warning } from "./icons.tsx"
import { PaydayCheckIn } from "./payday-check-in.tsx"
import type { PaydayNow } from "./use-check-in.ts"
import { MoneyText } from "./money.tsx"
import { ProgressBar } from "./progress-bar.tsx"
import { NextSteps } from "./next-steps.tsx"
import { type Session, useServices } from "./services.ts"
import { Statements } from "./statements.tsx"
import { useSheet } from "./use-sheet.ts"
import { relativeDay, relativeDayInline } from "../application/relative-day.ts"

interface Dealing {
  readonly household: Household
  readonly session: Session
  readonly today: Day
}
interface ScreenProps extends Dealing {
  readonly payday: PaydayNow | undefined
  readonly view: Overview
  readonly onOpenAccount: (id: AccountId) => void
  /** Opens Cash flow at what gets an account that low. */
  readonly onOpenCause: (id: AccountId, on: Day) => void
  readonly onOpenDay: (day: Day) => void
  readonly onReview: () => void
  readonly freshness: ReadonlyArray<AccountFreshness>
  readonly onImport: () => void
  readonly onOpen: (screen: Screen) => void
  /** Opens the budget with building one. */
  readonly onBuild: () => void
  /** Says where an account's statements are downloaded. */
  readonly onPage: (account: AccountId) => void
}

const whole = (c: Parameters<typeof Money.formatMoney>[0]) => Money.formatMoney(c, { decimals: false })

const Headline = ({ freshness, household, onImport, onOpenCause, today, view: { account, balance, headline: { answer, belowZero, days, low, why }, nextPay, notCounted } }: ScreenProps) => {
  const offBy = mayBeOff(lateBehind(household, account.id, freshness), today), oldest = oldestBehind(household, account.id, freshness, today)
  const cause = answer.day
  return (
  <div className="headline">
    <div>
      <p className="subtitle">{account.name}, lowest balance in the next {days} days</p>
      <p className={low.isBelowAlert || low.balance < 0 ? "hero warn" : "hero"}>
        {whole(low.balance)} <span className="aside">{low.day === today ? "today" : `on ${Days.shortDate(low.day)}`}</span>
      </p>
      <p className="why in-short">{answer.says}{cause !== undefined && cause > today && <>{" "}<Button className="link" onPress={() => onOpenCause(account.id, cause)}>See what causes it</Button></>}</p>
      {why && <p className="why">{why}</p>}
      {notCounted.length > 0 && <p className="hint why">Not counted yet: {new Intl.ListFormat("en").format(notCounted)}.</p>}
      {offBy && <div className="problem"><Clock /><span>{offBy} <Button className="link" onPress={onImport}>Import statements</Button></span></div>}
      {belowZero && (
        <div className="problem">
          <Warning />
          <span>
            Goes below $0 on {Days.mediumDate(belowZero.day)} if everything goes as planned
            {belowZero.withExtras && ", including the extra mortgage payments"}.{" "}
            <Button className="link" onPress={() => onOpenCause(account.id, belowZero.day)}>Open Cash flow</Button>
          </span>
        </div>
      )}
    </div>
    <dl className="small-stats">
      <div><dt>Today</dt><dd>{Money.formatMoney(balance)}</dd></div>
      {nextPay && <div><dt>Next pay, {relativeDay(nextPay.day, today)}</dt><dd className="in">{Money.formatMoney(nextPay.amount, { sign: true, decimals: false })}</dd></div>}
      {oldest && <div className="as-of"><dt>Statements{oldest.name !== undefined && `, ${oldest.name}`}</dt><dd>{oldest.says}</dd></div>}
    </dl>
  </div>
  )
}

const What = ({ detail, isLate = false, row: { accountName, colour, item } }: { readonly row: Expected; readonly detail: string; readonly isLate?: boolean }) => (
  <>
    <span className="dot" style={{ background: dotColour(colour) }} />
    <span className="what">
      <span className="name">{item.name}</span>
      {detail && <span className={`detail${isLate ? " warn" : ""}`}>{detail}</span>}
    </span>
    {item.isEstimate && <span className="chip accent">Estimate</span>}
    {accountName && <span className="chip">{accountName}</span>}
    <MoneyText cents={item.amount} sign />
  </>
)

const Due = ({ row, verb, ...dealing }: Dealing & { readonly row: Expected; readonly verb: Verb }) => {
  const { household, session, today } = dealing, { item } = row
  const { fresh } = useServices()
  const [sheet, setSheet] = useSheet<"change">(session)
  const says = item.isLate ? `Expected ${Days.shortDate(item.lateSince ?? item.moved?.to ?? item.nominal)}, not marked or in your statements yet` : item.detail
  return (
    <li>
      <What row={row} detail={says} isLate={item.isLate} />
      <Button className="link" aria-label={`Change ${item.name}…`} onPress={() => setSheet("change")}>Change…</Button>
      <Button className="button" aria-label={`Mark ${item.name} as ${verb}`} onPress={() => dealNow(session, markAsDone(household, item, today, fresh()))}>Mark {verb}</Button>
      {sheet && <MarkWithChanges {...dealing} item={item} verb={verb} onClose={() => setSheet(undefined)} />}
    </li>
  )
}

const Today = ({ view: { due, nextDue }, ...dealing }: ScreenProps) => {
  const { household, session, today } = dealing
  const { fresh } = useServices()
  const late = due.some((d) => d.item.isLate)
  return (
    <section aria-labelledby="today">
      <div className="section-title">
        <div>
          <h2 id="today">Today</h2>
          {due.length > 0 && <p className="subtitle">Scheduled for today{late && " or overdue"}. Mark each one once it's gone through; anything different, use Change.</p>}
        </div>
        {due.length > 1 && (
          <Button className="link" onPress={() => dealNow(session, markAllAsDone(household, due.map((d) => d.item), today, fresh()))}>Mark all {due.length}</Button>
        )}
      </div>
      {due.length === 0
        ? <p className="nothing-due"><Check />Nothing due today.{nextDue && ` Next: ${nextDue.name} ${relativeDayInline(nextDue.day, today)}.`}</p>
        // Two equal payments of one day have the same id.
        : <ul className="rows">{due.map((row, i) => row.choices.mark && <Due key={`${row.item.id}|${i}`} row={row} verb={row.choices.mark} {...dealing} />)}</ul>}
    </section>
  )
}

const ComingUp = ({ onOpenAccount, onOpenDay, view: { account, comingUp }, ...dealing }: ScreenProps) => (
  <section aria-labelledby="coming">
    <div className="section-title">
      <div>
        <h2 id="coming">Coming up</h2>
        <p className="subtitle">The next two weeks, across all accounts</p>
      </div>
      <Button className="link" onPress={() => onOpenAccount(account.id)}>Open cash flow</Button>
    </div>
    {comingUp.length === 0 && <p className="none">Nothing scheduled in the next two weeks.</p>}
    {comingUp.map(({ day, items }) => {
      const relative = relativeDay(day, dealing.today)
      return (
        <div key={day} className="day">
          <h3>{relative === Days.shortDate(day) ? relative : `${relative} · ${Days.shortDate(day)}`}</h3>
          <ul className="rows">
            {items.map((row, i) => (
              <li key={`${row.item.id}|${i}`}>
                <What row={row} detail={row.item.detail} />
                <RowMenu coming={{ ...row, isSkipped: false }} {...dealing} links={[{ name: `Show ${Days.shortDate(day)} in Calendar`, onOpen: () => onOpenDay(day) }]} />
              </li>
            ))}
          </ul>
        </div>
      )
    })}
  </section>
)

const ToReviewCard = ({ household, onReview }: { readonly household: Household; readonly onReview: () => void }) => {
  const { left, says } = reviewList(household)
  if (says === undefined) return null
  return (
    <section className="to-review-card" aria-labelledby="to-review">
      <Tray />
      <div><h2 id="to-review">{left} to review</h2><p className="subtitle">{says}</p></div>
      <Button className="button" onPress={onReview}>Review</Button>
    </section>
  )
}

/** The month's budget in short. */
const BudgetCard = ({ household, onBuild, onOpen, today }: ScreenProps) => {
  const now: BudgetGlance = useMemo(() => budgetGlance(household, today), [household, today])
  return (
    <section aria-labelledby="budget-now" className="budget-glance">
      <div className="section-title"><h2 id="budget-now">{Days.monthName(today)} budget</h2><Button className="link" aria-label="Open the Budget" onPress={() => onOpen("budget")}>Open</Button></div>
      {now.rows.length === 0 ? (
        <p className="detail">Nothing's planned for day to day yet. <Button className="link" onPress={onBuild}>Build my budget</Button></p>
      ) : (
        <>
          {now.isUnclear ? <p className="left">Not known yet</p> : <p className={now.left < 0 ? "left warn" : "left"}>{whole(Money.cents(Math.abs(now.left)))} <span>{now.left < 0 ? "over" : "left to spend"}</span></p>}
          <p className={now.line.isWarning ? "detail warn" : "detail"}>{now.line.text}</p>
          <ul>
            {now.rows.map((r) => (
              <li key={r.id}>
                <span>{r.name}</span><span className="detail">{whole(r.spent)} of {whole(r.planned)}</span>
                <ProgressBar spent={r.spent} scheduled={r.scheduled} planned={r.planned} colour={dotColour(r.colour)} tick={now.gone} />
              </li>
            ))}
          </ul>
          <p className="hint">Day to day. The tick is where you'd be on pace today.</p>
        </>
      )}
    </section>
  )
}

export const OverviewScreen = (props: ScreenProps) => {
  const { freshness, household, onImport, today, view } = props
  return (
    <>
      <h1>Overview</h1>
      <p className="subtitle">{Days.longDate(today)}</p>
      <Headline {...props} />
      <NextSteps household={household} session={props.session} onImport={onImport} onScheduled={() => props.onOpen("scheduled")} onBudget={() => props.onOpen("budget")} />
      {props.payday && <PaydayCheckIn {...props.payday} />}
      <Today {...props} />
      <ToReviewCard household={household} onReview={props.onReview} />
      <BalanceChart household={household} account={view.account} today={today} onOpenDay={props.onOpenDay} />
      <div className="pair">
        <ComingUp {...props} />
        <section aria-labelledby="glance">
          <h2 id="glance">At a glance</h2>
          <dl className="glance">
            {view.glance.map(({ label, note, value }) => (
              <div key={label}><dt>{label}</dt><dd>{value}</dd>{note && <dd className="hint">{note}</dd>}</div>
            ))}
          </dl>
          <BudgetCard {...props} />
          <Statements id="statements" title="Statements" all={freshness} onImport={onImport} onPage={props.onPage} />
        </section>
      </div>
    </>
  )
}
