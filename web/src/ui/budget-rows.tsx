import { type ReactNode, useMemo, useState } from "react"
import { Button } from "react-aria-components"
import {
  billsOver, type BillOver, elsewhereWords, entriesIn, type FixedRow, fixedPayments, fixedRows
} from "../application/budget/rows.ts"
import { potsOf, showUnder, suggestedPlan } from "../application/budget/planning.ts"
import { canChange, potWords, rowWords, type Said, spentWords } from "../application/budget/words.ts"
import { colourKey } from "../application/colour.ts"
import { type BudgetNode, daysIn, lastDayOf, notInBudget, plannedIn, type PlanRow, type Pot, takesCovering } from "../contexts/budgeting/index.ts"
import { type Category, categoryPath, findAccount } from "../contexts/ledger/index.ts"
import { type CategoryId, type Cents, Days, Money, type RowId } from "../shared-kernel/index.ts"
import { type Budgeting, CoverIt, PlanButton, PlanLink } from "./budget-plan.tsx"
import { dotColour } from "./category-colour.ts"
import { dealNow } from "./dealing.tsx"
import { Chevron } from "./icons.tsx"
import { MoneyText } from "./money.tsx"
import { ProgressBar } from "./progress-bar.tsx"

/* The rows of the budget's sections. All have the same columns: a name, a bar, and two figures. */

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })

export interface RowProps extends Budgeting {
  readonly onEdit: (row: RowId) => void
}

/** A section's column titles. They're for the eye: each figure says what it is by itself. */
export const Columns = ({ bar = "", first = "", name = "Category", second }: { readonly name?: string; readonly bar?: string; readonly first?: string; readonly second: string }) => (
  <div className="budget-row columns" aria-hidden="true"><span>{name}</span><span>{bar}</span><span className="figure">{first}</span><span className="figure">{second}</span></div>
)

/** A figure with what it means, which only a screen reader says. */
export const Figure = ({ children, is, isQuiet = false, isWarning = false }: { readonly is: string; readonly children: ReactNode; readonly isQuiet?: boolean; readonly isWarning?: boolean }) => (
  <span className={`figure${isWarning ? " warn" : isQuiet ? " mute" : ""}`}><span className="unseen">{is} </span>{children}</span>
)

const colourOf = (h: Budgeting["household"], c: Category): string => dotColour(colourKey(h.ledger.categories)(c.id, false))
const nameOf = (h: Budgeting["household"], id: CategoryId): Category | undefined => h.ledger.categories.find((c) => c.id === id)

// ── What's behind a row ─────────────────────────────────────────────────────────────────────────────────────────────

const Entries = ({ b, categories, household, onEdit, today }: RowProps & { readonly categories: ReadonlyArray<CategoryId> }) => {
  const entries = useMemo(() => entriesIn(household, today, b.month, new Set(categories)), [household, today, b.month, categories]), path = categoryPath(household.ledger.categories)
  if (entries.length === 0) return <p className="behind none">Nothing filed here in {Days.monthName(b.month)}.</p>
  return (
    <ul className="behind">
      {entries.map((e) => {
        const { row } = e, title = e.part ?? e.name, detail = [...(e.part === undefined ? [] : [e.name]), ...(categories.length > 1 && e.category !== undefined ? [path(e.category)] : [])].join(" · ")
        return (
          <li key={e.key}>
            <span className={row === undefined ? "status" : "status recorded"} role="img" aria-label={row === undefined ? "Scheduled" : "In your transactions"} /><span className="when">{Days.shortDate(e.day)}</span>
            <span className="what">{row === undefined ? <span>{title}</span> : <Button className="open" onPress={() => onEdit(row)}>{title}</Button>}{detail && <span className="detail">{detail}</span>}</span>
            <MoneyText cents={Money.negate(e.out)} sign quiet={row === undefined} />
          </li>
        )
      })}
    </ul>
  )
}

/** A name that opens what's behind it. */
const Opens = ({ colour, detail, isOpen, name, onToggle }: { readonly name: string; readonly detail: string; readonly colour: string; readonly isOpen: boolean; readonly onToggle: () => void }) => (
  <Button className={isOpen ? "row-name open" : "row-name"} aria-expanded={isOpen} onPress={onToggle}>
    <span className="dot" style={{ background: colour }} /><span className="what"><span className="name">{name} <Chevron /></span><span className="detail">{detail}</span></span>
  </Button>
)

// ── Day to day ──────────────────────────────────────────────────────────────────────────────────────────────────────

/** Which others share an open row's plan, and a way to give one its own. */
const Sharing = ({ row, ...props }: RowProps & { readonly row: PlanRow }) => {
  const others = row.categories.slice(1).flatMap((id) => nameOf(props.household, id) ?? [])
  return (
    <p className="under-row">
      {new Intl.ListFormat("en").format(others.map((c) => c.name))} {others.length === 1 ? "shares" : "share"} {row.node.category.name}'s plan.{" "}
      {others.map((c) => (
        <PlanLink key={c.id} {...props} category={c} label={`Give ${c.name} its own plan`} title={`Give ${c.name} its own plan`} start={Money.zero}>
          {others.length === 1 ? "Give it its own plan" : `Give ${c.name} its own`}
        </PlanLink>
      ))}
    </p>
  )
}

