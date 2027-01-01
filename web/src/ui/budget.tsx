import { useMemo, useState } from "react"
import { Button, ToggleButton, ToggleButtonGroup } from "react-aria-components"
import { mainAccount } from "../application/account-view.ts"
import type { Screen } from "../application/arrangement.ts"
import { budgetFor } from "../application/budget/budget.ts"
import { cutsFor, fitOf, spendsFrom } from "../application/budget/fits.ts"
import { behindIn } from "../application/budget/not-in-yet.ts"
import { untilPayday } from "../application/budget/payday.ts"
import { canBeSpentFrom, dayToDayPlans, monthToClose, planLess, spendFrom } from "../application/budget/planning.ts"
import { unfiledIn } from "../application/budget/unfiled.ts"
import { canChange, closeWords, fitWords, monthHeadline, notInWords, ownPlan, paydayHeadline, plannedWords, type Said, sumOf, unsortedIn } from "../application/budget/words.ts"
import { fileUnder } from "../application/review.ts"
import { daysIn, isUnclear, lastDayOf, monthOf, nextMonth, notInBudget, pace, type Pace, planRows } from "../contexts/budgeting/index.ts"
import { type AccountId, type Cents, type Day, Days, Money, type RowId } from "../shared-kernel/index.ts"
import { AddCategory, type Budgeting } from "./budget-plan.tsx"
import { BillsAndFixed, Columns, DayRow, Figure, NotInBudget, type RowProps, SetAside } from "./budget-rows.tsx"
import { BuildBudget, ClearBudget, CloseMonth } from "./budget-sheets.tsx"
import { dealNow } from "./dealing.tsx"
import { toTheScreen } from "./focus.ts"
import { Check, Chevron, Info, Warning } from "./icons.tsx"
import { learnsRules } from "./learns-rules.ts"
import { PaceChart } from "./pace-chart.tsx"
import { useOpenSettings } from "./open-settings.ts"
import { Picker } from "./picker.tsx"
import { useServices } from "./services.ts"
import { useSheet } from "./use-sheet.ts"
import { useKept } from "./kept.ts"

/* Budget: what's yours to spend this month, and planning it. */

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })

interface Going {
  readonly onOpen: (screen: Screen) => void
  readonly onOpenAccount: (id: AccountId) => void
}
type BudgetSheet = { readonly kind: "close"; readonly month: Day } | { readonly kind: "build" } | { readonly kind: "clear" }

const Line = ({ isStrong = false, isWarning = false, text }: { readonly text: string; readonly isWarning?: boolean; readonly isStrong?: boolean }) => (
  <p className={`hero-line${isStrong ? " strong" : ""}${isWarning ? " warn" : ""}`}>{text}</p>
)

// ── The top ─────────────────────────────────────────────────────────────────────────────────────────────────────────

/** Whether the plans fit the money there will be, and what fixes it when they don't. */
const Fits = ({ b, household, onOpen, onOpenAccount, session, through, today }: Budgeting & Going & { readonly through: Day }) => {
  const main = mainAccount(household), check = useMemo(() => main && fitOf(household, main, through, today), [household, main, through, today])
  if (!check) return null
  const { does, isWarning, text } = fitWords(check, b, through, today)
  const go = () => {
    if (does?.kind === "planLess") dealNow(session, planLess(household, b.month, cutsFor(household, b, does.by)))
    else if (does?.kind === "cashFlow") onOpenAccount(does.account)
    else onOpen("scheduled")
  }
  return <><Line text={text} isWarning={isWarning} />{does && <Button className="link after-line" onPress={go}>{does.name}</Button>}</>
}

