import { useEffect, useMemo, useRef, useState } from "react"
import {
  Button, Dialog, Header, Heading, type Key, ListBox, ListBoxItem, ListBoxSection, Menu, MenuItem, MenuTrigger, Modal, Popover, Separator, Switch, ToggleButton,
  ToggleButtonGroup
} from "react-aria-components"
import { Result } from "effect"
import {
  deleteScheduled, editScheduled, firstAccount, isOfMortgage, jobOf, newItem, rescheduled, runsWords, scheduledDetails, scheduledList, type ScheduledRow
} from "../application/scheduled.ts"
import { countedOnTop, type CountedOnTop, dayToDayCategories, letTheBudgetPlan, onTopWords } from "../application/budget/counted-on-top.ts"
import { keepWithBudget } from "../application/budget/planning.ts"
import { comesFromBills, typicalOf } from "../application/bills/expected-bills.ts"
import { mainAccount } from "../application/account-view.ts"
import { findAccount } from "../contexts/ledger/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { type Edit, type Flow, type ScheduledItem, timesAYear } from "../contexts/scheduling/index.ts"
import { type CategoryId, type Day, Days, Money, type Owner, type ScheduledItemId } from "../shared-kernel/index.ts"
import { AmountEditor, RiseEditor } from "./amount-editor.tsx"
import { categoryOptions, nowhere } from "./category-options.ts"
import { dotColour } from "./category-colour.ts"
import { send } from "./dealing.tsx"
import { Chevron, More, Plus } from "./icons.tsx"
import { TextInPlace, Tick } from "./in-place.tsx"
import { MoneyText } from "./money.tsx"
import { Picker } from "./picker.tsx"
import { Problem } from "./problem.tsx"
import { ScheduleEditor } from "./schedule-editor.tsx"
import { type Session, useServices } from "./services.ts"
import { useIsNarrow } from "./use-narrow.ts"
import { useSheet } from "./use-sheet.ts"
import { relativeDay } from "../application/relative-day.ts"

/* Scheduled: the list of what the forecast expects on the left, and the one that's picked on the right. */

interface ScreenProps {
  readonly household: Household
  readonly session: Session
  readonly today: Day
}
type Send = (dealt: Parameters<typeof send>[1]) => string | undefined

// ── The list ────────────────────────────────────────────────────────────────────────────────────────────────────────

const whenWords = ({ item, next }: ScheduledRow, today: Day): string => (!item.isActive ? "Paused" : next ? relativeDay(next.day, today) : "—")

const Row = ({ row, today }: { readonly row: ScheduledRow; readonly today: Day }) => {
  const { amount, colour, item, onTop, summary } = row
  return (
    <ListBoxItem id={item.id} textValue={item.name} className={item.isActive ? "scheduled-row" : "scheduled-row paused"}>
      <span className="dot" style={{ background: dotColour(colour) }} aria-hidden="true" />
      <span className="what"><span className="name">{item.name}</span><span className="detail">{summary}</span>{onTop && <span className="detail warn">{onTopWords(onTop, today)}</span>}</span>
      <span className="figures">
        {typeof amount === "string" ? <span className="mute">{amount}</span> : <MoneyText cents={amount} sign quiet={!item.isActive} />}
        <span className="hint">{whenWords(row, today)}</span>
      </span>
    </ListBoxItem>
  )
}

/** Something refused is said at the top too: a list or a tick has no room for it. */
const sendOrTell = (session: Session): Send => (dealt) => {
  const why = send(session, dealt)
  if (why !== undefined) session.send({ type: "tell", notice: { kind: "problem", text: why } })
  return why
}

/** A finger has no ⌘ or ⇧ to pick several with: there, a tap would add to them instead of opening one. */
const canPickSeveral = (): boolean => !matchMedia("(pointer: coarse)").matches

// ── The editor ──────────────────────────────────────────────────────────────────────────────────────────────────────

const flows = [{ id: "income", name: "Income" }, { id: "expense", name: "Expense" }, { id: "transfer", name: "Transfer" }] as const
const accountLabels = { income: "Paid into", expense: "Paid with", transfer: "From" } as const

/** The same item, going another way. A transfer needs somewhere to go: another account of the household's. */
const flowAs = (kind: Flow["kind"], flow: Flow, h: Household): Flow => {
  const account = firstAccount(flow)
  const other = h.ledger.accounts.find((a) => a.id !== account && ["chequing", "savings", "investment"].includes(a.kind)) ?? h.ledger.accounts.find((a) => a.id !== account)
  return kind !== "transfer" ? { kind, account } : { kind, from: account, ...(other ? { to: other.id } : {}) }
}

