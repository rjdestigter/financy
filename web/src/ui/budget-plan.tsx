import { type ReactNode, useDeferredValue, useMemo, useState } from "react"
import { Button, Checkbox, Dialog, DialogTrigger, Form, Heading, Input, Label, Menu, MenuItem, MenuTrigger, Popover, Radio, RadioGroup, Separator, TextField } from "react-aria-components"
import type { Result } from "effect"
import { mainAccount } from "../application/account-view.ts"
import { budgetFor } from "../application/budget/budget.ts"
import { effectOf } from "../application/budget/fits.ts"
import {
  addCategory, cover, coverChoices, dayToDayPlans, estimateStillSpent, planAsTyped, planFor, potsOf, problemWithCategory, removeFromBudget, showUnder, spentBefore, whereItGoes
} from "../application/budget/planning.ts"
import { addChoices } from "../application/budget/rows.ts"
import { effectWords } from "../application/budget/words.ts"
import type { Dealt, NotDealt } from "../application/dealing.ts"
import { type BudgetMonth, lastThreeAverage, type MonthSpent, nextMonth, plannedIn, planOf, type PlanRow, type Section, sectionName, typicalMonth, upToTen } from "../contexts/budgeting/index.ts"
import type { Household } from "../contexts/household/index.ts"
import type { Category } from "../contexts/ledger/index.ts"
import { type CategoryId, type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { AmountField, readAmount } from "./amount-and-day.tsx"
import { send } from "./dealing.tsx"
import { showCents } from "./field-number.ts"
import { toTheScreen } from "./focus.ts"
import { Plus } from "./icons.tsx"
import { Picker } from "./picker.tsx"
import { Problem } from "./problem.tsx"
import { type Session, useServices } from "./services.ts"

/* What opens beside a row of the budget: its plan, a new category, and what covers one that's over. */

export interface Budgeting {
  readonly household: Household
  readonly session: Session
  readonly today: Day
  readonly b: BudgetMonth
}

const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })

/** A change from one of these: it closes once it's made, and says why when it isn't. */
const useDoing = (session: Session, close: () => void) => {
  const [refused, setRefused] = useState<string>()
  const act = (dealt: Result.Result<Dealt, NotDealt>) => {
    const why = send(session, dealt)
    setRefused(why)
    if (why !== undefined) return
    close()
    toTheScreen()
  }
  return { act, refused }
}

/** What's typed as a plan, or why it isn't one. An empty one that may be left out is nothing. */
const readPlan = (typed: string, isOptional = false): { readonly amount: Cents } | { readonly problem: string } => {
  const read = isOptional && typed.trim() === "" ? { amount: Money.zero } : readAmount(typed)
  return "amount" in read && read.amount < 0 ? { problem: "A plan can't be less than $0." } : read
}

const Frame = ({ children, name }: { readonly name: string; readonly children: (close: () => void) => ReactNode }) => (
  <Popover className="popover beside" placement="bottom end"><Dialog aria-label={name}>{({ close }) => <>{children(close)}</>}</Dialog></Popover>
)

// ── A plan ──────────────────────────────────────────────────────────────────────────────────────────────────────────

/** Past months' spending as small bars, with the plan across them. The figures under it say the same in words. */
const HistoryBars = ({ months, plan }: { readonly months: ReadonlyArray<MonthSpent>; readonly plan: Cents }) => {
  const most = Math.max(...months.map((m) => m.spent), plan, 1)
  return (
    <div className="history" role="img" aria-label={`What you spent: ${months.map((m) => `${Days.monthYear(m.month)}, ${whole(m.spent)}`).join("; ")}`}>
      <div className="bars">
        {months.map((m) => <span key={m.month} className={plan > 0 && m.spent > plan ? "over" : ""} title={`${Days.monthYear(m.month)}: ${whole(m.spent)}`} style={{ height: `${(Math.max(m.spent, 0) / most) * 100}%` }} />)}
        {plan > 0 && <span className="line-at" style={{ bottom: `${(plan / most) * 100}%` }} />}
      </div>
      <div className="ends"><span>{Days.monthDay(months[0]!.month).split(" ")[0]}</span><span>{Days.monthDay(months.at(-1)!.month).split(" ")[0]}</span></div>
    </div>
  )
}