const setByWords = { bills: "Set by its bills", mortgage: "Set by your mortgage", pay: "Set by your pay" } as const

export const DayRow = ({ row, ...props }: RowProps & { readonly row: PlanRow }) => {
  const { b, household, today } = props, { category, setBy } = row.node, [isOpen, setIsOpen] = useState(false), elsewhere = elsewhereWords(row), can = canChange(b, today)
  const isNow = can && today >= b.month, parent = category.kind === "inside" ? nameOf(household, category.parent)?.name : undefined, colour = colourOf(household, category)
  return (
    <li>
      <div className="budget-row">
        <Opens name={category.name} detail={rowWords(row, parent)} colour={colour} isOpen={isOpen} onToggle={() => setIsOpen(!isOpen)} />
        <ProgressBar spent={row.spent} scheduled={row.scheduled} planned={row.planned} colour={colour} tick={isNow ? Days.civil(today).day / daysIn(b.month) : undefined} />
        {can ? <span className="figure"><PlanButton {...props} category={category} amount={row.planned} label="Planned" /></span> : <Figure is="Planned">{whole(row.planned)}</Figure>}
        {row.left < 0 ? (
          <span className="figure over">
            <span className="warn">{whole(Money.negate(row.left))} over</span>
            {can && (takesCovering(row) ? <CoverIt {...props} row={row} /> : setBy && <span className="detail">{setByWords[setBy]}</span>)}
          </span>
        ) : <Figure is="Left" isQuiet>{whole(row.left)}</Figure>}
      </div>
      {elsewhere && <p className="under-row">{elsewhere}</p>}
      {isOpen && row.categories.length > 1 && can && <Sharing {...props} row={row} />}
      {isOpen && <Entries {...props} categories={row.categories} />}
    </li>
  )
}

// ── Not in the budget ───────────────────────────────────────────────────────────────────────────────────────────────

const LeftOut = ({ node, ...props }: RowProps & { readonly node: BudgetNode }) => {
  const { b, household, today } = props, { category } = node, parent = category.kind === "inside" ? nameOf(household, category.parent)?.name : undefined, spent = spentWords(node)
  return (
    <li className="budget-row">
      <span className="row-name">
        <span className="dot" style={{ background: colourOf(household, category) }} />
        <span className="what"><span className="name">{category.name}</span><span className="detail">{[...(parent === undefined ? [] : [parent]), ...(spent.length > 0 ? spent : ["Nothing this month"])].join(" · ")}</span></span>
      </span>
      <span className="two-wide">
        {canChange(b, today) && <PlanLink {...props} category={category} label={`Add ${category.name} to budget`} title={`Add ${category.name} to your budget`} start={suggestedPlan(household, category.id, b.month, today)}>Add to budget</PlanLink>}
      </span>
      <Figure is="Spent" isQuiet>{whole(node.spent)}</Figure>
    </li>
  )
}

export const NotInBudget = (props: RowProps) => {
  const all = notInBudget(props.b), [showsQuiet, setShowsQuiet] = useState(false), isActive = (n: BudgetNode): boolean => n.spent !== 0 || n.scheduled !== 0
  const active = all.filter(isActive), quiet = all.filter((n) => !isActive(n))
  if (all.length === 0) return null
  return (
    <section aria-labelledby="not-in-budget">
      <h2 id="not-in-budget">Not in your budget</h2>
      <p className="subtitle">Day-to-day spending with no plan. It still comes out of what's left.</p>
      <Columns second="Spent" />
      <ul className="budget-rows">
        {[...active, ...(showsQuiet ? quiet : [])].map((n) => <LeftOut key={n.category.id} {...props} node={n} />)}
        {quiet.length > 0 && <li className="more"><Button className="link" onPress={() => setShowsQuiet(!showsQuiet)}>{showsQuiet ? "Hide the ones with nothing this month" : `Show ${quiet.length} more with nothing this month`}</Button></li>}
      </ul>
    </section>
  )
}

// ── Set aside ───────────────────────────────────────────────────────────────────────────────────────────────────────

const PotRow = ({ pot, ...props }: RowProps & { readonly pot: Pot }) => {
  const { b, household, today } = props, { balance, category, due } = pot, thisMonth = plannedIn(household.budget, category.id, b.month), state: Said = potWords(pot, thisMonth), colour = colourOf(household, category)
  return (
    <li className="budget-row">
      <span className="row-name"><span className="dot" style={{ background: colour }} /><span className="what"><span className="name">{category.name}</span><span className={state.isWarning ? "detail warn" : "detail"}>{state.text}</span></span></span>
      {due ? <ProgressBar spent={Money.cents(Math.min(Math.max(balance, 0), due.amount))} scheduled={Money.zero} planned={due.amount} colour={state.isWarning ? "var(--warn)" : colour} /> : <span />}
      {canChange(b, today) ? <span className="figure"><PlanButton {...props} category={category} amount={thisMonth} label="This month" /></span> : <Figure is="This month">{whole(thisMonth)}</Figure>}
      <span className="figure over"><Figure is="In the pot" isWarning={balance < 0}>{whole(balance)}</Figure>{due && <span className="detail">of {whole(due.amount)}</span>}</span>
    </li>
  )
}