const Hero = ({ isUntilPayday, notIn, onClose, pace: p, ...props }: Budgeting & Going & { readonly pace: Pace; readonly notIn: Said | undefined; readonly isUntilPayday: boolean; readonly onClose: () => void }) => {
  const { b, household, today } = props, until = isUntilPayday ? untilPayday(household, today) : undefined
  if (until) {
    const { amount, aside, lines, title } = paydayHeadline(until, today)
    return (
      <div className="budget-hero">
        <p className="mute">{title}</p><p className="display">{whole(amount)} <span className="aside">{aside}</span></p>
        {lines.map((text, i) => <Line key={text} text={text} isStrong={i === 0} />)}
        {notIn && <Line {...notIn} />}
        <Fits {...props} through={until.pay.day} />
      </div>
    )
  }
  const { after, amount, aside, isOver, line, title, toDecide } = monthHeadline(household, b, p, today, notIn), isOpen = b.month >= monthOf(today) || toDecide !== undefined || amount === undefined, missing = isOpen ? unsortedIn(household, b) : undefined
  return (
    <div className="budget-hero">
      <p className="mute">{title}</p>
      {amount === undefined ? <p className="display">Not known yet</p> : <p className={isOver ? "display warn" : "display"}>{whole(amount)} <span className="aside">{aside}</span></p>}
      <Line {...line} isStrong />
      {missing && <><Line text={missing.text} isWarning={false} /><Button className="link after-line" onPress={() => props.onOpen(missing.at)}>{missing.does}</Button></>}
      {notIn && b.month === monthOf(today) && <Line {...notIn} />}
      {after.map((a) => <Line key={a.text} {...a} />)}
      {toDecide !== undefined && <p className="hero-line">{toDecide} <Button className="link" onPress={onClose}>Close {Days.monthName(b.month)}</Button></p>}
      {b.month === monthOf(today) && after.length === 0 && <Fits {...props} through={lastDayOf(b.month)} />}
    </div>
  )
}

const Chart = ({ b, household, pace: { daysGone, expected, status }, today }: Budgeting & { readonly pace: Pace }) => {
  const { plan } = ownPlan(household, b), isNow = b.month === monthOf(today), days = daysIn(b.month)
  const running = b.spentByDay.slice(0, daysGone).reduce<ReadonlyArray<Cents>>((so, d) => [...so, Money.add(so.at(-1) ?? Money.zero, d)], [])
  return (
    <PaceChart
      running={running} days={days} plan={plan} today={isNow ? daysGone : undefined} isWarning={status.kind === "over" || status.kind === "fast" || (status.kind === "finished" && b.left < 0 && !isUnclear(b))}
      labels={{ spent: `${whole(running.at(-1) ?? Money.zero)} spent`, pace: isNow && plan > 0 ? `${whole(expected)} on pace` : undefined, plan: isUnclear(b) ? undefined : `${whole(plan)} plan`, first: Days.monthDay(b.month), last: Days.monthDay(lastDayOf(b.month)) }}
    />
  )
}

// ── Day to day ──────────────────────────────────────────────────────────────────────────────────────────────────────

const SpendFrom = ({ household, session, today }: Budgeting) => {
  const accounts = canBeSpentFrom(household), now = useMemo(() => spendsFrom(household, today), [household, today]), isChosen = now !== undefined && now.id === household.preferences.budgetAccount
  if (accounts.length === 0) return null
  return (
    <div className="spend-from">
      <Picker label="Spend from" value={now?.id} options={[...(now && !accounts.includes(now) ? [now] : []), ...accounts].map((a) => ({ id: a.id, name: a.name }))} onPick={(id) => id !== household.preferences.budgetAccount && dealNow(session, spendFrom(household, id))} />
      <span className="hint">{isChosen ? "Cash flow and the Calendar take day-to-day spending from here." : "Financy's pick until you choose one. Then it stays, whatever you change on Scheduled."}</span>
    </div>
  )
}

