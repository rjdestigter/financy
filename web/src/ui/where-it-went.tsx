import { useSelector } from "@xstate/react"
import { type ReactNode, useEffect, useMemo, useRef, useState } from "react"
import { Button, Dialog, Heading, Modal, ToggleButton, ToggleButtonGroup } from "react-aria-components"
import type { GroupView } from "../application/account-view.ts"
import {
  accountsIn, type Against, againstName, amountWords, changeWords, columnWords, comparedWith, countWords, entriesOf, introWords, nameSoFar, outByPayee, periodName, periodOf, type Span, spans, totalsOf, trendOf, type WhereItWent, whereItWent
} from "../application/where-it-went.ts"
import { changeFrom, monthOf, type PeriodRow, type Side } from "../contexts/budgeting/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { type AccountId, type Day, Days, type RowId } from "../shared-kernel/index.ts"
import { DayField, fromDateValue, toDateValue } from "./amount-and-day.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { Chevron } from "./icons.tsx"
import { MoneyText } from "./money.tsx"
import { Picker } from "./picker.tsx"
import type { Session } from "./services.ts"
import { TrendChart } from "./trend-chart.tsx"
import { useSheet } from "./use-sheet.ts"
import { useKept } from "./kept.ts"

/* Looking back: what came in and went out over a period, against another. It changes nothing. */

const everyRow = (rows: ReadonlyArray<PeriodRow>): ReadonlyArray<PeriodRow> => rows.flatMap((r) => [r, ...everyRow(r.inside)])

interface Table {
  readonly w: WhereItWent
  readonly today: Day
  readonly side: Side
  /** The largest there is, which has a whole bar. */
  readonly largest: number
  readonly open: ReadonlySet<string>
  /** Something in it opens, so every name is after a space for that. */
  readonly hasFolds: boolean
  readonly onFold: (id: string) => void
  readonly onShow: (row: PeriodRow) => void
}

const Row = ({ depth = 0, row, ...table }: Table & { readonly row: PeriodRow; readonly depth?: number }) => {
  const { amount, before, id, inside, name, of } = row, { hasFolds, largest, onFold, onShow, open, side } = table, isOpen = open.has(id)
  return (
    <>
      <tr className={depth === 0 ? "top" : ""}>
        <th scope="row" style={{ paddingLeft: depth * 20 }}>
          <span className="row-name">
            {inside.length > 0
              ? <Button className={isOpen ? "fold open" : "fold"} aria-expanded={isOpen} aria-label={`What's inside ${name}`} onPress={() => onFold(id)}><Chevron /></Button> : hasFolds && <span className="fold" />}
            <Button className={of.kind === "notFiled" ? "open-list mute" : "open-list"} onPress={() => onShow(row)}>{name}</Button>
          </span>
        </th>
        <td className="bar" aria-hidden="true"><span><span style={{ width: `${(Math.max(amount, 0) / largest) * 100}%` }} /></span></td>
        <td>{amountWords(amount, side)}</td>
        {before !== undefined && <td className="then">{amountWords(before, side)}</td>}
        {before !== undefined && <td className="change">{changeWords(changeFrom(amount, before), side)}</td>}
      </tr>
      {isOpen && inside.map((r) => <Row key={r.id} {...table} row={r} depth={depth + 1} />)}
    </>
  )
}

const Rows = ({ first, rows, ...table }: Omit<Table, "hasFolds" | "largest"> & { readonly rows: ReadonlyArray<PeriodRow>; readonly first: string }) => {
  const { side, today, w: { against, period } } = table
  if (rows.length === 0) return <p className="none">{side === "in" ? "Nothing came in." : "Nothing went out."}</p>
  // Every level counts: a refund can leave a category smaller than one inside it.
  const largest = Math.max(1, ...everyRow(rows).map((r) => r.amount)), head = (words: ReadonlyArray<string>) => words.map((w) => <span key={w}>{w}</span>)
  return (
    <table className="went">
      <thead><tr><th scope="col">{first}</th><td className="bar" /><th scope="col">{head(columnWords(period, today))}</th>{against && <th scope="col">{head(columnWords(against, today))}</th>}{against && <th scope="col" className="change">Change</th>}</tr></thead>
      <tbody>{rows.map((r) => <Row key={r.id} {...table} largest={largest} hasFolds={rows.some((x) => x.inside.length > 0)} row={r} />)}</tbody>
    </table>
  )
}