const owners = (partner: string) => [{ id: "mine", name: "Yours" }, { id: "partner", name: `${partner}'s` }, { id: "joint", name: "Joint, half each" }]

const WhatItIs = ({ edit, household, item }: { readonly household: Household; readonly item: ScheduledItem; readonly edit: (e: Edit) => string | undefined }) => {
  const { flow, isEstimate, recordsItselfFrom } = item, { today } = useServices()
  const accounts = household.ledger.accounts.map((a) => ({ id: a.id, name: a.name })), account = firstAccount(flow)
  const partner = household.retirement?.partner, job = jobOf(household, item)
  return (
    <section aria-labelledby="what-it-is">
      <h2 id="what-it-is">What it is</h2>
      <ToggleButtonGroup
        className="segments" aria-label="Type" selectionMode="single" disallowEmptySelection selectedKeys={[flow.kind]}
        onSelectionChange={(keys) => {
          const to = flows.find((f) => keys.has(f.id))
          if (to && to.id !== flow.kind) edit({ flow: flowAs(to.id, flow, household) })
        }}
      >
        {flows.map((f) => <ToggleButton key={f.id} id={f.id}>{f.name}</ToggleButton>)}
      </ToggleButtonGroup>
      <div className="fields">
        <Picker
          label={accountLabels[flow.kind]} options={accounts} value={account}
          onPick={(id) => edit({ flow: flow.kind === "transfer" ? { ...flow, from: id } : { ...flow, account: id } })}
        />
        {flow.kind === "transfer" && <Picker label="To" options={accounts} value={flow.to} onPick={(to) => edit({ flow: { ...flow, to } })} />}
        <Picker
          label="Category" searches options={categoryOptions(household, item.category)} value={item.category ?? nowhere}
          onPick={(id) => edit({ category: id === nowhere ? undefined : id as CategoryId })}
        />
        {flow.kind === "income" && partner && (
          <Picker label="Whose income" options={owners(partner.name || "Your partner")} value={item.owner ?? "mine"} onPick={(id) => edit({ owner: id === "mine" ? undefined : id as Owner })} />
        )}
      </div>
      {job && (
        <p className="hint">
          Your pay from {job.employer}: {item.schedule.end.kind === "on"
            ? `it stops after your last day there, ${Days.mediumDate(item.schedule.end.day)} (its last day below).` : "give it a last day below for your last day there."}
        </p>
      )}
      <Tick label="This is a spending estimate" isOn={isEstimate} onChange={(on) => edit({ isEstimate: on })}>
        {`A rough amount for everyday spending, not a bill.${flow.kind === "expense" && timesAYear(item.schedule) !== undefined
          ? " Once your Budget plans your everyday spending, Cash flow counts that instead, so the money isn't counted twice." : ""}`}
      </Tick>
      {item.keptWithBudget && (
        <Tick label="Count it on top of my budget without asking" isOn onChange={() => edit({ keptWithBudget: undefined })}>
          It looks like day-to-day spending, which your budget plans too. You chose to count both.
        </Tick>
      )}
      <Tick label="Record it automatically when it's due" isOn={recordsItselfFrom !== undefined} onChange={(on) => edit({ recordsItselfFrom: on ? today() : undefined })}>
        {recordsItselfFrom === undefined
          ? "Saves marking it as paid each time. Best for amounts that don't change, like a subscription or a transfer between your accounts."
          : "Each one becomes a transaction on its scheduled date, for the scheduled amount. When your statement comes in, it replaces the recorded one."}
      </Tick>
    </section>
  )
}

/** Where an amount that isn't set here comes from. */
const workedOutWords = (h: Household, item: ScheduledItem, today: Day): string | undefined => {
  const job = jobOf(h, item), bill = typicalOf(h, item, today)
  return job ? `Your pay from ${job.employer}: each deposit is taken to be the same as the last one that came in.`
    : bill !== undefined
    ? `Worked out from its bills: each payment is the bill it pays once that's in, and an estimate from the bill breakdown until then. About ${Money.formatMoney(bill)} a payment over the next year.`
    : item.sizing === "wholeBalance"
    ? "Everything in the account: on its date it moves whatever is there, so the two accounts become one. No tax is held back between RRSPs, RRIFs, LIFs and FHSAs. Out of one of them to anywhere else, it is."
    : item.sizing === "asNeeded"
    ? "As needed: on each date it moves what brings your everyday account up to its comfortable amount for the month ahead, or takes what's above it. The forecast doesn't count these yet."
    : undefined
}