const DayToDay = ({ onBuild, onClear, ...props }: RowProps & { readonly onBuild: () => void; readonly onClear: () => void }) => {
  const { b, household, today } = props, rows = planRows(b).filter((r) => r.isPlanned), can = canChange(b, today), isNow = b.month === monthOf(today), unfiled = Money.add(b.unfiledSpent, b.unfiledScheduled)
  const { left, plan } = ownPlan(household, b), planned = plannedWords(b.planned, plan), canClear = can && dayToDayPlans(household, monthOf(today), today).length > 0, openSettings = useOpenSettings()
  return (
    <section aria-labelledby="day-to-day">
      <div className="section-title">
        <div><h2 id="day-to-day">Day to day</h2><p className="subtitle">Spending you decide as you go. This is the part you plan.{isNow && " The bar is spent; the tick is where you'd be on pace today."}</p></div>
        <div className="title-links">
          <Button className="link" onPress={() => openSettings("editCategories")}>Edit categories</Button>
          {can && <Button className="link" onPress={onBuild}>Build from what you spend</Button>}
        </div>
      </div>
      <SpendFrom {...props} />
      {b.planned === 0 && can && (rows.length > 0 || notInBudget(b).length > 0) && (
        <div className="card">
          <h3>Nothing's planned for day to day yet</h3>
          <p className="detail">Financy can suggest a plan from what you've spent in the last three months. You only check the amounts.</p>
          <Button className="button prominent" onPress={onBuild}>Build my budget</Button>
        </div>
      )}
      <Columns bar="Spent" first="Planned" second="Left" />
      <ul className="budget-rows">
        {rows.map((r) => <DayRow key={r.node.category.id} {...props} row={r} />)}
        {unfiled > 0 && (
          <li className="budget-row">
            <span className="row-name"><span className="dot" style={{ background: "var(--warn)" }} /><span className="what"><span className="name">No category yet</span><span className="detail">Counted as day to day until it's filed</span></span></span>
            <span className="detail">{b.unfiledScheduled > 0 && [...(b.unfiledSpent > 0 ? [`${whole(b.unfiledSpent)} spent`] : []), `${whole(b.unfiledScheduled)} scheduled`].join(" · ")}</span>
            <span className="figure mute" aria-hidden="true">–</span><Figure is="Comes off what's left:" isQuiet>{whole(Money.negate(unfiled))}</Figure>
          </li>
        )}
        {can && <li className="more"><AddCategory {...props} /></li>}
        <li className="budget-row total">
          <span className="what"><span className="name">Yours to spend</span><span className={planned.isWarning ? "detail warn" : "detail"}>{planned.text}</span></span>
          <span className="detail">{whole(b.spent)} spent</span><Figure is="Yours to spend">{whole(plan)}</Figure>{isUnclear(b) ? <Figure is="Left" isQuiet>Not known</Figure> : <Figure is="Left" isWarning={left < 0}>{whole(left)}</Figure>}
        </li>
      </ul>
      {canClear && <p className="at-end"><Button className="link" onPress={onClear}>Clear my budget…</Button></p>}
    </section>
  )
}

const unfiledShown = 3

const Unfiled = ({ b, household, onEdit, onOpen, session }: RowProps & Going) => {
  const { fresh, preferences } = useServices(), all = useMemo(() => unfiledIn(household, b.month), [household, b.month])
  if (all.length === 0) return null
  return (
    <section className="card warn unfiled" aria-labelledby="unfiled">
      <div className="section-title"><h2 id="unfiled">{all.length} {all.length === 1 ? "needs" : "need"} a category</h2><strong>{Money.formatMoney(Money.sum(all.map((u) => u.amount)))}</strong></div>
      <ul>
        {all.slice(0, unfiledShown).map(({ amount, guess, row }) => {
          const category = household.ledger.categories.find((c) => c.id === guess), payee = row.payee || "No name"
          return (
            <li key={row.row}>
              <span className="what">{payee} {Money.formatMoney(amount)}{category && ` · ${category.name}?`}</span>
              {category && (
                <Button
                  className="button prominent" aria-label={`Yes, file ${payee} under ${category.name}`}
                  onPress={() => {
                    dealNow(session, fileUnder(household, row.row, category.id, fresh(), { learns: learnsRules(preferences) }))
                    toTheScreen()
                  }}
                >
                  Yes
                </Button>
              )}
              <Button className="button" aria-label={`Choose ${category ? "another" : "a"} category for ${payee}`} onPress={() => onEdit(row.row)}>{category ? "Other…" : "Choose…"}</Button>
            </li>
          )
        })}
      </ul>
      {all.length > unfiledShown && <Button className="link" onPress={() => onOpen("import")}>Sort out the rest</Button>}
    </section>
  )
}

// ── The screen ──────────────────────────────────────────────────────────────────────────────────────────────────────

