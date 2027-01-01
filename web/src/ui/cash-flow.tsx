import { Fragment, type ReactNode, useEffect, useMemo, useRef, useState } from "react"
import { Button, Checkbox, Header, Input, Menu, MenuItem, MenuSection, MenuTrigger, Popover, Separator, TextField, ToggleButton, ToggleButtonGroup } from "react-aria-components"
import {
  type AheadRow, type CashFlow, cashFlow, type CashFlowMonth, filterWords, isFilterOn, noFilter, type PastFilter, type PastRow, type Totals
} from "../application/cash-flow.ts"
import { openedFor, type Place } from "../application/places.ts"
import { spendingLines } from "../application/budget/forecast-lines.ts"
import type { Screen } from "../application/arrangement.ts"
import { outlook } from "../application/household-forecast.ts"
import { moveWithinDay } from "../application/day-order.ts"
import { fileUnder } from "../application/review.ts"
import { usualCategories } from "../application/usual-categories.ts"
import type { Household } from "../contexts/household/index.ts"
import { register, takesTypedIn } from "../contexts/ledger/index.ts"
import { type AccountId, type CategoryId, type Day, Days, Money, type RowId } from "../shared-kernel/index.ts"
import { categoryOptions, likelyFirst, nowhere } from "./category-options.ts"
import { dotColour } from "./category-colour.ts"
import { dealNow, MarkButton, RowMenu } from "./dealing.tsx"
import { startDrag, useDrops } from "./drops.ts"
import { Chevron, Grip, More } from "./icons.tsx"
import { MoneyText } from "./money.tsx"
import { inSections, noneNamed, Picker, Searched } from "./picker.tsx"
import { learnsRules } from "./learns-rules.ts"
import { type Session, useServices } from "./services.ts"
import { useTransactions } from "./transaction-sheet.tsx"
import { useKept } from "./kept.ts"

interface Dealing {
  readonly household: Household
  readonly session: Session
  readonly today: Day
}
/** What a recorded row can ask for. */
interface Asking {
  readonly onEdit: (row: RowId) => void
  readonly onDelete: (row: RowId) => void
  readonly onOpenDay: (day: Day) => void
}

const whole = (c: Parameters<typeof Money.formatMoney>[0]) => Money.formatMoney(c, { decimals: false })
const inAndOut = ({ moneyIn, moneyOut }: Totals): string => `${whole(moneyIn)} in · ${whole(moneyOut)} out`

// ── What to look at ─────────────────────────────────────────────────────────────────────────────────────────────────

const ahead = [
  { id: "30", name: "30 days", through: (t: Day) => Days.addDays(t, 30) }, { id: "60", name: "60 days", through: (t: Day) => Days.addDays(t, 60) },
  { id: "90", name: "90 days", through: (t: Day) => Days.addDays(t, 90) }, { id: "1y", name: "1 year", through: (t: Day) => Days.addMonths(t, 12) },
  { id: "5y", name: "5 years", through: (t: Day) => Days.addMonths(t, 60) }, { id: "10y", name: "10 years", through: (t: Day) => Days.addMonths(t, 120) },
  { id: "20y", name: "20 years", through: (t: Day) => Days.addMonths(t, 240) }
] as const
type Ahead = (typeof ahead)[number]["id"]

const longAgo = Days.day(1900, 1, 1)
const back = [
  { id: "30", name: "Last 30 days", says: "in the last 30 days", from: (t: Day) => Days.addDays(t, -30) },
  { id: "3m", name: "3 months", says: "in the last 3 months", from: (t: Day) => Days.addMonths(t, -3) },
  { id: "1y", name: "1 year", says: "in the last year", from: (t: Day) => Days.addMonths(t, -12) },
  { id: "all", name: "Everything", says: "so far", from: () => longAgo }
] as const
type Back = (typeof back)[number]["id"]

/** Tells what's beside it how tall it is, since words may wrap. */
const sizedAs = (name: string) => (e: HTMLElement | null) => {
  const around = e?.parentElement
  if (!e || !around) return undefined
  const sized = new ResizeObserver(() => around.style.setProperty(name, `${e.offsetHeight}px`))
  sized.observe(e)
  return () => {
    sized.disconnect()
    around.style.removeProperty(name)
  }
}

