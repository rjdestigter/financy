import { useMemo, useState } from "react"
import { Button, Dialog, Heading, Modal, Radio, RadioGroup } from "react-aria-components"
import { budgetToBuild, clearBudget, type CloseChoice, closeChoices, closeMonth, useBudget as usingBudget } from "../application/budget/planning.ts"
import { closeNote, sumOf } from "../application/budget/words.ts"
import { colourKey } from "../application/colour.ts"
import { type CloseTo, firstOpenMonth, monthOf, planRows } from "../contexts/budgeting/index.ts"
import { type CategoryId, type Cents, Days, Money } from "../shared-kernel/index.ts"
import { Result } from "effect"
import { AmountField, readAmount, Sheet } from "./amount-and-day.tsx"
import type { Budgeting } from "./budget-plan.tsx"
import { dotColour } from "./category-colour.ts"
import { send } from "./dealing.tsx"
import { showCents } from "./field-number.ts"
import { Problem } from "./problem.tsx"
import { useServices } from "./services.ts"

/* The budget's sheets: closing a month, building a budget, and clearing one. */

interface SheetProps extends Budgeting {
  readonly onClose: () => void
}
const whole = (c: Cents): string => Money.formatMoney(c, { decimals: false })

// ── Closing a month ─────────────────────────────────────────────────────────────────────────────────────────────────

const keyOf = (to: CloseTo): string => (to.kind === "room" ? "room" : `${to.kind} ${to.category}`)
const worthNaming = 2500, mostNamed = 3

export const CloseMonth = ({ b, household, onClose, session, today }: SheetProps) => {
  const { fresh } = useServices(), { left, month } = b, name = Days.monthName(month), into = Days.monthName(firstOpenMonth(household.budget, month))
  const choices = useMemo(() => closeChoices(household, month, left, today), [household, month, left, today]), [key, setKey] = useState(() => keyOf(choices[0]!.to)), [refused, setRefused] = useState<string>()
  const picked: CloseChoice = choices.find((c) => keyOf(c.to) === key) ?? choices[0]!, by = whole(Money.cents(Math.abs(left)))
  const off = planRows(b).filter((r) => r.isPlanned).map((r) => ({ id: r.node.category.id, name: r.node.category.name, under: Money.subtract(r.planned, r.spent) }))
    .filter((r) => Math.abs(r.under) >= worthNaming).toSorted((x, y) => Math.abs(y.under) - Math.abs(x.under)).slice(0, mostNamed)
  return (
    <Modal className="sheet wide" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog>
        <Heading slot="title">{name} is done</Heading>
        <p className="subtitle">You finished {by} {left < 0 ? "over" : "under"} plan</p>
        {refused && <Problem text={refused} />}
        {off.length > 0 && <dl className="glance">{off.map((o) => <div key={o.id}><dt>{o.name}</dt><dd>{whole(Money.cents(Math.abs(o.under)))} {o.under < 0 ? "over" : "under"}</dd></div>)}</dl>}
        <RadioGroup className="radios" aria-labelledby="where-to" value={keyOf(picked.to)} onChange={setKey}>
          <h3 id="where-to">{left < 0 ? `What should cover the ${by}?` : `Where should the ${by} go?`}</h3>
          {choices.map((c) => (
            <Radio key={keyOf(c.to)} className="radio" value={keyOf(c.to)}><span className="what">{c.name}<span className="detail">{closeNote(c, left, into)}</span></span></Radio>
          ))}
        </RadioGroup>
        <p className="hint">You can undo this from the banner.</p>
        <div className="buttons">
          <Button className="button" onPress={onClose}>Not now</Button>
          <Button
            className="button prominent"
            onPress={() => {
              const why = send(session, closeMonth(household, b, picked, fresh()))
              if (why === undefined) onClose()
              else setRefused(why)
            }}
          >
            Done
          </Button>
        </div>
      </Dialog>
    </Modal>
  )
}

// ── Building one ────────────────────────────────────────────────────────────────────────────────────────────────────

const cushion = "cushion"