export const BudgetScreen = ({ household, onEdit, session, startsBuilding = false, today, ...going }: Omit<Budgeting, "b"> & Going & {
  readonly onEdit: (row: RowId) => void
  /** Opens with building one, for someone who was sent here to. */
  readonly startsBuilding?: boolean
}) => {
  const now = monthOf(today), [looksAt, lookAt] = useKept<Day | undefined>("budget.month", undefined), month = looksAt ?? now, setMonth = (m: Day) => lookAt(m === now ? undefined : m), [isUntilPayday, setUntilPayday] = useKept("budget.untilPayday", false), [building, setBuilding] = useState(startsBuilding)
  const [sheet, setSheet] = useSheet<BudgetSheet>(session)
  const b = useMemo(() => budgetFor(household, today)(month), [household, today, month]), p = pace(b, today), last = useMemo(() => monthToClose(household, today), [household, today])
  const payday = useMemo(() => untilPayday(household, today), [household, today]), props = { household, session, today, b }, rows: RowProps = { ...props, onEdit }, close = () => setSheet(undefined)
  const showsPayday = isUntilPayday && payday !== undefined && month === now, notInOf = (m: Day) => notInWords(m, behindIn(household, m, today), today)
  const gap = last && isUnclear(last) ? unsortedIn(household, last) : undefined, waits = last && notInOf(last.month), prompt = last && (waits ?? closeWords(last)), notIn = month === now && waits ? undefined : notInOf(month)
  return (
    <div className="budget">
      <header className="page-header">
        <div><h1>Budget</h1><p className="subtitle">{Days.monthName(month)} {Days.civil(month).year}</p></div>
        <div className="buttons-row">
          {payday && month === now && (
            <ToggleButtonGroup
              className="segments" aria-label="What's yours to spend" selectionMode="single" disallowEmptySelection selectedKeys={[isUntilPayday ? "payday" : "month"]}
              onSelectionChange={(keys) => setUntilPayday(keys.has("payday"))}
            >
              <ToggleButton id="month">Month</ToggleButton><ToggleButton id="payday">Until payday</ToggleButton>
            </ToggleButtonGroup>
          )}
          <Button className="button icon" aria-label="Previous month" onPress={() => setMonth(nextMonth(month, -1))}><span className="back"><Chevron /></span></Button>
          <Button className="button icon" aria-label="Next month" onPress={() => setMonth(nextMonth(month))}><Chevron /></Button>
          <Button className="button" isDisabled={month === now} onPress={() => setMonth(now)}>This month</Button>
        </div>
      </header>
      {month === now && last && prompt && (
        <div className={prompt.isWarning ? "to-close warn" : "to-close"}>
          {waits || gap ? <Info /> : prompt.isWarning ? <Warning /> : <Check />}<span className="what">{prompt.text}</span>
          {waits ? <Button className="button" onPress={() => going.onOpen("import")}>Import statements</Button> : gap ? <Button className="button" onPress={() => going.onOpen(gap.at)}>{gap.does}</Button> : <Button className="button" onPress={() => setSheet({ kind: "close", month: last.month })}>Close {Days.monthName(last.month)}</Button>}
        </div>
      )}
      <div className="budget-top">
        <Hero {...props} {...going} pace={p} notIn={notIn} isUntilPayday={showsPayday} onClose={() => setSheet({ kind: "close", month })} />
        <Chart {...props} pace={p} />
      </div>
      <dl className="stats sum">
        {sumOf(b, today).map(({ label, note, value }, i, all) => (
          <div key={label} className={i === all.length - 1 ? (value >= 0 ? "in" : isUnclear(b) ? "" : "low") : ""}><dt className="label">{label}</dt><dd className="figure">{whole(value)}</dd><dd className="label">{note}</dd></div>
        ))}
      </dl>
      <DayToDay key={month} {...rows} onBuild={() => setSheet({ kind: "build" })} onClear={() => setSheet({ kind: "clear" })} />
      <Unfiled {...rows} {...going} />
      <NotInBudget {...rows} />
      <SetAside {...rows} />
      <BillsAndFixed key={`fixed ${month}`} {...rows} />
      {sheet?.kind === "close" && <CloseMonth {...props} b={budgetFor(household, today)(sheet.month)} onClose={close} />}
      {(sheet?.kind === "build" || building) && <BuildBudget {...props} onClose={() => { setBuilding(false); close() }} />}
      {sheet?.kind === "clear" && <ClearBudget {...props} onClose={close} />}
    </div>
  )
}