const sizedAsFiltered = sizedAs("--filtered")

const everyAccount = "all", anyCategory = "any"

const Filters = ({ categories, filter, onChange }: {
  readonly categories: CashFlow["categories"]; readonly filter: PastFilter; readonly onChange: (f: PastFilter) => void
}) => (
  <div className="controls" role="group" aria-label="Filters, for what's already happened">
    <Picker
      label="Category" hidesLabel searches value={filter.category ?? anyCategory}
      options={[{ id: anyCategory, name: "All categories" }, { id: "none", name: "No category" }, ...categories.map((c) => ({ id: c.id as string, name: c.name }))]}
      onPick={(id) => onChange({ ...filter, category: id === anyCategory ? undefined : id as CategoryId | "none" })}
    />
    <TextField aria-label="Payee" value={filter.payee} onChange={(payee) => onChange({ ...filter, payee })}><Input className="input" placeholder="Payee" /></TextField>
    <Picker
      label="Direction" hidesLabel value={filter.direction}
      options={[{ id: "both", name: "Money in and out" }, { id: "in", name: "Money in" }, { id: "out", name: "Money out" }]}
      onPick={(direction) => onChange({ ...filter, direction })}
    />
    {isFilterOn(filter) && <Button className="link" onPress={() => onChange(noFilter)}>Clear filters</Button>}
  </div>
)

// ── Rows ────────────────────────────────────────────────────────────────────────────────────────────────────────────

const Cells = ({ children, date, detail, name, row }: {
  readonly row: PastRow | AheadRow; readonly date: ReactNode; readonly name: ReactNode; readonly detail: ReactNode; readonly children: ReactNode
}) => (
  <>
    <td className="when">{date}</td>
    <td className="what">
      <div>
        <span className="dot" style={{ background: dotColour(row.colour) }} />
        <span className="words"><span className="name">{name}</span><span className={`detail${row.isWarning ? " warn" : ""}`}>{detail}</span></span>
      </div>
    </td>
    <td className="amount"><MoneyText cents={row.amount} sign /></td>
    <td className={`amount${row.isLow ? " low" : ""}`}>
      {row.kind === "past" && row.accountName !== undefined ? <span className="detail">{row.accountName}</span> : row.balance !== undefined && <MoneyText cents={row.balance} quiet />}
    </td>
    <td className="do">{children}</td>
  </>
)

/** Worked out once it's open. */
const CategoryMenu = ({ household, row, session, today }: Dealing & { readonly row: RowId }) => {
  const { fresh, preferences } = useServices(), options = useMemo(() => {
    const it = register(household.ledger).find((r) => r.row === row)
    return likelyFirst(categoryOptions(household, undefined).filter((o) => o.id !== nowhere), it ? usualCategories(household, it, today) : [])
  }, [household, row, today])
  return (
    <Searched label="Find a category">
      <Menu renderEmptyState={noneNamed} onAction={(id) => dealNow(session, fileUnder(household, row, id as CategoryId, fresh(), { learns: learnsRules(preferences) }))}>
        {inSections(options).map(([under, some]) => <MenuSection key={under ?? ""} {...(under === undefined ? { "aria-label": "Categories" } : {})}>{under !== undefined && <Header>{under}</Header>}{some.map((o) => <MenuItem key={o.id} id={o.id} textValue={o.name}>{o.name}</MenuItem>)}</MenuSection>)}
      </Menu>
    </Searched>
  )
}

const ChooseCategory = (props: Dealing & { readonly row: RowId }) => {
  return (
    <MenuTrigger>
      <Button className="link">Choose category</Button>
      <Popover className="popover list"><CategoryMenu {...props} /></Popover>
    </MenuTrigger>
  )
}