const HowMuch = ({ edit, household, item, lockedIn, matched, today }: {
  readonly household: Household; readonly item: ScheduledItem; readonly today: Day; readonly edit: (e: Edit) => string | undefined
  readonly lockedIn: string | undefined; readonly matched: ReturnType<typeof scheduledDetails>["matched"]
}) => {
  const workedOut = workedOutWords(household, item, today)
  return (
    <section aria-labelledby="how-much">
      <h2 id="how-much">Amount</h2>
      {lockedIn && <Problem text={lockedIn} />}
      {workedOut
        ? <p className="mute">{workedOut} {item.sizing && <Button className="link" onPress={() => edit({ sizing: undefined })}>Use a Fixed Amount</Button>}</p>
        : (
          <>
            <AmountEditor item={item} matched={matched.map((r) => r.amount)} today={today} onSave={(amount) => edit({ amount })} />
            {item.amount.kind === "fixed" && !item.isEstimate && (
              <Tick label="This is about what it comes to" isOn={item.amountVaries === true} onChange={(on) => edit({ amountVaries: on ? true : undefined })}>
                For a bill whose amount varies. A payment near this amount on your statement still matches.
              </Tick>
            )}
          </>
        )}
      {(!workedOut || comesFromBills(household, item)) && <RiseEditor household={household} item={item} today={today} onEdit={edit} />}
    </section>
  )
}

/** One that could be counted twice: once in the budget's plans, and once by itself. */
const CountedTwice = ({ household, item, onSend, today, why }: { readonly household: Household; readonly item: ScheduledItem; readonly today: Day; readonly why: CountedOnTop; readonly onSend: Send }) => {
  const daily = useMemo(() => new Set<string>(dayToDayCategories(household, today)), [household, today]), [category, setCategory] = useState<CategoryId>(), asks = why.filedUnder !== undefined
  return (
    <div className="problem counted-twice">
      <div>
        <p>{onTopWords(why, today)}</p>
        {asks && <Picker label="File it under" searches value={category} options={categoryOptions(household, undefined).filter((o) => daily.has(o.id))} onPick={(id) => setCategory(id as CategoryId)} />}
        <div className="choices">
          <Button className="button" isDisabled={asks && category === undefined} onPress={() => onSend(Result.succeed(letTheBudgetPlan(household, item, why, category, today)))}>Let the Budget Plan This</Button>
          <Button className="button" onPress={() => onSend(keepWithBudget(household, item, true, today))}>Keep Both</Button>
        </div>
      </div>
    </div>
  )
}

const matchedShown = 6

