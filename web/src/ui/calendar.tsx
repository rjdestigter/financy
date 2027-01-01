import { type DateValue, getDayOfWeek } from "@internationalized/date"
import { useEffect, useMemo, useRef, useState } from "react"
import {
  Button, Calendar, CalendarCell, CalendarGrid, Checkbox, Dialog, DialogTrigger, Menu, MenuItem, MenuTrigger, Popover, Separator, ToggleButton, ToggleButtonGroup, Tooltip, TooltipTrigger, useLocale
} from "react-aria-components"
import { lastDayAhead } from "../application/looking-ahead.ts"
import {
  type AccountOver, canStepOn, type DayOver, type Movement, type Period, period, type Span, spanAround, stepped, titleOf, whereItIs
} from "../application/period.ts"
import type { Household } from "../contexts/household/index.ts"
import { retireDay } from "../contexts/retirement/index.ts"
import { type AccountId, type Cents, type Day, Days, Money, type RowId } from "../shared-kernel/index.ts"
import { DayField, fromDateValue, toDateValue } from "./amount-and-day.tsx"
import { dotColour } from "./category-colour.ts"
import { type Link, RowMenu } from "./dealing.tsx"
import { Chevron, Month, More, Payday, Warning } from "./icons.tsx"
import { MoneyText } from "./money.tsx"
import { useOpenScheduled } from "./open-scheduled.ts"
import { Picker } from "./picker.tsx"
import type { Session } from "./services.ts"
import { useTransactions } from "./transaction-sheet.tsx"
import { isApple, isCommandKey } from "./use-commands.ts"
import { useKept } from "./kept.ts"
import { relativeDay, relativeDayInline } from "../application/relative-day.ts"

/* A day, a week or a month at a glance, past or ahead. */

interface Dealing {
  readonly household: Household
  readonly session: Session
  readonly today: Day
}
interface Looking {
  readonly day: Day
  readonly span: Span
  readonly onLook: (day: Day, span?: Span) => void
}

const whole = (c: Cents) => Money.formatMoney(c, { decimals: false })
const spans = [{ id: "day", name: "Day" }, { id: "week", name: "Week" }, { id: "month", name: "Month" }] as const

/** The day weeks start on where the person is: 1 for Monday to 7 for Sunday. */
const useFirstWeekday = (): Days.Weekday => {
  const { locale } = useLocale()
  return useMemo(() => {
    const monday = Days.day(2024, 1, 1)
    return ([1, 2, 3, 4, 5, 6, 7] as const).find((n) => getDayOfWeek(toDateValue(Days.addDays(monday, n - 1)), locale) === 0) ?? 7
  }, [locale])
}

// ── Picking a date ──────────────────────────────────────────────────────────────────────────────────────────────────

const firstOf = (h: Household, today: Day): Day => h.ledger.entries.reduce((so, e) => Days.earliest(so, e.day), today)
const jumps = [[1, "1 month"], [3, "3 months"], [6, "6 months"], [12, "1 year"], [60, "5 years"], [120, "10 years"]] as const