export const BuildBudget = ({ b, household, onClose, session, today }: SheetProps) => {
  const { fresh } = useServices(), built = useMemo(() => budgetToBuild(household, b.month, today), [household, b.month, today]), colour = colourKey(household.ledger.categories)
  const [typed, setTyped] = useState<Readonly<Record<string, string>>>(() => Object.fromEntries([...built.suggestions.map((s) => [s.category.id, showCents(s.amount)]), [cushion, showCents(built.cushion)]]))
  const [tried, setTried] = useState(false), [refused, setRefused] = useState<string>()
  const read = (id: string) => {
    const it = readAmount(typed[id] ?? "")
    return "amount" in it && it.amount < 0 ? { problem: "A plan can't be less than $0." } : it
  }
  const amountOf = (id: string): Cents => {
    const it = read(id)
    return "amount" in it ? it.amount : Money.zero
  }
  const ids = [...built.suggestions.map((s) => s.category.id as string), cushion], total = Money.sum(ids.map(amountOf)), typical = Money.sum(built.suggestions.map((s) => s.amount)), open = Money.subtract(b.yoursToSpend, total)
  const [from, to] = [built.months[0], built.months.at(-1)], bills = b.nodes.filter((n) => n.section === "fixed" && (n.planned !== 0 || n.spent !== 0 || n.scheduled !== 0)).length
  const field = (id: string, label: string) => {
    const it = read(id)
    return <AmountField label={label} hidesLabel autoFocus={false} value={typed[id] ?? ""} onChange={(now) => setTyped({ ...typed, [id]: now })} problem={tried && "problem" in it ? it.problem : undefined} />
  }
  const save = () => {
    setTried(true)
    if (ids.some((id) => "problem" in read(id))) return
    const plans = built.suggestions.map((s) => ({ category: s.category.id, covers: s.covers, amount: amountOf(s.category.id) }))
    const why = send(session, usingBudget(household, plans, amountOf(cushion), b.month, today, fresh()))
    if (why === undefined) onClose()
    else setRefused(why)
  }
  return (
    <Sheet isWider title="Here's a budget from what you already spend" action="Use this budget" canSave={built.suggestions.length > 0} onSave={save} onClose={onClose}
      subtitle={`${from === undefined || to === undefined ? "Your statements don't cover a finished month yet, so there's nothing to suggest from."
        : from === to ? `From your ${Days.monthName(to)} statements.` : `From ${Days.monthName(from)} to ${Days.monthName(to)} in your statements.`} Only the day-to-day amounts need a look.`}
    >
      {refused && <Problem text={refused} />}
      <dl className="stats sum">{sumOf(b, today).map(({ label, value }) => <div key={label}><dt className="label">{label}</dt><dd className="figure">{whole(value)}</dd></div>)}</dl>
      <div className="build-notes">
        <p><strong>{bills} bills and fixed costs, {whole(b.fixed)} this month</strong><span className="detail">They plan themselves from your schedule, so there's nothing to set.</span></p>
        <p><strong>Set aside {whole(b.setAside)} this month</strong><span className="detail">{whole(b.savings)} already moves to savings. {whole(b.forLater)} a month goes to the costs that come once or twice a year.</span></p>
      </div>
      <h3>Day to day: check these</h3>
      <p className="subtitle">Suggested from your typical month</p>
      <table className="build">
        <thead><tr><th scope="col">Group</th><th scope="col">Typical month</th><th scope="col">Plan</th></tr></thead>
        <tbody>
          {built.suggestions.map(({ amount, category, covers }) => (
            <tr key={category.id}>
              <th scope="row"><span className="dot" style={{ background: dotColour(colour(category.id as CategoryId, false)) }} />{category.name}{covers.length > 1 && <span className="detail">{covers.length - 1} inside</span>}</th>
              <td>{whole(amount)}</td><td>{field(category.id, `Plan for ${category.name}`)}</td>
            </tr>
          ))}
          <tr><th scope="row"><span className="dot" style={{ background: "var(--faint)" }} />Cushion<span className="detail">for surprises</span></th><td className="mute">–</td><td>{field(cushion, "Plan for the cushion")}</td></tr>
        </tbody>
        <tfoot><tr><th scope="row">Day to day</th><td>{whole(typical)}</td><td className={open < 0 ? "warn" : ""}>{whole(total)}</td></tr></tfoot>
      </table>
      <p className={open < 0 ? "hint warn" : "hint"} role="status">
        {open < 0 ? `That's ${whole(Money.negate(open))} more than is yours to spend. Bring some plans down, or keep it and cover it as you go.`
          : open > 0 ? `${whole(open)} of what's yours to spend isn't planned. It stays in what's left.` : "Every dollar that's yours to spend has a plan."}
      </p>
      <p className="hint">Categories inside a group are planned as part of it. You can split a group into its categories any time.</p>
    </Sheet>
  )
}

// ── Clearing it ─────────────────────────────────────────────────────────────────────────────────────────────────────

export const ClearBudget = ({ household, onClose, session, today }: Omit<SheetProps, "b">) => {
  const clearing = useMemo(() => clearBudget(household, today, today), [household, today]), [refused, setRefused] = useState<string>()
  return (
    <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog role="alertdialog">
        <Heading slot="title">Clear your day-to-day plans?</Heading>
        <p className="subtitle">
          Every day-to-day plan goes back to nothing from {Days.monthName(monthOf(today))} on, months you planned on their own included. Categories, transactions, scheduled payments, bills, money set aside and plans for past
          months stay as they are.
        </p>
        {Result.isSuccess(clearing) && <p className="subtitle">{clearing.success.after}</p>}
        <p className="subtitle">Undo in the banner brings every plan back.</p>
        {refused && <Problem text={refused} />}
        <div className="buttons">
          <Button className="button" autoFocus onPress={onClose}>Cancel</Button>
          <Button
            className="button danger"
            onPress={() => {
              const why = send(session, Result.map(clearing, (c) => c.dealt))
              if (why === undefined) onClose()
              else setRefused(why)
            }}
          >
            Clear my budget
          </Button>
        </div>
      </Dialog>
    </Modal>
  )
}