const sections: ReadonlyArray<Section> = ["dayToDay", "setAside", "fixed"]

const PlanEditor = ({ b, category, close, household, session, start, title, today }: Budgeting & {
  readonly category: Category; readonly title: string; readonly close: () => void
  /** What it starts at, when that isn't its plan now. */
  readonly start?: Cents | undefined
}) => {
  const { fresh } = useServices(), { act, refused } = useDoing(session, close), { month } = b, { id, name } = category
  const now = plannedIn(household.budget, id, month), [typed, setTyped] = useState(() => showCents(start ?? now)), [onlyThisMonth, setOnly] = useState(false), [tried, setTried] = useState(false)
  const past = useMemo(() => spentBefore(household, id, month, today), [household, id, month, today]), lastYear = past.find((m) => m.month === nextMonth(month, -12))
  const read = readPlan(typed), amount = "amount" in read ? read.amount : undefined, section = b.nodes.find((n) => n.category.id === id)?.section, isPot = section === "setAside"
  const plan = amount === undefined ? undefined : { category: id, amount, month, onlyThisMonth }, estimate = plan && !isPot ? estimateStillSpent(household, b, plan, today) : undefined
  const looked = useDeferredValue(amount), main = mainAccount(household)
  const effect = useMemo(() => (isPot || looked === undefined || looked === now || !main ? undefined : effectOf(household, planAsTyped({ category: id, amount: looked, month, onlyThisMonth }), main.id, month, today)),
    [household, id, isPot, looked, main, month, now, onlyThisMonth, today])
  const says = effect && main && effectWords(main, effect)
  const canRemove = section === "dayToDay" && dayToDayPlans(household, month, today).includes(id), monthName = Days.monthName(month)
  const uses = [
    { name: "Last 3 months, on average", value: lastThreeAverage(past) }, { name: "Typical month", value: typicalMonth(past) }, { name: `${monthName} last year`, value: lastYear?.spent }
  ]
  return (
    <Form
      validationBehavior="aria"
      onSubmit={(e) => {
        e.preventDefault()
        setTried(true)
        if (plan) act(planFor(household, plan, today, fresh()))
      }}
    >
      <Heading slot="title">{isPot ? `Set aside for ${name}` : title}</Heading>
      <p className="hint">{isPot ? "Each month, before day-to-day spending." : `For ${monthName} and the months after it.`}</p>
      {refused && <Problem text={refused} />}
      <div className="a-month">
        <AmountField label={`Plan for ${name}`} hidesLabel value={typed} onChange={setTyped} problem={tried && "problem" in read ? read.problem : undefined} /><span className="detail">a month</span>
      </div>
      {estimate !== undefined && <p className="hint warn">Cash flow still spends your {whole(estimate)} spending estimate until your plans add up to it.</p>}
      {says && <p className={says.isWarning ? "hint warn" : "hint"} role="status">{says.text}</p>}
      {past.some((m) => m.spent !== 0) && (
        <div className="spent-before">
          <h3>What you spent</h3>
          <HistoryBars months={past} plan={amount ?? Money.zero} />
          {uses.map(({ name: use, value }) => value !== undefined && (
            <div key={use} className="use">
              <span>{use}</span><span>{whole(value)}</span><Button className="link" aria-label={`Use ${whole(upToTen(value))}: ${use}`} onPress={() => setTyped(showCents(upToTen(value)))}>Use</Button>
            </div>
          ))}
        </div>
      )}
      <Checkbox className="checkbox" isSelected={onlyThisMonth} onChange={setOnly}><span className="box" aria-hidden="true" />Only for {monthName}</Checkbox>
      <div className="links">
        <MenuTrigger>
          <Button className="link">Show it under…</Button>
          <Popover className="popover">
            <Menu disabledKeys={section ? [section] : []}>
              {sections.map((s) => <MenuItem key={s} id={s} onAction={() => act(showUnder(household, id, s))}>{sectionName(s)}</MenuItem>)}
              {planOf(household.budget, id).placement !== undefined && <Separator className="separator" />}
              {planOf(household.budget, id).placement !== undefined && <MenuItem id="usual" onAction={() => act(showUnder(household, id, undefined))}>Where Financy puts it</MenuItem>}
            </Menu>
          </Popover>
        </MenuTrigger>
        {canRemove && <Button className="link warn" onPress={() => act(removeFromBudget(household, id, month, today))}>Remove from budget</Button>}
      </div>
      <div className="buttons"><Button className="button" onPress={close}>Cancel</Button><Button className="button prominent" type="submit">Save</Button></div>
    </Form>
  )
}