/** A date, however far: from the menus, typed, from the month, or so long after today. */
const PickDate = ({ day, household, last, onPick, today }: {
  readonly household: Household; readonly today: Day; readonly day: Day; readonly last: Day
  readonly onPick: (day: Day, isDone: boolean) => void
}) => {
  const { date, month, year } = { ...Days.civil(day), date: Days.civil(day).day }
  const pick = (to: Day, isDone = true) => onPick(Days.earliest(to, last), isDone)
  // What's typed so far, until it's a whole date. It follows the day when that changes in another way.
  const [typed, setTyped] = useState<{ readonly on: DateValue | null; readonly to: Day; readonly seen: Day }>({ on: toDateValue(day), to: day, seen: day })
  if (typed.seen !== day) setTyped({ on: typed.to === day ? typed.on : toDateValue(day), to: day, seen: day })
  const from = Math.min(Days.civil(firstOf(household, today)).year, Days.civil(today).year - 1, year)
  const years = Array.from({ length: Math.max(Days.civil(last).year, year) - from + 1 }, (_, i) => String(from + i))
  const retiring = household.retirement && retireDay(household.retirement)
  return (
    <div className="pick-date">
      <div className="pick-row">
        <Picker
          label="Month" hidesLabel value={String(month)} onPick={(m) => pick(Days.clampedDay(year, Number(m), date), false)}
          options={Array.from({ length: 12 }, (_, i) => ({ id: String(i + 1), name: Days.monthName(Days.day(2000, i + 1, 1)) }))}
        />
        <Picker label="Year" hidesLabel value={String(year)} options={years.map((y) => ({ id: y, name: y }))} onPick={(y) => pick(Days.clampedDay(Number(y), month, date), false)} />
      </div>
      <DayField
        label="Date" value={typed.on} max={last}
        onChange={(on) => {
          const to = on && on.year >= 1900 ? Days.earliest(fromDateValue(on), last) : day
          setTyped({ ...typed, on, to })
          if (to !== day) onPick(to, false)
        }}
      />
      <Calendar
        aria-label="Date" value={toDateValue(day)} maxValue={toDateValue(last)} focusedValue={toDateValue(day)}
        onFocusChange={(d) => d && pick(fromDateValue(d), false)} onChange={(d) => pick(fromDateValue(d))}
      >
        <CalendarGrid weekdayStyle="short">{(d) => <CalendarCell date={d} />}</CalendarGrid>
      </Calendar>
      <p className="hint">Jump ahead from today</p>
      <div className="jumps">
        {jumps.map(([months, name]) => <Button key={months} className="button" onPress={() => pick(Days.addMonths(today, months))}>{name}</Button>)}
      </div>
      <div className="links">
        {retiring !== undefined && retiring > today && retiring <= last && (
          <Button className="link" onPress={() => pick(retiring)}>When you retire, {Days.monthYear(retiring)}</Button>
        )}
        <Button className="link" onPress={() => pick(last)}>{Days.civil(last).year - Days.civil(today).year} years, {Days.monthYear(last)}</Button>
        <Button className="link" onPress={() => pick(today)}>Today</Button>
      </div>
    </div>
  )
}

const Header = ({ day, firstWeekday, household, onLook, span, today }: Looking & Omit<Dealing, "session"> & { readonly firstWeekday: Days.Weekday }) => {
  const [picking, setPicking] = useState(false)
  const last = lastDayAhead(household, today)
  const { end, start } = spanAround(span, day, firstWeekday)
  const isNow = span === "day" ? day === today : start <= today && today <= end
  const canGoOn = canStepOn(span, day, last, firstWeekday)
  const step = (by: 1 | -1) => onLook(stepped(span, day, by, last))

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (!isCommandKey(e) || e.shiftKey || e.altKey || document.querySelector("[role=dialog], [role=alertdialog], [role=menu]")) return
      const keys: Readonly<Record<string, () => void>> = { // On a Mac these go Back and Forward.
        ...(isApple ? {} : { "[": () => step(-1), "]": () => canGoOn && step(1) }), t: () => onLook(today) }
      const go = keys[e.key]
      if (!go) return
      e.preventDefault()
      go()
    }
    addEventListener("keydown", onKey)
    return () => removeEventListener("keydown", onKey)
  })

  return (
    <header className="page-header">
      <div>
        <h1 className="hero" tabIndex={-1}>{titleOf(span, day, today, firstWeekday)}</h1>
        <p className="subtitle">{whereItIs(span, day, today, firstWeekday, last)}</p>
      </div>
      <div className="buttons-row">
        <ToggleButtonGroup
          className="segments" aria-label="Show" selectionMode="single" disallowEmptySelection selectedKeys={[span]}
          onSelectionChange={(keys) => {
            const to = spans.find((s) => keys.has(s.id))
            if (to) onLook(day, to.id)
          }}
        >
          {spans.map((s) => <ToggleButton key={s.id} id={s.id}>{s.name}</ToggleButton>)}
        </ToggleButtonGroup>
        <Button className="button icon back" aria-label={`Previous ${span}`} onPress={() => step(-1)}><Chevron /></Button>
        <Button className="button" isDisabled={isNow} onPress={() => onLook(today)}>Today</Button>
        <Button className="button icon" aria-label={`Next ${span}`} isDisabled={!canGoOn} onPress={() => step(1)}><Chevron /></Button>
        <DialogTrigger isOpen={picking} onOpenChange={setPicking}>
          <Button className="button icon" aria-label="Pick a date"><Month /></Button>
          <Popover placement="bottom end" className="popover">
            <Dialog aria-label="Pick a date">
              <PickDate
                household={household} today={today} day={Days.earliest(day, last)} last={last}
                onPick={(to, isDone) => {
                  onLook(to)
                  if (isDone) setPicking(false)
                }}
              />
            </Dialog>
          </Popover>
        </DialogTrigger>
      </div>
    </header>
  )
}

