import type { DateValue } from "@internationalized/date"
import { Result } from "effect"
import { useState } from "react"
import { Button, Menu, MenuItem, MenuTrigger, Popover, Separator, Tooltip, TooltipTrigger } from "react-aria-components"
import { type Choices, dontSkip, isEarly, markAsDone, moveThisOne, type Movable, otherBudget, skipThisOne } from "../application/dealing.ts"
import { type ForecastItem, usualDay, type Verb } from "../contexts/forecast/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { type Day, Days, Money } from "../shared-kernel/index.ts"
import { AmountField, DayField, fromDateValue, readAmount, Sheet, toDateValue } from "./amount-and-day.tsx"
import { showCents } from "./field-number.ts"
import { More, Unmarked } from "./icons.tsx"
import { useOpenScheduled } from "./open-scheduled.ts"
import { useOpenSettings } from "./open-settings.ts"
import { Problem } from "./problem.tsx"
import { type Session, useServices } from "./services.ts"
import { useSheet } from "./use-sheet.ts"

/* What can be said of a payment ahead, from its row. */

interface Dealing {
  readonly household: Household
  readonly session: Session
  readonly today: Day
}
interface SheetProps extends Dealing {
  readonly item: ForecastItem
  readonly onClose: () => void
}

/** Sends what was decided to the household. What's refused comes back in words. */
export const send = (session: Session, dealt: ReturnType<typeof dontSkip>): string | undefined =>
  Result.match(dealt, {
    onFailure: ({ message }) => message,
    onSuccess: ({ command, says }) => {
      session.send({ type: "change", command, says })
      return undefined
    }
  })