const Editor = ({ focusName, household, item, onDelete, onSend, today }: {
  readonly household: Household; readonly item: ScheduledItem; readonly today: Day; readonly onSend: Send; readonly onDelete: () => void
  /** Just added: its name is what's typed first. */
  readonly focusName: boolean
}) => {
  const { dates, lockedIn, matched, next } = useMemo(() => scheduledDetails(household, item, today), [household, item, today])
  const box = useRef<HTMLDivElement>(null), isMortgages = isOfMortgage(household, item), onTop = useMemo(() => countedOnTop(household, today), [household, today]).get(item.id)
  useEffect(() => { if (focusName) box.current?.querySelector("input")?.select() }, [focusName])
  const edit = (e: Edit) => onSend(editScheduled(household, item.id, e, today))
  const name = (id: Parameters<typeof findAccount>[1]) => findAccount(household.ledger, id)?.name ?? "an account"
  return (
    <div className="editor" ref={box}>
      <div className="editor-top">
        <div className="names">
          <TextInPlace label="Name" hidesLabel className="hero-input" value={item.name} onSave={(to) => edit({ name: to })} />
          <TextInPlace label="Description" hidesLabel className="quiet-input" placeholder="Add a description" value={item.detail} onSave={(detail) => edit({ detail })} />
        </div>
        {!isMortgages && <Switch className="switch" isSelected={item.isActive} onChange={(isActive) => edit({ isActive })}><span className="track" aria-hidden="true" />Active</Switch>}
        {!isMortgages && <MenuTrigger>
          <Button className="button icon plain" aria-label={`More for ${item.name}`}><More /></Button>
          <Popover placement="bottom end" className="popover"><Menu><MenuItem onAction={onDelete}>Delete…</MenuItem></Menu></Popover>
        </MenuTrigger>}
      </div>
      {!item.isActive ? <p className="detail warn">Paused. It isn't part of the projection.</p> : next && (
        <p className="detail">
          Next: <span className="now">{Days.shortDate(next.day)}, {Money.formatMoney(next.amount, { sign: true })}</span> {next.amount > 0 ? "into" : "from"} {name(next.account)}
        </p>
      )}
      {onTop && <CountedTwice key={onTopWords(onTop, today)} household={household} item={item} today={today} why={onTop} onSend={onSend} />}
      {isMortgages
        ? <p className="mute note">This stands for a payment of your mortgage, so its amount, its dates and its account are the mortgage's own. They can't be changed here.</p>
        : (
          <>
            <WhatItIs household={household} item={item} edit={edit} />
            <HowMuch household={household} item={item} edit={edit} today={today} lockedIn={lockedIn} matched={matched} />
            <section aria-labelledby="when">
              <h2 id="when">When</h2>
              <ScheduleEditor schedule={item.schedule} dates={dates} onSave={(s) => onSend(rescheduled(household, item.id, s, today))} />
            </section>
          </>
        )}
      <section aria-labelledby="matching">
        <h2 id="matching">Matching your statements</h2>
        <p className="subtitle">{isMortgages ? "Imported transactions are matched by the mortgage's own words." : "Imported transactions that contain these words are matched to this item, so they aren't counted twice."}</p>
        <div className="fields one">
          {!isMortgages && <TextInPlace
            label="Description contains" hint="Separate several with commas. Capitals don't matter." placeholder="e.g. enmax" value={item.matchText.join(", ")}
            onSave={(typed) => {
              const matchText = typed.split(",").map((w) => w.trim().toLowerCase()).filter((w) => w)
              return matchText.join() === item.matchText.join() ? undefined : edit({ matchText })
            }}
          />}
          <TextInPlace label="Note" isLong placeholder="Anything worth remembering" value={item.note} onSave={(note) => edit({ note })} />
        </div>
        {matched.length > 0 && (
          <>
            <h3>Matched so far <span className="count">{matched.length}</span></h3>
            <ul className="rows matched">
              {matched.slice(0, matchedShown).map((r) => (
                <li key={r.row}><span className="detail">{Days.mediumDate(r.day)}</span><span className="what detail">{r.payee}</span><MoneyText cents={r.amount} sign /></li>
              ))}
            </ul>
          </>
        )}
      </section>
    </div>
  )
}

const severalShown = 14

const Several = ({ items, onClear, onDelete }: { readonly items: ReadonlyArray<ScheduledItem>; readonly onDelete: () => void; readonly onClear: () => void }) => (
  <div className="editor">
    <h2 className="hero">{items.length} items picked</h2>
    <p className="subtitle">⌘-click (Ctrl-click on Windows) adds or drops one. ⇧-click takes everything from the last one you clicked.</p>
    <ul className="rows matched">
      {items.slice(0, severalShown).map((i) => <li key={i.id}><span className="what">{i.name}</span><span className="detail">{runsWords(i)}</span></li>)}
    </ul>
    {items.length > severalShown && <p className="detail">and {items.length - severalShown} more</p>}
    <div className="buttons-row start">
      <Button className="button danger" onPress={onDelete}>Delete {items.length} Items…</Button>
      <Button className="button" onPress={onClear}>Clear Selection</Button>
    </div>
  </div>
)

/** Asks before items are deleted. */
const DeleteItems = ({ items, onClose, onSend }: { readonly items: ReadonlyArray<ScheduledItem>; readonly onClose: (isDone: boolean) => void; readonly onSend: () => string | undefined }) => {
  const [refused, setRefused] = useState<string>()
  const isOne = items.length === 1
  return (
    <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose(false)}>
      <Dialog role="alertdialog">
        <Heading slot="title">{isOne ? `Delete “${items[0]?.name}”?` : `Delete ${items.length} scheduled items?`}</Heading>
        <p className="subtitle">
          {isOne ? "It disappears from the forecast. Transactions already matched to it stay, but lose the link."
            : "They disappear from the forecast. Transactions already matched to them stay, but lose the link."}
        </p>
        {refused && <Problem text={refused} />}
        <div className="buttons">
          <Button className="button" autoFocus onPress={() => onClose(false)}>Cancel</Button>
          <Button
            className="button danger"
            onPress={() => {
              const why = onSend()
              if (why === undefined) onClose(true)
              else setRefused(why)
            }}
          >
            {isOne ? "Delete" : `Delete ${items.length} Items`}
          </Button>
        </div>
      </Dialog>
    </Modal>
  )
}