// ── Days ────────────────────────────────────────────────────────────────────────────────────────────────────────────

const Tile = ({ isChosen, isSmall, onPick, over: { cash, count, day, hasPay, isAllTransfers, isLow, moneyIn, moneyOut }, today }: {
  readonly over: DayOver; readonly today: Day; readonly isChosen: boolean
  /** In a month's grid, whose columns say the weekday. */
  readonly isSmall: boolean
  readonly onPick: () => void
}) => {
  const isToday = day === today, isQuiet = moneyIn === 0 && moneyOut === 0
  return (
    <Button
      className={`tile${isSmall ? " small" : ""}${isToday ? " now" : ""}${day > today ? " ahead" : ""}${isChosen ? " chosen" : ""}`}
      aria-label={[
        `${Days.shortDate(day)}, ${Days.civil(day).year}`, ...(isToday ? ["today"] : []), `${whole(moneyIn)} in`, `${whole(moneyOut)} out`, ...(hasPay ? ["payday"] : []),
        ...(cash === undefined ? [] : [`${whole(cash)} at the end of the day`]), ...(isLow ? ["an account ends it below its alert"] : [])
      ].join(", ")}
      {...(isChosen ? { "aria-current": "date" as const } : {})}
      onPress={onPick}
    >
      <span className="top">
        <span className="weekday">{isToday ? "Today" : isSmall ? "" : Days.weekdayNames[Days.weekday(day) - 1]}</span>
        {hasPay && <span className="payday"><Payday /></span>}
      </span>
      <span className="date">{Days.civil(day).day}</span>
      {moneyIn > 0 && <span className="in">+{Money.compactMoney(moneyIn)}</span>}
      {moneyOut > 0 && <span>−{Money.compactMoney(moneyOut)}</span>}
      {isQuiet && (count > 0 || !isSmall) && <span className="quiet">{count === 0 ? "Quiet" : isAllTransfers ? "Transfers" : `${count} item${count === 1 ? "" : "s"}`}</span>}
      {cash !== undefined && <span className={isLow ? "cash low" : "cash"}>{Money.compactMoney(cash)}</span>}
    </Button>
  )
}

const DaysOver = ({ chosen, days, firstWeekday, isMonth, onPick, today }: {
  readonly days: ReadonlyArray<DayOver>; readonly today: Day; readonly chosen: Day | undefined; readonly isMonth: boolean
  readonly firstWeekday: Days.Weekday; readonly onPick: (day: Day) => void
}) => (
  <div className={isMonth ? "tiles month" : "tiles"} role="group" aria-label="Days">
    {isMonth && Array.from({ length: 7 }, (_, i) => <span key={i} className="column">{Days.weekdayNames[(firstWeekday - 1 + i) % 7]}</span>)}
    {days.map((over, i) => (
      <div key={over.day} style={isMonth && i === 0 ? { gridColumnStart: ((Days.weekday(over.day) - firstWeekday + 7) % 7) + 1 } : {}}>
        <Tile over={over} today={today} isSmall={isMonth} isChosen={over.day === chosen} onPick={() => onPick(over.day)} />
      </div>
    ))}
  </div>
)

// ── Notes and figures ───────────────────────────────────────────────────────────────────────────────────────────────

const Lows = ({ lows, onOpenAccount, today }: { readonly lows: Period["lows"]; readonly today: Day; readonly onOpenAccount: (id: AccountId) => void }) =>
  lows.length > 0 && (
    <div className="problem">
      <Warning />
      <div>
        {lows.map(({ account, balance, day }) => (
          <p key={account.id}>
            {account.name} is at {whole(balance)} {relativeDayInline(day, today)}, {balance < 0 ? "below zero" : `below your ${whole(account.lowBalanceAlert ?? Money.zero)} alert`}.{" "}
            <Button className="link" aria-label={`Open Cash flow for ${account.name}`} onPress={() => onOpenAccount(account.id)}>Open Cash flow</Button>
          </p>
        ))}
      </div>
    </div>
  )