/** A planned amount in a box, to click and change. */
export const PlanButton = ({ amount, category, label, ...budgeting }: Budgeting & { readonly category: Category; readonly amount: Cents; readonly label: string }) => (
  <DialogTrigger>
    <Button className="plan-box" aria-label={`${label} ${whole(amount)} for ${category.name}: change it`}>{whole(amount)}</Button>
    <Frame name={`Plan for ${category.name}`}>{(close) => <PlanEditor {...budgeting} category={category} title={`Plan for ${category.name}`} close={close} />}</Frame>
  </DialogTrigger>
)

/** The same for a category without a plan, from a link. */
export const PlanLink = ({ category, children, label, start, title, ...budgeting }: Budgeting & { readonly category: Category; readonly children: ReactNode; readonly label: string; readonly title: string; readonly start?: Cents }) => (
  <DialogTrigger>
    <Button className="link" aria-label={label}>{children}</Button>
    <Frame name={title}>{(close) => <PlanEditor {...budgeting} category={category} title={title} start={start} close={close} />}</Frame>
  </DialogTrigger>
)

// ── Another category ────────────────────────────────────────────────────────────────────────────────────────────────

const newOne = "new", ownGroup = "none"

const AddingCategory = ({ b, close, household, session, today }: Budgeting & { readonly close: () => void }) => {
  const { fresh } = useServices(), { act, refused } = useDoing(session, close), { month } = b, monthName = Days.monthName(month)
  const choices = useMemo(() => addChoices(household, b, new Set(potsOf(household, month, today).map((p) => p.category.id))), [household, b, month, today])
  const [picked, setPicked] = useState(newOne), [name, setName] = useState(""), [parent, setParent] = useState<CategoryId>(), [typed, setTyped] = useState(""), [tried, setTried] = useState(false)
  const choice = choices.find((c) => c.category === picked), read = readPlan(typed, !choice), plan = "amount" in read ? read.amount : Money.zero, isPositive = plan > 0
  const goes = useMemo(() => whereItGoes(household, { parent, plan: Money.cents(isPositive ? 100 : 0), month }, today), [household, isPositive, month, parent, today])
  const problem = problemWithCategory(household, { name, parent, plan, month }), planProblem = "problem" in read ? read.problem : undefined, isSharing = choice?.under === "Sharing a plan"
  const groups = household.ledger.categories.filter((c) => c.kind === "top" && !c.isIncome && !c.archived), months = `For ${monthName} and the months after it.`
  const save = () => {
    setTried(true)
    if (choice && !isSharing) return close()
    if (planProblem !== undefined || (choice && plan <= 0) || (!choice && problem !== undefined)) return
    act(choice ? planFor(household, { category: choice.category, amount: plan, month, onlyThisMonth: false }, today, fresh()) : addCategory(household, { name, parent, plan, month }, today, fresh()))
  }
  const amount = (hint: string) => (
    <div className="fields one">
      <AmountField autoFocus={false} label="Plan a month" hint={hint} value={typed} onChange={setTyped} problem={tried ? planProblem ?? (choice && plan <= 0 ? "Type what it's to be a month." : undefined) : undefined} />
    </div>
  )
  return (
    <Form validationBehavior="aria" onSubmit={(e) => { e.preventDefault(); save() }}>
      <Heading slot="title">Add a category</Heading>
      {refused && <Problem text={refused} />}
      {choices.length > 0 && (
        <div className="fields one">
          <Picker
            label="Category" value={picked} onPick={setPicked}
            options={[{ id: newOne, name: "New category" }, ...(["Sharing a plan", "Under Bills and fixed", "Under Set aside"] as const).flatMap((under) => choices.filter((c) => c.under === under).map((c) => ({ id: c.category as string, name: c.path, under })))]}
          />
        </div>
      )}
      {choice ? (
        <>
          <p className="detail">{choice.note}</p>
          {isSharing && amount(months)}
        </>
      ) : (
        <>
          <div className="fields one">
            <TextField value={name} onChange={setName} autoFocus isInvalid={tried && problem !== undefined}><Label>Name</Label><Input className="input" placeholder="Pet care" /></TextField>
            <Picker
              label="Inside" value={parent ?? ownGroup} onPick={(id) => setParent(id === ownGroup ? undefined : id as CategoryId)}
              options={[{ id: ownGroup, name: "Nothing, it's a group of its own" }, ...groups.map((g) => ({ id: g.id as string, name: g.name }))]}
            />
          </div>
          {amount(`Optional. ${months}`)}
          {(name.trim() !== "" || tried) && problem !== undefined ? <p className="hint warn" role="status">{problem}</p> : goes && <p className="hint" role="status">{goes(name.trim() || "it")}</p>}
        </>
      )}
      <div className="buttons">
        {(!choice || isSharing) && <Button className="button" onPress={close}>Cancel</Button>}
        <Button className="button prominent" type="submit">{!choice ? "Add" : isSharing ? "Give it a plan" : "Done"}</Button>
      </div>
    </Form>
  )
}