/** Everything from one item through another, whichever comes first. */
const run = (all: ReadonlyArray<ScheduledItem>, from: ScheduledItemId, to: ScheduledItemId): ReadonlyArray<ScheduledItemId> => {
  const [a = 0, b = 0] = [from, to].map((id) => all.findIndex((i) => i.id === id)).toSorted((x, y) => x - y)
  return all.slice(a, b + 1).map((i) => i.id)
}

// ── The screen ──────────────────────────────────────────────────────────────────────────────────────────────────────

const kindsOfNew = [
  { id: "item", name: "Repeating Item", isOnce: false, isTransfer: false }, { id: "once", name: "One-Time Item", isOnce: true, isTransfer: false },
  { id: "transfer", name: "Repeating Transfer Between Accounts", isOnce: false, isTransfer: true },
  { id: "transferOnce", name: "One-Time Transfer Between Accounts", isOnce: true, isTransfer: true }
] as const

export const ScheduledScreen = ({ household, onPick, picked, session, today, wasHere }: ScreenProps & {
  /** It was open before, and is as far down as it was left. */
  readonly wasHere: boolean
  /** The items picked. None picked yet shows the first, where there's room for it beside the list. */
  readonly picked: ReadonlyArray<ScheduledItemId>
  readonly onPick: (items: ReadonlyArray<ScheduledItemId>) => void
}) => {
  const { fresh } = useServices()
  const list = useMemo(() => scheduledList(household, today), [household, today])
  const inOrder = list.groups.flatMap((g) => g.rows.map((r) => r.item))
  const chosen = inOrder.filter((i) => picked.includes(i.id)), [first, setFirst] = useState<ScheduledItemId>()
  // The one that opened by itself stays open when a change puts another at the top.
  const byItself = inOrder.find((i) => i.id === first) ?? inOrder[0], shown = chosen.length > 0 ? chosen : byItself ? [byItself] : []
  if (byItself?.id !== first) setFirst(byItself?.id)
  const [added, setAdded] = useState<ScheduledItemId>()
  const [asking, setAsking] = useSheet<ReadonlyArray<ScheduledItem>>(session)
  const [selectionMode] = useState(() => (canPickSeveral() ? "multiple" as const : "single" as const))
  const main = mainAccount(household)?.id ?? household.ledger.accounts[0]?.id
  const [only] = shown
  // The list's own set, for as long as it's what's shown: it also knows where a run picked with ⇧ begins.
  const [ofList, setOfList] = useState<Iterable<Key>>([])
  const isNarrow = useIsNarrow(), marked = isNarrow ? chosen : shown, one = useRef<HTMLDivElement>(null), withShift = useRef(false), wasAt = useRef(0)
  const keys = [...ofList], isOfList = keys.length === marked.length && marked.every((i) => keys.includes(i.id))

  // Another item begins at its top, and is where the focus goes if what had it is gone.
  const opened = chosen.map((i) => i.id).join(), comesBack = useRef(wasHere)
  useEffect(() => {
    // Back to it, it's as far down as it was left.
    const isLeft = comesBack.current
    comesBack.current = false
    if (!isLeft) {
      one.current?.scrollTo(0, 0)
      // On a phone it's the whole page that scrolls.
      if (isNarrow && opened !== "") one.current?.scrollIntoView({ block: "start" })
      else if (isNarrow) scrollTo(0, wasAt.current)
    }
    const soon = requestAnimationFrame(() => {
      if (opened !== "" && (document.activeElement === document.body || !document.activeElement?.checkVisibility())) one.current?.focus({ preventScroll: true })
    })
    return () => cancelAnimationFrame(soon)
  }, [opened])

  const add = (kind: (typeof kindsOfNew)[number]) => {
    if (main === undefined) return
    const made = newItem(household, kind, main, today, fresh()), why = send(session, made)
    if (why !== undefined) return session.send({ type: "tell", notice: { kind: "problem", text: why } })
    const id = Result.getOrThrow(made).item
    setAdded(id)
    onPick([id])
  }

  return (
    <div className={chosen.length > 0 ? "scheduled has-one" : "scheduled"}>
      <div className="scheduled-list">
        <header className="page-header">
          <div><h1>Scheduled</h1><p className="subtitle">{list.active} active {list.active === 1 ? "item" : "items"}</p></div>
          <MenuTrigger>
            <Button className="button icon" aria-label="New item" isDisabled={main === undefined}><Plus /></Button>
            <Popover placement="bottom end" className="popover">
              <Menu>
                {kindsOfNew.slice(0, 2).map((k) => <MenuItem key={k.id} onAction={() => add(k)}>{k.name}</MenuItem>)}
                <Separator className="separator" />
                {kindsOfNew.slice(2).map((k) => <MenuItem key={k.id} onAction={() => add(k)}>{k.name}</MenuItem>)}
              </Menu>
            </Popover>
          </MenuTrigger>
        </header>
        <dl className="stats">
          <div className="in"><dt className="label">In each month</dt><dd className="figure">≈ {Money.compactMoney(list.inEachMonth)}</dd></div>
          <div><dt className="label">Out each month</dt><dd className="figure">≈ {Money.compactMoney(list.outEachMonth)}</dd>{list.hasMortgage && <dd className="label">Incl. mortgage</dd>}</div>
        </dl>
        {inOrder.length === 0 ? <p className="none">Nothing's scheduled yet. Add your pay and your bills with +, and the forecast expects them.</p> : (
          <div
            onPointerDownCapture={(e) => { withShift.current = e.shiftKey }}
            onKeyDownCapture={(e) => { withShift.current = e.shiftKey }}
            onKeyDown={(e) => { if (e.key === "Delete" || e.key === "Backspace") setAsking(shown) }}
          >
          <ListBox
            aria-label="Scheduled items" selectionMode={selectionMode} selectionBehavior="replace" disallowEmptySelection
            selectedKeys={isOfList ? ofList : marked.map((i) => i.id)}
            onSelectionChange={(keys) => {
              // What's half typed is saved while its item is still open.
              if (one.current?.contains(document.activeElement)) (document.activeElement as HTMLElement).blur()
              setAdded(undefined)
              if (isNarrow) wasAt.current = scrollY
              const picks = inOrder.filter((i) => keys === "all" || keys.has(i.id)).map((i) => i.id)
              const from = marked[0]?.id, to = picks.find((id) => !marked.some((i) => i.id === id))
              // The list only knows where a run begins when that was picked in it.
              if (withShift.current && !isOfList && from !== undefined && to !== undefined) return onPick(run(inOrder, from, to))
              if (keys !== "all") setOfList(keys)
              onPick(picks)
            }}
          >
            {list.groups.map((g) => (
              <ListBoxSection key={g.name} id={g.name}>
                <Header>{g.name} <span className="count">{g.rows.length}</span></Header>
                {g.rows.map((r) => <Row key={r.item.id} row={r} today={today} />)}
              </ListBoxSection>
            ))}
          </ListBox>
          </div>
        )}
      </div>
      <div className="scheduled-one" ref={one} tabIndex={-1} role="region" aria-label={shown.length > 1 ? `${shown.length} items` : only?.name ?? "Item"}>
        <Button className="link to-list" onPress={() => onPick([])}><span className="back"><Chevron /></span> All items</Button>
        {shown.length > 1 ? <Several items={shown} onDelete={() => setAsking(shown)} onClear={() => onPick(only ? [only.id] : [])} />
          : only
          ? <Editor key={only.id} household={household} item={only} today={today} focusName={added === only.id} onSend={sendOrTell(session)} onDelete={() => setAsking([only])} />
          : <div className="editor"><h2>Nothing selected</h2><p className="none">Pick an item on the left to change its amount, dates or weekend rule.</p></div>}
      </div>
      {asking && (
        <DeleteItems
          items={asking} onSend={() => send(session, deleteScheduled(household, asking.map((i) => i.id)))}
          onClose={(isDone) => {
            setAsking(undefined)
            if (!isDone) return
            onPick([])
            requestAnimationFrame(() => document.querySelector<HTMLElement>(".scheduled-list [role=listbox]")?.focus())
          }}
        />
      )}
    </div>
  )
}