const Figures = ({ over: { cash, moneyIn, moneyOut, netWorth }, span }: { readonly over: Period; readonly span: Span }) => {
  const change = ({ closing, opening }: Period["cash"]) => {
    if (closing === undefined || opening === undefined) return null
    const by = Money.subtract(closing, opening)
    return <dd className="label">{by === 0 ? "No change" : `${Money.formatMoney(by, { sign: true, decimals: false })} ${span === "day" ? "on the day" : `over the ${span}`}`}</dd>
  }
  return (
    <>
      <dl className="stats">
        {cash.closing !== undefined && (
          <div className={cash.closing < 0 ? "low" : ""}><dt className="label">Cash at end of {span}</dt><dd className="figure">{whole(cash.closing)}</dd>{change(cash)}</div>
        )}
        <div className={moneyIn > 0 ? "in" : ""}><dt className="label">Money in</dt><dd className="figure">{whole(moneyIn)}</dd></div>
        <div><dt className="label">Money out</dt><dd className="figure">{whole(moneyOut)}</dd></div>
        {netWorth.closing !== undefined && <div><dt className="label">Net worth</dt><dd className="figure">{whole(netWorth.closing)}</dd>{change(netWorth)}</div>}
      </dl>
      <p className="hint">Investment growth and transfers between your own accounts aren't in Money in or Money out, except what's filed under a category, such as a loan payment.</p>
    </>
  )
}

// ── What moved ──────────────────────────────────────────────────────────────────────────────────────────────────────

const statusWords = { recorded: "Gone through", corrected: "Set by hand", arrived: "Gone through", expected: "Expected", skipped: "Skipped" } as const

/** Where a movement comes from, to look at or change it there. */
const useSource = (m: Movement, onEdit: (row: RowId) => void, onOpenAccount: (id: AccountId) => void): () => void => {
  const openScheduled = useOpenScheduled(), source = m.kind === "expected" || m.kind === "skipped" ? m.item.source : undefined
  return () => m.kind === "recorded" ? onEdit(m.row) : source?.kind === "scheduled" ? openScheduled(source.item) : onOpenAccount(source?.kind === "cardPayment" ? source.card : m.account)
}

const Row = ({ dealing, m, onDelete, onEdit, onOpenAccount }: {
  readonly m: Movement; readonly dealing: Dealing
  readonly onEdit: (row: RowId) => void; readonly onDelete: (row: RowId) => void; readonly onOpenAccount: (id: AccountId) => void
}) => {
  const ahead = m.kind === "expected" || m.kind === "skipped" ? m : undefined, isSkipped = m.kind === "skipped"
  const account = dealing.household.ledger.accounts.find((a) => a.id === m.account)
  const open = useSource(m, onEdit, onOpenAccount)
  const links: ReadonlyArray<Link> = account ? [{ name: `Show ${account.name} in Cash flow`, onOpen: () => onOpenAccount(account.id) }] : []
  return (
    <li className={isSkipped ? "skipped" : ""}>
      <span className={`status ${ahead?.item.isEstimate ? "estimate" : m.kind}`} role="img" aria-label={ahead?.item.isEstimate && !isSkipped ? "Estimate" : statusWords[m.kind]} />
      <span className="dot" style={{ background: dotColour(m.colour) }} />
      <span className="what">
        <Button className="open name" onPress={open}>{m.name}</Button>
        <span className={ahead?.item.isLate ? "detail warn" : "detail"}>{m.detail}</span>
      </span>
      {m.isPay && <span className="chip accent">Pay</span>}
      {isSkipped && <span className="chip">Skipped</span>}
      <MoneyText cents={m.amount} sign quiet={m.counted.length === 0} />
      {ahead
        ? <RowMenu coming={{ ...ahead, isSkipped }} {...dealing} links={links} />
        : <RecordedMenu m={m} links={links} onEdit={onEdit} onDelete={onDelete} />}
    </li>
  )
}

const RecordedMenu = ({ links, m, onDelete, onEdit }: {
  readonly m: Movement; readonly links: ReadonlyArray<Link>; readonly onEdit: (row: RowId) => void; readonly onDelete: (row: RowId) => void
}) => (
  <MenuTrigger>
    <Button className="button icon plain" aria-label={`${m.name}, ${Days.shortDate(m.day)}, ${Money.formatMoney(m.amount)}`}><More /></Button>
    <Popover placement="bottom end" className="popover">
      <Menu>
        {m.kind === "recorded" && <MenuItem onAction={() => onEdit(m.row)}>{m.isImported ? "Edit description and category…" : "Edit…"}</MenuItem>}
        {links.map((l) => <MenuItem key={l.name} onAction={l.onOpen}>{l.name}</MenuItem>)}
        {m.kind === "recorded" && <Separator className="separator" />}
        {m.kind === "recorded" && <MenuItem onAction={() => onDelete(m.row)}>Delete…</MenuItem>}
      </Menu>
    </Popover>
  </MenuTrigger>
)