export const MarkWithChanges = ({ household, item, onClose, session, today, verb }: SheetProps & { readonly verb: Verb }) => {
  const { fresh } = useServices()
  const [typed, setTyped] = useState(() => showCents(Math.abs(item.amount)))
  const [day, setDay] = useState<DateValue | null>(() => toDateValue(usualDay(item, today)))
  const [tried, setTried] = useState(false)
  const [refused, setRefused] = useState<string>()
  const read = readAmount(typed)
  const amountProblem = "problem" in read ? read.problem : read.amount <= 0 ? "The amount should be more than zero." : undefined
  const dayProblem = day === null ? "Fill in the whole date." : fromDateValue(day) > today ? "That's in the future. Pick today or an earlier day." : undefined
  const save = () => {
    setTried(true)
    if (!("amount" in read) || amountProblem || day === null || dayProblem) return
    const why = send(session, markAsDone(household, item, today, fresh(), { amount: read.amount, day: fromDateValue(day) }))
    if (why === undefined) onClose()
    else setRefused(why)
  }
  return (
    <Sheet
      title={`Mark ${item.name} as ${verb}`} action={`Mark as ${verb}`} onSave={save} onClose={onClose}
      subtitle={`${isEarly(item, today) ? `It isn't due until ${Days.mediumDate(item.day)}` : `It was expected on ${Days.mediumDate(item.lateSince ?? item.day)}`}. Say what actually went through, and it comes off the forecast. No money is moved.`}
    >
      {refused && <Problem text={refused} />}
      <div className="fields">
        <AmountField label="Amount" value={typed} onChange={setTyped} problem={tried ? amountProblem : undefined} />
        <DayField label="Date" value={day} onChange={setDay} max={today} problem={tried ? dayProblem : undefined} />
      </div>
    </Sheet>
  )
}

/** From a menu or a button, a refusal has nowhere of its own to show. */
export const dealNow = (session: Session, dealt: ReturnType<typeof dontSkip>): void => {
  const why = send(session, dealt)
  if (why !== undefined) session.send({ type: "tell", notice: { kind: "problem", text: why } })
}

/** Marks a row ahead. One that's due goes at once; one that isn't is asked about first, so a slip records nothing. */
export const MarkButton = ({ household, item, session, today, verb }: Dealing & { readonly item: ForecastItem; readonly verb: Verb }) => {
  const { fresh } = useServices()
  const [asks, setAsks] = useSheet<true>(session)
  return (
    <>
      <TooltipTrigger delay={300}>
        <Button
          className="button icon plain" aria-label={`Mark ${item.name} as ${verb}`}
          onPress={() => isEarly(item, today) ? setAsks(true) : dealNow(session, markAsDone(household, item, today, fresh()))}
        >
          <Unmarked />
        </Button>
        <Tooltip className="tip" placement="left">Mark as {verb}{isEarly(item, today) && "…"}</Tooltip>
      </TooltipTrigger>
      {asks && <MarkWithChanges household={household} item={item} session={session} today={today} verb={verb} onClose={() => setAsks(undefined)} />}
    </>
  )
}

const MoveThisOne = ({ household, item, move, onClose, session, today }: SheetProps & { readonly move: Movable }) => {
  const [day, setDay] = useState<DateValue | null>(() => toDateValue(item.day))
  const [refused, setRefused] = useState<string>()
  const month = day === null ? undefined : otherBudget(item, fromDateValue(day))
  const save = () => {
    // Left where it is, there's nothing to do.
    if (day !== null && fromDateValue(day) === item.day) return onClose()
    const why = day === null ? "Fill in the whole date." : send(session, moveThisOne(household, item, fromDateValue(day), today))
    if (why === undefined) onClose()
    else setRefused(why)
  }
  return (
    <Sheet
      title={`Move ${item.name}`} action="Move" onSave={save} onClose={onClose}
      subtitle={`Just this payment: the rest stay on their days. Planned for ${Days.monthDay(move.planned)}.`}
    >
      <div className="fields one">
        <DayField autoFocus label="To" value={day} onChange={setDay} problem={refused} />
      </div>
      <p className="hint">Any day from {Days.shortDate(move.earliest)} to {Days.shortDate(move.latest)}.{month && ` This moves it into ${month}'s budget.`}</p>
    </Sheet>
  )
}

/** Somewhere else to look at what a row is about. */
export interface Link {
  readonly name: string
  readonly onOpen: () => void
}

/** The menu at the end of a row ahead: what can be said of it, then where else to look. Nothing is shown for one with neither. */
export const RowMenu = ({ coming: { choices, isSkipped, item }, household, links: elsewhere = [], session, today }: Dealing & { readonly links?: ReadonlyArray<Link> } & { readonly coming: { readonly choices: Choices; readonly isSkipped?: boolean; readonly item: ForecastItem } }) => {
  const { fresh } = useServices()
  const [sheet, setSheet] = useSheet<"mark" | "move">(session)
  const openScheduled = useOpenScheduled(), openSettings = useOpenSettings(), { source } = item
  const links: ReadonlyArray<Link> = source.kind === "scheduled" ? [{ name: "Open in Scheduled", onOpen: () => openScheduled(source.item) }, ...elsewhere]
    : source.kind === "growth" ? [{ name: "Open its rate in Settings", onOpen: () => openSettings("accountRate", source.account) }, ...elsewhere] : elsewhere
  const { canSkip, mark, move } = choices
  const isPlain = !isSkipped && !mark && !canSkip && !move
  if (isPlain && links.length === 0) return null
  const now = (dealt: ReturnType<typeof dontSkip>) => dealNow(session, dealt)
  const hasRoom = move && move.earliest <= move.latest
  const deal = { household, item, onClose: () => setSheet(undefined), session, today }
  return (
    <>
      <MenuTrigger>
        <Button className="button icon plain" aria-label={`${item.name}, ${Days.shortDate(item.day)}, ${Money.formatMoney(item.amount)}`}><More /></Button>
        <Popover placement="bottom end" className="popover">
          <Menu>
            {isSkipped && <MenuItem onAction={() => now(dontSkip(item))}>Don't skip</MenuItem>}
            {mark && !isEarly(item, today) && <MenuItem onAction={() => now(markAsDone(household, item, today, fresh()))}>Mark as {mark}</MenuItem>}
            {mark && <MenuItem onAction={() => setSheet("mark")}>Mark as {mark}{isEarly(item, today) ? "…" : " with changes…"}</MenuItem>}
            {canSkip && <MenuItem onAction={() => now(skipThisOne(household, item, today))}>Skip this one</MenuItem>}
            {hasRoom && <MenuItem onAction={() => setSheet("move")}>Move this one…</MenuItem>}
            {item.moved && move?.canPutBack && (
              <MenuItem onAction={() => now(moveThisOne(household, item, move.planned, today))}>Put back on {Days.shortDate(move.planned)}</MenuItem>
            )}
            {!isPlain && links.length > 0 && <Separator className="separator" />}
            {links.map((l) => <MenuItem key={l.name} onAction={l.onOpen}>{l.name}</MenuItem>)}
          </Menu>
        </Popover>
      </MenuTrigger>
      {sheet === "mark" && mark && <MarkWithChanges {...deal} verb={mark} />}
      {sheet === "move" && move && <MoveThisOne {...deal} move={move} />}
    </>
  )
}