/** What a row adds up, in the period or the one it's set against. */
const RowList = ({ household, onClose, onEdit, row, says, session, side, today, w: { account, against, period } }: Pick<Table, "side" | "today" | "w"> & {
  readonly household: Household; readonly session: Session; readonly says: ReactNode; readonly row: PeriodRow; readonly onClose: () => void; readonly onEdit: (row: RowId) => void
}) => {
  const [isThen, setThen] = useState(false), shown = isThen && against ? against : period
  const entries = useMemo(() => entriesOf(household, row, side, shown, account), [household, row, side, shown, account])
  const notice = useSelector(session, (s) => s.context.notice), told = useSelector(session, (s) => s.context.told), [atFirst] = useState({ notice, told }), list = useRef<HTMLElement>(null)
  // The one that was opened can be gone from here when its sheet closes.
  useEffect(() => whenFocusIsLost(() => list.current), [entries])
  const trend = useMemo(() => (side === "out" ? trendOf(household, row, shown, today, account) : undefined), [household, row, side, shown, today, account]), names = new Map(household.ledger.accounts.map((a) => [a.id, a.name]))
  return (
    <Modal className="sheet wide went-list" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog ref={list}>
        <Heading slot="title">{row.name}</Heading>
        <p className="subtitle" role="status">{countWords(entries, shown)}</p>
        {against && (
          <ToggleButtonGroup className="segments" aria-label="Period" selectionMode="single" disallowEmptySelection selectedKeys={[isThen ? "then" : "now"]} onSelectionChange={(keys) => setThen(keys.has("then"))}>
            <ToggleButton id="now">{periodName(period)}</ToggleButton><ToggleButton id="then">{periodName(against)}</ToggleButton>
          </ToggleButtonGroup>
        )}
        {trend && trend.months.length > 0 && <TrendChart trend={trend} />}
        {entries.length === 0 ? <p className="none">Nothing here in {periodName(shown)}.</p> : (
          <ul>
            {entries.map((e) => (
              <li key={e.key}>
                <Button onPress={() => onEdit(e.row)}>
                  <span className="when">{Days.mediumDate(e.day)}</span>
                  <span className="what"><span className="name">{e.line ?? e.payee}</span><span className="detail">{[...(e.line === undefined ? [] : [e.payee]), names.get(e.account)].join(" · ")}</span></span>
                  <MoneyText cents={e.amount} sign />
                </Button>
              </li>
            ))}
          </ul>
        )}
        <div className="buttons"><Button className="button prominent" onPress={onClose}>Done</Button></div>
        {/* What was done from here is said here: the window's own is out of reach under this. */}
        {(told !== atFirst.told || notice !== atFirst.notice) && says}
      </Dialog>
    </Modal>
  )
}

const everyAccount = "all"