const nothing = ({ forecastEnds, start, when }: Period, span: Span, today: Day): string => {
  if (forecastEnds !== undefined && start > forecastEnds) return "The forecast doesn't go this far."
  const at = span === "day" ? relativeDayInline(start, today) : span === "week" ? (when === "now" ? "this week" : "that week") : `in ${Days.monthName(start)}`
  return when === "past" ? `Nothing in your statements ${at}.` : when === "ahead" ? `Nothing expected ${at}.` : `Nothing has gone through or is expected ${at}.`
}

const WhatMoved = ({ dealing, onOpenAccount, onOpenDay, over, span }: {
  readonly span: Span; readonly onOpenDay: (day: Day) => void
  readonly over: Period; readonly dealing: Dealing; readonly onOpenAccount: (id: AccountId) => void
}) => {
  const { today } = dealing
  const [showsTransfers, setShowsTransfers] = useKept("calendar.transfers", true)
  const { onDelete, onEdit, sheet } = useTransactions(dealing)
  const shown = over.movements.filter((m) => showsTransfers || !m.isTransfer)
  const count = shown.filter((m) => m.kind !== "skipped").length, hidden = over.movements.length - shown.length
  const title = over.when === "past" ? "What happened" : over.when === "ahead" ? "What's expected" : span === "day" ? "Today" : `This ${span}`
  const rows = (all: ReadonlyArray<Movement>) => (
    // Two alike on one day have the same key.
    <ul className="rows">{all.map((m, i) => <Row key={`${m.key}|${i}`} m={m} dealing={dealing} onEdit={onEdit} onDelete={onDelete} onOpenAccount={onOpenAccount} />)}</ul>
  )
  const isDone = (m: Movement): boolean => m.kind !== "expected" && m.kind !== "skipped"
  const groups = span !== "day"
    ? [...Map.groupBy(shown, (m) => m.day)].map(([day, all]) => {
      const relative = relativeDay(day, today), about = over.days.find((d) => d.day === day)
      return {
        key: day, all, heading: (
          <Button className="day-heading" onPress={() => onOpenDay(day)}>
            <span>{relative === Days.shortDate(day) ? relative : `${relative} · ${Days.shortDate(day)}`}</span>
            {about?.cash !== undefined && <span className={about.isLow ? "warn" : ""}>Cash {whole(about.cash)} at end of day</span>}
          </Button>
        )
      }
    })
    : over.when === "now"
    ? [{ key: 0, heading: "Gone through", all: shown.filter(isDone) }, { key: 1, heading: "Still expected", all: shown.filter((m) => !isDone(m)) }].filter((g) => g.all.length > 0)
    : []
  return (
    <section aria-labelledby="moved">
      <div className="section-title">
        <div>
          <h2 id="moved">{title}</h2>
          <p className="subtitle">{count} item{count === 1 ? "" : "s"}{hidden > 0 && ` · ${hidden} transfer${hidden === 1 ? "" : "s"} hidden`}</p>
        </div>
        <Checkbox className="checkbox" isSelected={showsTransfers} onChange={setShowsTransfers}><span className="box" aria-hidden="true" />Show transfers</Checkbox>
      </div>
      {shown.length === 0 ? <p className="none">{nothing(over, span, today)}</p>
        : groups.length === 0 ? rows(shown)
        : groups.map((g) => <div key={g.key} className="day"><h3>{g.heading}</h3>{rows(g.all)}</div>)}
      {sheet}
    </section>
  )
}

// ── Beside it ───────────────────────────────────────────────────────────────────────────────────────────────────────

const Balance = ({ isOwed, onOpen, over: { account, closing, isApproximate, isLow, opening } }: { readonly over: AccountOver; readonly isOwed: boolean; readonly onOpen: () => void }) => {
  const shown = (c: Cents): Cents => (isOwed ? Money.negate(c) : c)
  const change = closing === undefined || opening === undefined ? Money.zero : Money.subtract(closing, opening)
  const why = closing === undefined ? `Not known: nothing says what ${account.name} had by then, or it's past the forecast.`
    : isApproximate
    ? account.kind === "mortgage" ? "Before the mortgage's last known balance, so it's that balance." : `From before ${account.name}'s last update, so how its value changed since isn't known.`
    : `Show ${account.name} in Cash flow`
  return (
    <TooltipTrigger delay={500}>
      <Button className="balance-line" onPress={onOpen}>
        <span className="name">{account.name}</span>
        {change !== 0 && <span className="hint">{Money.formatMoney(shown(change), { sign: true, decimals: false })}</span>}
        {closing === undefined
          ? <span className="mute" role="img" aria-label="Not known">—</span>
          : <span className={isLow ? "low" : ""}>{isApproximate && <span className="mute" role="img" aria-label="About">≈</span>}<MoneyText cents={shown(closing)} /></span>}
      </Button>
      <Tooltip className="tooltip" placement="left">{why}</Tooltip>
    </TooltipTrigger>
  )
}

