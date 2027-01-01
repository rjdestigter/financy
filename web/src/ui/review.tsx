import { type FocusEvent, type KeyboardEvent, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react"
import { Button, Dialog, GridList, GridListHeader, GridListItem, GridListSection, Header, Input, Menu, MenuItem, MenuSection, MenuTrigger, Modal, ModalOverlay, Popover, Separator } from "react-aria-components"
import { canUndo } from "../application/session.ts"
import { type Cursor, fileAllLike, keepFiledByRules, likelyPlaces, type Place, placesNamed, placesToFile, reviewList, reviewRows, settled } from "../application/review.ts"
import { receiptsOffered, splitWithReceipts } from "../application/receipts.ts"
import { usualCategories } from "../application/usual-categories.ts"
import type { Household } from "../contexts/household/index.ts"
import { categoryPath, findAccount, isFiledByRule, type RegisterRow, type ReviewChoice } from "../contexts/ledger/index.ts"
import type { StoredReceipt } from "../contexts/purchases/index.ts"
import { type CategoryId, type Day, Days, Money, type RowId } from "../shared-kernel/index.ts"
import { likely, theRest } from "./category-options.ts"
import { dealNow } from "./dealing.tsx"
import { Check, Magnifier } from "./icons.tsx"
import { learnsRules } from "./learns-rules.ts"
import { MoneyText } from "./money.tsx"
import { noneNamed, Searched } from "./picker.tsx"
import { type Session, useServices } from "./services.ts"
import { useSheet } from "./use-sheet.ts"

/* To review: what an import couldn't file, then what the person's rules filed, cleared by the keyboard or the mouse. */

// ── Where to ────────────────────────────────────────────────────────────────────────────────────────────────────────

const placesAtOnce = 8

/** Finds a category by its name. The field keeps the focus: the arrows light one, and Return files it. */
const FileAs = ({ count, onClose, onPick, places }: {
  readonly count: number; readonly places: ReadonlyArray<Place>; readonly onPick: (choice: ReviewChoice) => void; readonly onClose: () => void
}) => {
  const [typed, setTyped] = useState(""), [lit, setLit] = useState(0)
  const found = placesNamed(places, typed)
  /** The ones shown go along with the one that's lit. */
  const start = Math.max(0, Math.min(lit - placesAtOnce + 1, found.length - placesAtOnce)), shown = found.slice(start, start + placesAtOnce)
  const title = count === 1 ? "File it as" : `File these ${count} as`
  return (
    <ModalOverlay className="find-over" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Modal className="find">
        <Dialog aria-label={title}>
          <div className="find-field">
            <Magnifier />
            <Input
              autoFocus role="combobox" aria-expanded={found.length > 0} aria-controls="places" aria-autocomplete="list" aria-label={title}
              {...(found.length > 0 ? { "aria-activedescendant": `place-${lit}` } : {})}
              placeholder="Type to find a category" value={typed}
              onChange={(e) => {
                setTyped(e.target.value)
                setLit(0)
              }}
              onKeyDown={(e) => {
                // These keys are for the letters being put together, where a language needs more than one.
                if (e.nativeEvent.isComposing) return
                const by = e.key === "ArrowDown" ? 1 : e.key === "ArrowUp" ? -1 : undefined, picked = found[lit]
                if (by !== undefined) setLit(Math.max(0, Math.min(found.length - 1, lit + by)))
                if (e.key === "Enter" && picked) onPick(picked.choice)
                if (by !== undefined || e.key === "Enter") e.preventDefault()
              }}
            />
            <span className="hint">Return files it · Esc closes</span>
          </div>
          <p className="hint" role="status">
            {found.length === 0 ? `No category has “${typed.trim()}” in its name.`
              : found.length > shown.length ? `${start + 1}–${start + shown.length} of ${found.length}: ↓ shows more, or keep typing to narrow it down.` : `${title}:`}
          </p>
          <ul id="places" role="listbox" aria-label="Categories">
            {shown.map((p, i) => (
              <li
                key={p.id} id={`place-${start + i}`} role="option" aria-selected={start + i === lit} className={start + i === lit ? "found lit" : "found"}
                aria-setsize={found.length} aria-posinset={start + i + 1} onClick={() => onPick(p.choice)}
              >
                {p.name}
              </li>
            ))}
          </ul>
        </Dialog>
      </Modal>
    </ModalOverlay>
  )
}

/** The same places from a menu on a row. */
interface PlaceMenuProps {
  readonly label: string; readonly about: string; readonly places: ReadonlyArray<Place>; readonly onPick: (choice: ReviewChoice) => void
  /** What leaving it alone is called, where that can be done. */
  readonly leaves?: string
  /** Worked out once it's open. */
  readonly usual: () => ReadonlyArray<CategoryId>
}
const PlaceList = ({ leaves, onPick, places, usual }: PlaceMenuProps) => {
  const [first] = useState(usual), top = likelyPlaces(places, first).slice(0, first.length), item = (p: Place) => <MenuItem key={p.id} id={p.id} textValue={p.name} onAction={() => onPick(p.choice)}>{p.name}</MenuItem>
  return (
    <Searched label="Find a category">
      <Menu renderEmptyState={noneNamed}>
        {leaves !== undefined && <MenuItem id="leave" onAction={() => onPick({ kind: "leaveAsIs" })}>{leaves}</MenuItem>}
        {leaves !== undefined && <Separator className="separator" />}
        {top.length > 0 && <MenuSection><Header>{likely}</Header>{top.map(item)}</MenuSection>}
        {top.length > 0 ? <MenuSection><Header>{theRest}</Header>{places.filter((p) => !top.includes(p)).map(item)}</MenuSection> : places.map(item)}
      </Menu>
    </Searched>
  )
}
const PlaceMenu = (props: PlaceMenuProps) => (
  <MenuTrigger>
    <Button className="link" aria-label={`${props.label.replace("…", "")}: ${props.about}`}>{props.label}</Button>
    <Popover className="popover list"><PlaceList {...props} /></Popover>
  </MenuTrigger>
)

// ── The list ────────────────────────────────────────────────────────────────────────────────────────────────────────

interface Reviewing {
  readonly household: Household
  readonly session: Session
  readonly today: Day
  readonly onEdit: (row: RowId) => void
}

const Hint = ({ does, keys }: { readonly keys: string; readonly does: string }) => <span><kbd>{keys}</kbd> {does}</span>

const linesIn = (r: RegisterRow): number => r.parts.filter((p) => p.line).length

const Row = ({ household, onEdit, onPick, onPickAll, onSplit, places, receipt, row: r, today }: Omit<Reviewing, "session"> & { readonly receipt: StoredReceipt | undefined; readonly onSplit: (row: RowId) => void; readonly row: RegisterRow; readonly places: ReadonlyArray<Place>; readonly onPick: (row: RowId, choice: ReviewChoice) => void; readonly onPickAll: (row: RegisterRow, choice: ReviewChoice) => void }) => {
  const byRule = isFiledByRule(r), lines = linesIn(r), name = r.payee || "No payee", about = `${name}, ${Days.shortDate(r.day)}, ${Money.formatMoney(r.amount)}`
  const filed = r.isMove ? "Transfer" : r.category === undefined ? "No category" : categoryPath(household.ledger.categories)(r.category)
  const usual = () => usualCategories(household, r, today)
  return (
    <GridListItem id={r.row} textValue={about} className="to-review">
      <span className="when">{Days.shortDate(r.day)}</span>
      <span className="what">
        <span className="name">{name}</span>
        <span className="detail">{findAccount(household.ledger, r.account)?.name}{byRule && " · filed by your rule"}</span>
      </span>
      <MoneyText cents={r.amount} sign />
      <span className="ways">
        {receipt && (
          <Button className="link" aria-label={`Split with the receipt from ${receipt.receipt.store}, ${Days.shortDate(receipt.receipt.date)}: ${about}`} onPress={() => onSplit(r.row)}>
            Split with receipt
          </Button>
        )}
        {byRule && lines > 0
          ? <><span className="chip accent">Split, {lines} {lines === 1 ? "line" : "lines"}</span><Button className="link" aria-label={`Change: ${about}`} onPress={() => onEdit(r.row)}>Change…</Button></>
          : byRule
          ? <><span className="chip accent">{filed}</span><PlaceMenu label="Change…" leaves="Looks right" about={about} places={places} usual={usual} onPick={(choice) => onPick(r.row, choice)} /></>
          : (
            <>
              <PlaceMenu label="File as…" leaves="Leave as is" about={about} places={places} usual={usual} onPick={(choice) => onPick(r.row, choice)} />
              <PlaceMenu label="File all like this…" about={about} places={places} usual={usual} onPick={(choice) => onPickAll(r, choice)} />
            </>
          )}
      </span>
    </GridListItem>
  )
}

const nothing: ReadonlyArray<RowId> = []

export const ToReview = (props: Reviewing) => {
  const { household, onEdit, session, today } = props, { fresh, preferences } = useServices()
  const { byRules, left, says, shown } = useMemo(() => reviewList(household), [household]), places = useMemo(() => placesToFile(household), [household])
  const rows = useMemo(() => shown.map((r) => r.row), [shown]), host = useRef<HTMLDivElement>(null)
  const [cursor, setCursor] = useState<Cursor>(() => settled({ on: undefined, picked: new Set() }, nothing, rows)), [before, setBefore] = useState(rows)
  const offered = useMemo(() => receiptsOffered(household, shown), [household, shown])
  const [filing, setFiling] = useSheet<ReadonlySet<RowId>>(session)
  if (before !== rows) {
    setBefore(rows)
    if (rows.join() !== before.join()) setCursor(settled(cursor, before, rows))
  }
  const { on, picked } = cursor
  /** Whether the keyboard is to go to the row it's on, once it's there. */
  const goesOn = useRef(true)
  // The row that had the focus can be gone. Until the keyboard is on the next one the list takes its keys, so none is lost.
  useLayoutEffect(() => {
    if (goesOn.current && !filing && document.activeElement === document.body) host.current?.focus({ preventScroll: true })
  })
  useEffect(() => {
    if (!goesOn.current || filing) return
    goesOn.current = false
    // Menus and dialogs give the focus back first.
    requestAnimationFrame(() => requestAnimationFrame(() => (on === undefined ? host.current : host.current?.querySelector<HTMLElement>(`[role=row][data-key="${on}"]`))?.focus()))
  })

  const targets = (): ReadonlySet<RowId> => new Set(rows.filter((r) => picked.size > 0 ? picked.has(r) : r === on))
  const review = (which: ReadonlySet<RowId>, choice: ReviewChoice) =>
    dealHere(reviewRows(household, which, choice, fresh(), { learns: learnsRules(preferences) }))
  const split = (which: ReadonlySet<RowId>) => dealHere(splitWithReceipts(household, which, fresh()))
  /** Only while a row it would act on has a receipt that fits. */
  const canSplit = [...targets()].some((r) => offered.has(r))
  const choose = () => {
    const which = targets(), [only] = shown.filter((r) => which.has(r.row))
    // Its lines carry its categories.
    if (which.size === 1 && only && isFiledByRule(only) && linesIn(only) > 0) onEdit(only.row)
    else if (which.size > 0) setFiling(which)
  }
  const onKey = (e: KeyboardEvent) => {
    const isCommand = e.metaKey || e.ctrlKey, key = e.key.toLowerCase(), isOnRow = e.target === host.current || (e.target as Element).role === "row"
    // A menu or a dialog of a row is over the list, not in it, though its keys come by here.
    if (!host.current?.contains(e.target as Node)) return
    const act = isCommand && !e.shiftKey && !e.altKey && key === "z" ? () => canUndo(session.getSnapshot().context) && undo()
      : isCommand || e.altKey || !isOnRow || rows.length === 0 ? undefined
      : key === "c" || key === "enter" ? choose
      : key === "r" ? () => review(targets(), { kind: "leaveAsIs" })
      : key === "s" && canSplit ? () => split(targets())
      : undefined
    if (!act) return
    e.preventDefault()
    e.stopPropagation()
    if (!e.repeat) act()
  }
  const onFocus = (e: FocusEvent<HTMLElement>) => {
    const id = e.target.closest<HTMLElement>("[role=row]")?.dataset["key"] as RowId | undefined
    if (id !== undefined && id !== on && rows.includes(id)) setCursor((c) => ({ ...c, on: id }))
  }
  const undo = () => {
    goesOn.current = true
    session.send({ type: "undo" })
  }

  /** Does what was asked for in the list, then goes on from the row it leaves the keyboard on. */
  const dealHere = (dealt: Parameters<typeof dealNow>[1]) => {
    goesOn.current = true
    dealNow(session, dealt)
    // Also when it couldn't be done: the keyboard is wherever a menu or a dialog left it.
    setCursor((c) => ({ ...c }))
  }
  /** For several only when they're one payee's. */
  const placesFor = (which: ReadonlySet<RowId>) => {
    const those = shown.filter((r) => which.has(r.row)), [one] = those
    return one && those.every((r) => r.payee === one.payee) ? likelyPlaces(places, usualCategories(household, one, today)) : places
  }
  const keepAll = () => dealHere(keepFiledByRules(household, fresh()))
  const pickAll = (r: RegisterRow, choice: ReviewChoice) =>
    dealHere(fileAllLike(household, r, choice.kind === "category" ? { categoryID: choice.category, isTransfer: false } : { isTransfer: true }, fresh()))

  const need = shown.filter((r) => !isFiledByRule(r)), filed = shown.filter(isFiledByRule)
  const isAllByRules = [...targets()].every((id) => filed.some((r) => r.row === id))
  const row = (r: RegisterRow) => <Row key={r.row} {...props} row={r} places={places} onPick={(id, choice) => review(new Set([id]), choice)} onPickAll={pickAll} receipt={offered.get(r.row)} onSplit={(id) => split(new Set([id]))} />
  return (
    <section aria-labelledby="to-review">
      <div className="section-title">
        <div>
          <h2 id="to-review">To review</h2>
          {says && <p className="subtitle">{says}{left > shown.length && ` Showing ${shown.length} of ${left}: the next ones come up as you clear these.`}</p>}
        </div>
        {left > 0 && <span className="chip warn">{left} left</span>}
      </div>
      <div ref={host} className="review" tabIndex={-1} role="group" aria-labelledby="to-review" onKeyDownCapture={onKey} onFocus={onFocus}>
        {rows.length === 0 ? <p className="nothing-due"><Check />All caught up. What your next import brings in shows up here.</p> : (
          <>
            <p className="keys">
              <Hint keys="↑ ↓" does="move" /><Hint keys="C" does="choose a category" /><Hint keys="R" does={isAllByRules ? "looks right" : "leave as is"} />
              {canSplit && <Hint keys="S" does="split with receipt" />}
              <Hint keys="⌘A" does="select all" /><Hint keys="⌘Z" does="undo" />
            </p>
            <GridList
              aria-labelledby="to-review" selectionMode="multiple" selectionBehavior="replace" escapeKeyBehavior="none" keyboardNavigationBehavior="tab"
              selectedKeys={picked}
              onSelectionChange={(keys) => setCursor((c) => ({ ...c, picked: keys === "all" ? new Set(rows) : keys as Set<RowId> }))}
            >
              {need.length > 0 && <GridListSection id="need" aria-label="Without a category">{need.map(row)}</GridListSection>}
              {filed.length > 0 && (
                <GridListSection id="filed">
                  <GridListHeader className="filed-by-rules">
                    Filed by your rules ({byRules})
                    <Button className="button" onPress={keepAll}>{filed.length === 1 ? "Looks right" : "All look right"}</Button>
                  </GridListHeader>
                  {filed.map(row)}
                </GridListSection>
              )}
            </GridList>
          </>
        )}
      </div>
      {filing && (
        <FileAs
          count={filing.size} places={placesFor(filing)}
          onClose={() => {
            goesOn.current = true
            setFiling(undefined)
          }}
          onPick={(choice) => {
            setFiling(undefined)
            review(filing, choice)
          }}
        />
      )}
    </section>
  )
}