export const SetAside = (props: RowProps) => {
  const { b, household, today } = props, pots = useMemo(() => potsOf(household, b.month, today), [household, b.month, today])
  return (
    <section aria-labelledby="set-aside">
      <h2 id="set-aside">Set aside</h2>
      <p className="subtitle">Put away each month for savings and for costs that come once or twice a year.</p>
      <Columns first="This month" second="In the pot" />
      {b.saved.length === 0 && pots.length === 0 && <p className="none">Transfers you schedule into savings, and categories marked irregular, are set aside here before day to day.</p>}
      <ul className="budget-rows">
        {b.saved.map((s, i) => (
          <li key={`${s.day}|${i}`} className="budget-row">
            <span className="row-name">
              <span className="dot" style={{ background: "var(--acc)" }} />
              <span className="what"><span className="name">{s.name}</span><span className="detail">{s.isDone ? "Moved" : s.day < today ? "Not in yet, due" : "Moves"} {Days.monthDay(s.day)}{s.to === undefined ? "" : ` to ${findAccount(household.ledger, s.to)?.name ?? "another account"}`}</span></span>
            </span>
            <span /><Figure is="This month">{whole(s.amount)}</Figure><span className="figure mute" aria-hidden="true">—</span>
          </li>
        ))}
        {pots.map((p) => <PotRow key={p.category.id} {...props} pot={p} />)}
      </ul>
    </section>
  )
}

// ── Bills and fixed ─────────────────────────────────────────────────────────────────────────────────────────────────

const billsShown = 3

const CameInOver = ({ bills }: { readonly bills: ReadonlyArray<BillOver> }) => (bills.length === 0 ? null : (
  <div className="under-row tags">
    {bills.slice(0, billsShown).map((o) => <span key={o.item} className="chip warn" title={`Paid ${whole(o.paid)}, scheduled at ${whole(o.expected)}`}>{o.name} came in {whole(Money.subtract(o.paid, o.expected))} over its estimate</span>)}
    {bills.length > billsShown && <span className="detail warn">{bills.length - billsShown} more came in over their estimates</span>}
  </div>
))

const Fixed = ({ isDone, over, row, ...props }: RowProps & { readonly row: FixedRow; readonly isDone: boolean; readonly over: ReadonlyArray<BillOver> }) => {
  const [isOpen, setIsOpen] = useState(false), { household, session, today } = props, { category } = row.node, only = useMemo(() => [category.id], [category.id])
  const figure = (c: Cents) => (c === 0 ? "—" : whole(c))
  return (
    <li>
      <div className="budget-row">
        <Opens name={row.path} detail={[row.setBy, ...(row.next === undefined ? [] : [`${row.next < today ? "not in yet, due" : "next"} ${Days.monthDay(row.next)}`])].join(" · ")} colour={colourOf(household, category)} isOpen={isOpen} onToggle={() => setIsOpen(!isOpen)} />
        <span>{row.isMoved && <Button className="link" aria-label={`Move ${category.name} back`} onPress={() => dealNow(session, showUnder(household, category.id, undefined))}>Move back</Button>}</span>
        <Figure is="Paid" isQuiet={row.paid === 0}>{figure(row.paid)}</Figure>
        <Figure is={isDone ? (row.node.scheduled > 0 ? "Not in yet" : "Not used") : "To come"} isQuiet={isDone || row.toCome === 0}>{figure(row.toCome)}</Figure>
      </div>
      <CameInOver bills={over} />
      {isOpen && <Entries {...props} categories={only} />}
    </li>
  )
}

export const BillsAndFixed = (props: RowProps) => {
  const { b, household, today } = props, isDone = today > lastDayOf(b.month)
  const { over, payments, rows } = useMemo(() => ({ rows: fixedRows(household, today, b), payments: fixedPayments(household, today, b), over: billsOver(household, b) }), [household, today, b])
  const under = (id: CategoryId) => over.filter((o) => o.category === id), rest = over.filter((o) => !rows.some((r) => r.node.category.id === o.category))
  return (
    <section aria-labelledby="fixed">
      <div className="section-title">
        <div><h2 id="fixed">Bills and fixed</h2><p className="subtitle">Already spoken for. Your schedule sets these, so there's nothing to plan.</p></div>
        {payments.length > 0 && <span className="detail">{payments.filter((p) => p.isPaid).length} of {payments.length} paid</span>}
      </div>
      <Columns first="Paid" second={isDone ? "Not used" : "To come"} />
      {rows.length === 0 && <p className="none">Nothing scheduled with a category this month. Bills you schedule plan themselves here.</p>}
      <ul className="budget-rows">{rows.map((r) => <Fixed key={r.node.category.id} {...props} row={r} isDone={isDone} over={under(r.node.category.id)} />)}</ul>
      <CameInOver bills={rest} />
    </section>
  )
}