export const AddCategory = (budgeting: Budgeting) => (
  <DialogTrigger>
    <Button className="link with-icon"><Plus />Add a category</Button>
    <Popover className="popover beside" placement="bottom start"><Dialog aria-label="Add a category">{({ close }) => <AddingCategory {...budgeting} close={close} />}</Dialog></Popover>
  </DialogTrigger>
)

// ── Covering ────────────────────────────────────────────────────────────────────────────────────────────────────────

const Covering = ({ b, close, household, row, session, today }: Budgeting & { readonly row: PlanRow; readonly close: () => void }) => {
  const { fresh } = useServices(), { act, refused } = useDoing(session, close), choices = coverChoices(b, row, today), [from, setFrom] = useState<string>(choices[0]!.from)
  const picked = choices.find((c) => c.from === from) ?? choices[0]!, { category } = row.node
  return (
    <Form onSubmit={(e) => { e.preventDefault(); act(cover(household, b, row, picked, fresh())) }}>
      <Heading slot="title">{category.name} is {whole(Money.negate(row.left))} over. Cover it from…</Heading>
      <p className="hint">Only categories with room are listed. Nothing new is made up: the money moves.</p>
      {refused && <Problem text={refused} />}
      <RadioGroup className="radios" aria-label="Cover it from" value={picked.from} onChange={setFrom}>
        {choices.map((c) => (
          <Radio key={c.from} className="radio" value={c.from}>
            <span className="what">{c.name}</span><span className="detail">{c.left === undefined ? `${whole(plannedIn(household.budget, category.id, nextMonth(b.month)))} planned` : `${whole(c.left)} left`}</span>
          </Radio>
        ))}
      </RadioGroup>
      <div className="buttons"><Button className="button" onPress={close}>Not now</Button><Button className="button prominent" type="submit">Cover {whole(picked.amount)}</Button></div>
    </Form>
  )
}

export const CoverIt = ({ row, ...budgeting }: Budgeting & { readonly row: PlanRow }) => (
  <DialogTrigger>
    <Button className="link" aria-label={`Cover it: ${row.node.category.name}`}>Cover it</Button>
    <Frame name={`Cover ${row.node.category.name}`}>{(close) => <Covering {...budgeting} row={row} close={close} />}</Frame>
  </DialogTrigger>
)

export const budgetingIn = (household: Household, session: Session, today: Day, month: Day): Budgeting => ({ household, session, today, b: budgetFor(household, today)(month) })