const Balances = ({ onOpenAccount, over, span }: { readonly over: Period; readonly span: Span; readonly onOpenAccount: (id: AccountId) => void }) => (
  <section aria-labelledby="balances">
    <h2 id="balances">Balances</h2>
    <p className="subtitle">{span === "day" ? "At the end of the day, and the change on it" : `At the end of ${Days.shortDate(over.end)}, and the change over the ${span}`}</p>
    {over.groups.map(({ accounts, isOwed, name, total }) => (
      <div key={name} className="balance-group">
        <h3><span>{name}</span>{total !== undefined && <span>{Money.compactMoney(total)}</span>}</h3>
        {accounts.map((a) => <Balance key={a.account.id} over={a} isOwed={isOwed} onOpen={() => onOpenAccount(a.account.id)} />)}
      </div>
    ))}
  </section>
)

const mostShown = 8

const Spending = ({ spending }: { readonly spending: Period["spending"] }) => {
  const [most] = spending, rest = spending.slice(mostShown)
  return most && (
    <section aria-labelledby="spending">
      <h2 id="spending">Where the money went</h2>
      <ul className="spending">
        {spending.slice(0, mostShown).map((s) => (
          <li key={s.category ?? ""}>
            <span className="dot" style={{ background: dotColour(s.colour) }} /><span className="name">{s.name}</span><MoneyText cents={s.amount} />
            <span className="bar" style={{ width: `${Math.max(1, (s.amount / most.amount) * 100)}%`, background: dotColour(s.colour) }} />
          </li>
        ))}
        {rest.length > 0 && <li className="mute"><span /><span>{rest.length} more</span><MoneyText cents={Money.sum(rest.map((s) => s.amount))} quiet /></li>}
      </ul>
    </section>
  )
}

// ── The screen ──────────────────────────────────────────────────────────────────────────────────────────────────────

export const CalendarScreen = ({ day, household, onLook, onOpenAccount, session, span, today }: Dealing & Looking & { readonly onOpenAccount: (id: AccountId) => void }) => {
  const firstWeekday = useFirstWeekday()
  const { end, start } = spanAround(span, day, firstWeekday), week = spanAround("week", day, firstWeekday)
  const over = useMemo(() => period(household, start, end, today), [household, start, end, today])
  // The tiles show the week the day is in.
  const { days } = useMemo(() => (span === "day" ? period(household, week.start, week.end, today) : over), [household, span, week.start, week.end, today, over])
  const dealing = { household, session, today }
  const page = useRef<HTMLDivElement>(null)
  const openDay = (d: Day) => {
    onLook(d, "day")
    // What was pressed goes away with the week or month, so the keyboard goes on from the title.
    if (span !== "day") page.current?.querySelector("h1")?.focus()
  }
  return (
    <div className="calendar" ref={page}>
      <Header day={day} span={span} onLook={onLook} household={household} today={today} firstWeekday={firstWeekday} />
      <DaysOver days={days} today={today} chosen={span === "day" ? day : undefined} isMonth={span === "month"} firstWeekday={firstWeekday} onPick={openDay} />
      <Lows lows={over.lows} today={today} onOpenAccount={onOpenAccount} />
      {over.shortDays[0] !== undefined && (
        <p className="detail warn note">On {Days.mediumDate(over.shortDays[0])} something is due that none of your accounts can pay, so it's left out.</p>
      )}
      {over.notCounted.length > 0 && <p className="hint note">Not counted yet: {new Intl.ListFormat("en").format(over.notCounted)}.</p>}
      {over.forecastEnds !== undefined && <p className="hint note">The forecast goes as far as {Days.mediumDate(over.forecastEnds)}, so there are no balances past that.</p>}
      <Figures over={over} span={span} />
      <div className="pair wide">
        <WhatMoved over={over} span={span} dealing={dealing} onOpenDay={openDay} onOpenAccount={onOpenAccount} />
        <div>
          <Balances over={over} span={span} onOpenAccount={onOpenAccount} />
          <Spending spending={over.spending} />
        </div>
      </div>
    </div>
  )
}