const Past = ({ dealing, onDelete, onEdit, onOpenDay, row }: Asking & { readonly row: PastRow; readonly dealing: Dealing }) => {
  const [open, setOpen] = useState(false)
  const id = row.row, when = Days.shortDate(row.day), { canMove } = row, { household, session } = dealing
  const move = (moved: RowId, to: RowId | -1 | 1) => {
    const dealt = moveWithinDay(household, moved, to)
    if (dealt) dealNow(session, dealt)
  }
  // Only those of its own day can be dropped on it.
  const kind = `transaction-${row.day}`
  const [isOver, dropped] = useDrops(canMove && id !== undefined ? [{ kind, onDropped: (from) => move(from as RowId, id) }] : [])
  return (
    <>
      <tr data-day={row.day} className={isOver ? "past over" : "past"} {...dropped}>
        <Cells
          row={row}
          date={canMove && id !== undefined
            ? (
              <>
                {when}
                <span
                  className="move-by" aria-hidden="true" title={`Drag to put ${when} in your bank's order`} draggable
                  onDragStart={(e) => {
                    const line = e.currentTarget.closest("tr")
                    if (line) e.dataTransfer.setDragImage(line, 0, line.offsetHeight / 2)
                    startDrag(e, kind, id)
                  }}
                >
                  <Grip />
                </span>
              </>
            )
            : when}
          name={id === undefined ? row.name : <Button className="open" onPress={() => onEdit(id)}>{row.name}</Button>}
          detail={
            <>
              {row.parts.length > 0 && (
                <Button className={`parts${open ? " open" : ""}`} aria-expanded={open} aria-label={`Parts of ${row.name}`} onPress={() => setOpen(!open)}><Chevron /></Button>
              )}
              {row.detail}{row.needsCategory && id !== undefined && <>{" "}<ChooseCategory {...dealing} row={id} /></>}
            </>
          }
        >
          {id !== undefined && (
            <MenuTrigger>
              <Button className="button icon plain" aria-label={`${row.name}, ${when}, ${Money.formatMoney(row.amount)}`}><More /></Button>
              <Popover placement="bottom end" className="popover">
                <Menu>
                  <MenuItem onAction={() => onEdit(id)}>{row.isImported ? "Edit description and category…" : "Edit…"}</MenuItem>
                  <MenuItem onAction={() => onOpenDay(row.day)}>Show {when} in Calendar</MenuItem>
                  {canMove && (
                    <>
                      <Separator className="separator" />
                      <MenuItem isDisabled={!canMove.up} onAction={() => move(id, -1)}>Move up within {when}</MenuItem>
                      <MenuItem isDisabled={!canMove.down} onAction={() => move(id, 1)}>Move down within {when}</MenuItem>
                    </>
                  )}
                  <Separator className="separator" />
                  <MenuItem onAction={() => onDelete(id)}>Delete…</MenuItem>
                </Menu>
              </Popover>
            </MenuTrigger>
          )}
        </Cells>
      </tr>
      {open && row.parts.map((p, i) => (
        <tr key={i} className="part">
          <td />
          <td className="what"><div><span className="words"><span>{p.name}</span>{p.category !== "" && p.category !== p.name && <span className="detail">{p.category}</span>}</span></div></td>
          <td className="amount"><MoneyText cents={p.amount} sign quiet /></td><td /><td />
        </tr>
      ))}
    </>
  )
}

/** One that's skipped changes no balance, so it's never what a day was opened for. */
const Expected = ({ dealing, isAsked, onOpenDay, row }: Pick<Asking, "onOpenDay"> & { readonly isAsked: boolean; readonly row: AheadRow; readonly dealing: Dealing }) => {
  const { mark } = row.choices
  return (
    <tr data-day={row.isSkipped ? undefined : row.day} className={`expected${row.isSkipped ? " skipped" : isAsked ? " asked" : ""}`}>
      <Cells row={row} date={Days.shortDate(row.day)} name={row.name} detail={row.detail}>
        {mark && (
          <MarkButton {...dealing} item={row.item} verb={mark} />
        )}
        <RowMenu coming={row} {...dealing} links={[{ name: `Show ${Days.shortDate(row.day)} in Calendar`, onOpen: () => onOpenDay(row.day) }]} />
      </Cells>
    </tr>
  )
}

// ── Months ──────────────────────────────────────────────────────────────────────────────────────────────────────────