export const WhereItWentScreen = ({ groups, household, onEdit, says, session, today }: {
  readonly household: Household; readonly session: Session; readonly today: Day
  /** The accounts as the sidebar has them. */
  readonly groups: ReadonlyArray<GroupView>
  readonly onEdit: (row: RowId) => void
  /** What just happened, with its Undo. */
  readonly says: ReactNode
}) => {
  const [span, setSpan] = useKept<Span>("went.span", "month"), [back, setBack] = useKept("went.back", 0), [chosen, setChosen] = useKept("went.chosen", { from: monthOf(today), to: today }), [wanted, setAgainst] = useKept<Against>("went.against", "before")
  const [picked, setPicked] = useKept<AccountId | undefined>("went.account", undefined), [byPayee, setByPayee] = useKept("went.byPayee", false), [open, setOpen] = useKept<ReadonlySet<string>>("went.open", new Set()), [shown, setShown] = useSheet<{ readonly row: PeriodRow; readonly side: Side }>(session)
  // An account that's gone since is every account.
  const account = household.ledger.accounts.find((a) => a.id === picked), against: Against = span === "year" && wanted === "yearBefore" ? "before" : wanted
  const w = useMemo(() => {
    const period = periodOf(span, { back, ...chosen }, today)
    return whereItWent(household, period, comparedWith(period, against), account?.id)
  }, [household, span, back, chosen, today, against, account?.id])
  const { period } = w, payees = useMemo(() => (byPayee ? outByPayee(household, w) : []), [byPayee, household, w])
  const accounts = useMemo(() => {
    const all = groups.flatMap((g) => g.accounts.map((a) => a.account)), listed = accountsIn(household, [w.period, ...(w.against ? [w.against] : [])], all)
    return all.filter((a) => a.id === account?.id || listed.includes(a))
  }, [groups, household, w, account?.id])
  const table = { w, today, open, onFold: (id: string) => setOpen((o) => new Set(o.has(id) ? [...o].filter((x) => x !== id) : [...o, id])) }
  const unit = span === "year" ? "year" : "month"
  return (
    <div className="went-screen">
      <header className="page-header">
        <div><h1>Where it went</h1><p className="subtitle" role="status">{nameSoFar(period, today)}</p></div>
        <div className="buttons-row">
          <Picker
            label="Show" hidesLabel value={span} options={spans}
            onPick={(s) => {
              setSpan(s)
              setBack(0)
            }}
          />
          {span === "chosen" && (
            <>
              <DayField label="From" value={toDateValue(chosen.from)} max={chosen.to} onChange={(d) => d && fromDateValue(d) <= chosen.to && setChosen({ ...chosen, from: fromDateValue(d) })} />
              <DayField label="To" value={toDateValue(chosen.to)} min={chosen.from} onChange={(d) => d && fromDateValue(d) >= chosen.from && setChosen({ ...chosen, to: fromDateValue(d) })} />
            </>
          )}
          {(span === "month" || span === "year") && (
            <>
              <Button className="button icon" aria-label={`Previous ${unit}`} onPress={() => setBack(back + 1)}><span className="back"><Chevron /></span></Button>
              <Button className="button icon" aria-label={`Next ${unit}`} isDisabled={back === 0} onPress={() => setBack(back - 1)}><Chevron /></Button>
            </>
          )}
          <Picker
            label="Compared with" hidesLabel value={against} onPick={setAgainst}
            options={(["before", ...(span === "year" ? [] : ["yearBefore" as const]), "nothing"] as const).map((id) => ({ id, name: againstName(period, id) }))}
          />
        </div>
      </header>
      <div className="intro">
        <p>{introWords(w, account?.name, today)}</p>
        <Picker
          label="Accounts" hidesLabel value={account?.id ?? everyAccount} options={[{ id: everyAccount, name: "All accounts" }, ...accounts.map(({ id, name }) => ({ id, name }))]}
          onPick={(id) => setPicked(id === everyAccount ? undefined : id as AccountId)}
        />
      </div>
      <dl className="stats sum">{totalsOf(w).map((f) => <div key={f.label}><dt className="label">{f.label}</dt><dd className="figure">{f.value}</dd>{f.note && <dd className="label">{f.note}</dd>}</div>)}</dl>
      <section aria-labelledby="went-out">
        <div className="section-title">
          <div>
            <h2 id="went-out">Where it went</h2>
            <p className="subtitle">{byPayee ? "Spending by who you paid, largest first. Money back, like a refund, comes off what you spent there." : "Spending by category, largest first. Money back, like a refund, comes off its category."}</p>
          </div>
          <ToggleButtonGroup className="segments" aria-label="Spending by" selectionMode="single" disallowEmptySelection selectedKeys={[byPayee ? "payee" : "category"]} onSelectionChange={(keys) => setByPayee(keys.has("payee"))}>
            <ToggleButton id="category">Category</ToggleButton><ToggleButton id="payee">Payee</ToggleButton>
          </ToggleButtonGroup>
        </div>
        <Rows {...table} side="out" first={byPayee ? "Payee" : "Category"} rows={byPayee ? payees : w.out} onShow={(row) => setShown({ row, side: "out" })} />
      </section>
      <section aria-labelledby="came-in">
        <h2 id="came-in">Where it came from</h2>
        <p className="subtitle">Pay and other money in. Moves between your own accounts aren't counted.</p>
        <Rows {...table} side="in" first="Category" rows={w.in} onShow={(row) => setShown({ row, side: "in" })} />
      </section>
      {shown && (
        <RowList
          {...shown} w={w} household={household} session={session} says={says} today={today} onClose={() => setShown(undefined)}
          onEdit={onEdit}
        />
      )}
    </div>
  )
}