const Month = ({ balance, beforeDue, dealing, isOpen, month, on, onToggle, showsAhead, ...asking }: Asking & {
  readonly month: CashFlowMonth; readonly isOpen: boolean; readonly onToggle: () => void; readonly dealing: Dealing
  readonly balance: CashFlow["balance"]; readonly beforeDue: CashFlow["beforeDue"]; readonly on: Day | undefined
  /** For one account: its balances, and what's still to come. */
  readonly showsAhead: boolean
}) => {
  const { closing, isFiltered, isNow, name, toCome, totals } = month
  return (
    <tbody aria-label={name} data-month={month.start}>
      <tr className="month">
        <th colSpan={2} scope="rowgroup">
          <Button aria-expanded={isOpen} className={isOpen ? "open" : ""} onPress={onToggle}>
            <Chevron /><span className="name">{name}</span>
            <span className="detail">{isFiltered && "Filtered: "}{inAndOut(totals)}{!isOpen && ` · ${totals.count} item${totals.count === 1 ? "" : "s"}`}</span>
          </Button>
        </th>
        <th className="amount">{isOpen ? "Amount" : <MoneyText cents={totals.net} sign quiet />}</th>
        <th className="amount">{isOpen ? (showsAhead ? "Balance" : "Account") : closing !== undefined && !isFiltered && <MoneyText cents={closing} quiet />}</th>
        <th className="do" />
      </tr>
      {isOpen && month.past.map((r) => <Past key={r.key} row={r} dealing={dealing} {...asking} />)}
      {isNow && (
        <tr className="today">
          <th colSpan={3} scope="row"><Button className="open" onPress={() => asking.onOpenDay(dealing.today)}>Today · {Days.shortDate(dealing.today)}</Button>
            {beforeDue !== undefined && <span className="detail">{Money.formatMoney(beforeDue)} before what's due and not recorded yet</span>}
          </th>
          <td className="amount">{balance !== undefined && Money.formatMoney(balance)}</td><td />
        </tr>
      )}
      {isNow && toCome && <tr className="to-come"><td colSpan={5} className="detail">Still to come this month, not filtered: {inAndOut(toCome)}</td></tr>}
      {/* Two alike on one day have the same key. */}
      {isOpen && month.ahead.map((r, i) => <Expected key={`${r.key}|${i}`} isAsked={r.day === on} row={r} dealing={dealing} onOpenDay={asking.onOpenDay} />)}
    </tbody>
  )
}

// ── The screen ──────────────────────────────────────────────────────────────────────────────────────────────────────

export const CashFlowScreen = ({ account, onOpen, onOpenDay, onPickAccount, at: place, onUpdateBalance, wasHere, ...dealing }: Dealing & {
  /** Every account without. */
  readonly account: AccountId | undefined
  /** With the day or month to open at, rather than today, and what to filter its past to. */
  readonly at: Place
  /** It was open before, and is as far down as it was left. */
  readonly wasHere: boolean
  readonly onPickAccount: (id: AccountId | undefined) => void
  readonly onUpdateBalance: () => void
  readonly onOpenDay: (day: Day) => void
  readonly onOpen: (screen: Screen) => void
}) => {
  const { household, today } = dealing
  const own = `cashFlow.${account ?? "all"}`
  const [range, setRange] = useKept<Ahead>(`${own}.ahead`, "60")
  const [since, setSince] = useKept<Back>(`${own}.back`, "30")
  const [showsTransfers, setShowsTransfers] = useKept(`${own}.transfers`, true)
  // Each category it was opened for has its own, so that Back finds the one before.
  const opened = openedFor(place), [filter, setFilter] = useKept(`${own}.filter ${opened ?? ""}`, noFilter)
  // Months opened or closed by hand. The rest are as they start: up to next month open.
  const [toggled, setToggled] = useKept<ReadonlyMap<Day, boolean>>(`${own}.months`, new Map())
  const { onDelete, onEdit, onRecord, sheet } = useTransactions(dealing, account)
  const { category, looking, on = looking?.day } = place
  // A day further off than was last looked at is brought in, and its month is open. What's filtered is all of it, ever.
  const [asked, setAsked] = useState<Place>()
  if (place !== asked) {
    setAsked(place)
    if (!wasHere && (category !== undefined || looking)) {
      setFilter(opened === undefined ? noFilter : { ...noFilter, category: opened })
      setShowsTransfers(true)
    }
    if (!wasHere && opened !== undefined) setSince("all")
    if (on !== undefined && !wasHere) {
      // What it's for may be a transfer, such as a card's payment.
      setShowsTransfers(true)
      // With the month before it early in one, since what brings a balance down is in the days before.
      const of = Days.addDays(on, 1 - Days.civil(on).day), opens = looking || on - of > 7 ? [of] : [Days.addMonths(of, -1), of]
      const first = Math.min(on, opens[0]!)
      if (opened === undefined && back.find((b) => b.id === since)!.from(today) > first) setSince((back.find((b) => b.from(today) <= first) ?? back.at(-1)!).id)
      if (ahead.find((a) => a.id === range)!.through(today) < on) setRange((ahead.find((a) => a.through(today) >= on) ?? ahead.at(-1)!).id)
      setToggled((now) => new Map([...now, ...opens.map((m) => [m, true] as const)]))
    }
  }
  const span = back.find((b) => b.id === since)!
  const view = useMemo(() => cashFlow(household, {
    account, filter, showsTransfers, from: span.from(today), through: ahead.find((a) => a.id === range)!.through(today), month: looking?.day
  }, today), [household, account, filter, showsTransfers, span, range, looking?.day, today])

  const nextMonth = Days.addMonths(Days.addDays(today, 1 - Days.civil(today).day), 1)
  const isOpen = (m: CashFlowMonth): boolean => toggled.get(m.start) ?? m.start <= nextMonth
  const areAllOpen = view.months.every(isOpen)
  const setAll = (open: boolean) => setToggled(new Map(view.months.map((m) => [m.start, open])))

  const list = useRef<HTMLDivElement>(null)
  // The list opens at today, a fifth of the way down.
  useEffect(() => {
    if (wasHere) return
    const at = on === undefined ? undefined : looking ? list.current?.querySelector(`tbody[data-month="${on}"]`)
      : [...list.current?.querySelectorAll<HTMLElement>("tr[data-day]") ?? []].findLast((r) => Number(r.dataset["day"]) <= on)
    // What brings it there is in the days before, so there's more of those.
    const part = !at ? 5 : looking ? 8 : 2, row = at ?? list.current?.querySelector("tr.today"), page = list.current?.closest("main")
    if (row && page) page.scrollTop = Math.max(0, row.getBoundingClientRect().top - page.getBoundingClientRect().top + page.scrollTop - page.clientHeight / part)
    // On a phone it's the whole page that scrolls, with the toolbar and the month's name staying at its top.
    const over = [page?.querySelector<HTMLElement>(".toolbar"), row?.closest("tbody")?.querySelector<HTMLElement>("tr.month")].reduce((sum, e) => sum + (e?.offsetHeight ?? 0), 0)
    if (row) scrollTo(0, row.getBoundingClientRect().top + scrollY - Math.max(innerHeight / part, over))
  }, [place])

  const name = view.account?.name, budgetAccount = outlook(household, today).dayToDay?.account
  const isSpentFrom = view.account !== undefined && (view.account.kind === "chequing" || view.account.kind === "creditCard" || view.account.id === budgetAccount)
  const spending = useMemo(() => (isSpentFrom ? spendingLines(household, today) : []), [household, today, isSpentFrom])
  const nothingPast = view.months.every((m) => m.past.length === 0), nothingAhead = view.months.every((m) => m.ahead.length === 0)

  return (
    <>
      <header className="page-header">
        <div>
          <h1>Cash flow</h1>
          <p className="subtitle">{name ?? "All accounts"}</p>
        </div>
        <div className="buttons-row">
          {view.account && <Button className="button" onPress={onUpdateBalance}>Update balance…</Button>}
          {household.ledger.accounts.some(takesTypedIn) && (
            <Button className="button prominent" onPress={() => onRecord()}>Record a transaction…</Button>
          )}
        </div>
      </header>
      <div className="controls">
        <Picker
          label="Account" hidesLabel value={account ?? everyAccount} onPick={(id) => onPickAccount(id === everyAccount ? undefined : id as AccountId)}
          options={[
            { id: everyAccount, name: "All accounts" },
            // What's owed on a mortgage follows its own schedule. One opened from the sidebar is still named.
            ...household.ledger.accounts.filter((a) => a.kind !== "mortgage" || a.id === account).map((a) => ({ id: a.id as string, name: a.name }))
          ]}
        />
        {view.account && (
          <ToggleButtonGroup
            className="segments" aria-label="How far ahead" selectionMode="single" disallowEmptySelection selectedKeys={[range]}
            onSelectionChange={(keys) => setRange((now) => ahead.find((a) => keys.has(a.id))?.id ?? now)}
          >
            {ahead.map((a) => <ToggleButton key={a.id} id={a.id}>{a.name}</ToggleButton>)}
          </ToggleButtonGroup>
        )}
        <span className="together">
          <Button className="link" onPress={() => setAll(!areAllOpen)}>{areAllOpen ? "Collapse all" : "Expand all"}</Button>
          <Checkbox className="checkbox" isSelected={showsTransfers} onChange={setShowsTransfers}><span className="box" aria-hidden="true" />Show transfers</Checkbox>
        </span>
      </div>
      <Filters categories={view.categories} filter={filter} onChange={setFilter} />
      {view.stats.length > 0 && (
        <dl className="stats" title="Transfers between your own accounts aren't in Coming in or Going out.">
          {view.stats.map((s, i) => (
            <div key={s.label} className={`${i === 0 ? "hero" : ""}${s.isWarning ? " low" : ""}`}>
              <dt className="label">{s.label}</dt><dd className="figure">{i === 0 ? Money.formatMoney(s.value) : whole(s.value)}</dd>
              {s.note && <dd className="label">{s.note}</dd>}
            </div>
          ))}
        </dl>
      )}
      {spending.length > 0 && (
        <div className="where-from">
          {spending.map(({ isWarning, opens, text }) => (
            <p key={text} className={isWarning ? "hero-line warn" : "hero-line"}>{text}{opens && <>{" "}<Button className="link" onPress={() => onOpen(opens.screen)}>{opens.name}</Button></>}</p>
          ))}
        </div>
      )}
      {!view.account && <p className="note">What's already happened in every account, together. Pick one account to see its balance and what's coming.</p>}
      {view.notCounted.length > 0 && <p className="hint note">Not counted yet: {new Intl.ListFormat("en").format(view.notCounted)}.</p>}
      {view.shortDays[0] !== undefined && (
        <p className="detail warn note">On {Days.mediumDate(view.shortDays[0])} something is due that none of your accounts can pay, so it's left out.</p>
      )}
      <div className="how-far">
        <span className="detail">
          {since !== "all" && `Showing from ${Days.mediumDate(span.from(today))}.`}
          {view.older && ` ${view.older.count.toLocaleString("en")} older transaction${view.older.count === 1 ? "" : "s"}, back to ${Days.mediumDate(view.older.since)}.`}
        </span>
        {(view.older || since !== "30") && back.filter((b) => b.id !== since).map((b) => (
          <Button key={b.id} className="link" onPress={() => setSince(b.id)}>{b.name}</Button>
        ))}
      </div>
      {nothingPast && (
        <p className="none">
          {view.isFiltered ? `Nothing ${span.says} matches these filters. ` : `Nothing for ${name ?? "any account"} ${span.says}.`}
          {view.isFiltered && <Button className="link" onPress={() => setFilter(noFilter)}>Clear filters</Button>}
        </p>
      )}
      {(view.isFiltered || !showsTransfers) && (
        <p className="filtered" ref={sizedAsFiltered}>
          <span>{view.isFiltered && <>Filtered to what's {filterWords(filter, view.categories)}. What's coming isn't filtered.</>}{!showsTransfers && " Transfers are hidden."}</span>{" "}
          <Button className="link" onPress={() => { setFilter(noFilter); setShowsTransfers(true) }}>Show everything</Button>
        </p>
      )}
      <div ref={list}>
        <table className="register flow" aria-label="What happened, and what's coming">
          {view.months.map((m) => (
            <Fragment key={m.start}>
              <Month
                month={m} isOpen={isOpen(m)} onToggle={() => setToggled((now) => new Map(now).set(m.start, !isOpen(m)))} dealing={dealing}
                balance={view.balance} beforeDue={view.beforeDue} on={place.on} showsAhead={view.account !== undefined} onEdit={onEdit} onDelete={onDelete} onOpenDay={onOpenDay}
              />
            </Fragment>
          ))}
        </table>
      </div>
      {view.account && nothingAhead && <p className="none">Nothing scheduled for {name} in this period.</p>}
      {sheet}
    </>
  )
}
