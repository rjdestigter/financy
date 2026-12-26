import { useMemo, useRef, useState } from "react"
import { Button, Menu, MenuItem, MenuTrigger, Popover } from "react-aria-components"
import { accountGroups } from "../application/account-view.ts"
import { mainAccount, overview } from "../application/overview.ts"
import type { Span } from "../application/period.ts"
import { canUndo, isSaving } from "../application/session.ts"
import type { Household } from "../contexts/household/index.ts"
import { type AccountId, type Day, Days, type ScheduledItemId } from "../shared-kernel/index.ts"
import { CalendarScreen } from "./calendar.tsx"
import { CashFlowScreen } from "./cash-flow.tsx"
import { Check, Close, More, Warning } from "./icons.tsx"
import { download, KeptCopies } from "./kept-copies.tsx"
import { useOpenFile } from "./open-file.ts"
import { type Session, type SessionSnapshot, useServices } from "./services.ts"
import { OpenScheduled } from "./open-scheduled.ts"
import { OverviewScreen } from "./overview.tsx"
import { ScheduledScreen } from "./scheduled.tsx"
import { type Screen, Sidebar } from "./sidebar.tsx"
import { UpdateBalance } from "./update-balance.tsx"

/** One place that says what just happened, with the way back while there is one. */
const Banner = ({ session, state }: { readonly session: Session; readonly state: SessionSnapshot }) => {
  const { notice } = state.context
  const [hidden, setHidden] = useState<object>()
  const [last, setLast] = useState(state.context.undo)
  // The words stay after Undo is withdrawn, until something replaces them.
  if (state.context.undo && state.context.undo !== last) setLast(state.context.undo)
  if (notice) {
    // A change that isn't saved keeps its notice, which has the only way to try again.
    const isUnsaved = state.matches({ ready: "unsaved" })
    return (
      <div className={`banner ${notice.kind}`} role="status">
        {notice.kind === "problem" ? <Warning /> : <Check />}
        <span className="message">{notice.text}</span>
        {isUnsaved
          ? <Button className="link" onPress={() => session.send({ type: "tryAgain" })}>Try again</Button>
          : <Button className="close" aria-label="Dismiss" onPress={() => session.send({ type: "putNoticeAway" })}><Close /></Button>}
      </div>
    )
  }
  if (!last || last === hidden) return null
  // Undone: there's nothing left to say.
  if (state.context.household === last.change.before) return null
  return (
    <div className="banner" role="status">
      <Check />
      <span className="message">{last.of}</span>
      {canUndo(state.context) && <Button className="link" onPress={() => session.send({ type: "undo" })}>Undo</Button>}
      <Button className="close" aria-label="Dismiss" onPress={() => setHidden(last)}><Close /></Button>
    </div>
  )
}

const NoChequing = () => (
  <>
    <h1>Overview</h1>
    <p className="none">Overview follows your main chequing account, and this household has none.</p>
  </>
)

const HouseholdMenu = ({ household, session, state }: {
  readonly household: Household; readonly session: Session; readonly state: SessionSnapshot
}) => {
  const { today, writeFile } = useServices()
  const openFile = useOpenFile(session)
  const picker = useRef<HTMLInputElement>(null)
  const [showsCopies, setShowsCopies] = useState(false)

  const exportCopy = () => download(writeFile(household), `Financy ${Days.toIso(today())}.json`)

  return (
    <>
      <input
        ref={picker} type="file" accept=".json,application/json" hidden aria-label="Financy file"
        onChange={(e) => {
          void openFile(e.target.files?.[0])
          e.target.value = ""
        }}
      />
      <MenuTrigger>
        <Button className="button icon" aria-label="Household"><More /></Button>
        <Popover placement="bottom end" className="popover">
          <Menu disabledKeys={state.matches({ ready: "saved" }) ? [] : ["open"]}>
            <MenuItem id="open" onAction={() => picker.current?.click()}>Open another file…</MenuItem>
            <MenuItem id="export" onAction={exportCopy}>Export a copy…</MenuItem>
            <MenuItem id="copies" onAction={() => setShowsCopies(true)}>Kept copies…</MenuItem>
          </Menu>
        </Popover>
      </MenuTrigger>
      {showsCopies && <KeptCopies onClose={() => setShowsCopies(false)} />}
    </>
  )
}

export const Window = ({ household, session, state }: {
  readonly household: Household; readonly session: Session; readonly state: SessionSnapshot
}) => {
  const today = useServices().today()
  const [screen, setScreen] = useState<Screen>("overview")
  const [picked, setPicked] = useState<AccountId | "all">()
  const [looking, setLooking] = useState<{ readonly day: Day; readonly span: Span }>({ day: today, span: "day" })
  const [scheduled, setScheduled] = useState<ReadonlyArray<ScheduledItemId>>([])
  const [updating, setUpdating] = useState(false)
  // A balance half typed was for the household that was here. It isn't carried over to another one.
  if (updating && !state.matches("ready")) setUpdating(false)
  const groups = useMemo(() => accountGroups(household, today), [household, today])
  const main = mainAccount(household)?.id ?? groups[0]?.accounts[0]?.account.id
  const selected = household.ledger.accounts.find((a) => a.id === picked)?.id ?? main
  const shown = groups.flatMap((g) => g.accounts).find((a) => a.account.id === selected)
  const over = useMemo(() => overview(household, today), [household, today])
  const openAccount = (id: AccountId) => {
    setPicked(id)
    setScreen("cashFlow")
  }
  const openDay = (day: Day, span: Span = "day") => {
    setLooking({ day, span })
    setScreen("calendar")
  }
  const openScheduled = (id: ScheduledItemId) => {
    setScheduled([id])
    setScreen("scheduled")
  }
  const isElsewhere = screen === "cashFlow" && picked !== "all" && selected !== main

  return (
    <div className="window">
      <Sidebar
        groups={groups} screen={isElsewhere ? undefined : screen} selected={isElsewhere ? selected : undefined} onSelect={openAccount}
        onOpen={(to) => {
          setScreen(to)
          setPicked(undefined)
        }}
      />
      <main>
        <div className="toolbar">
          {isSaving(state) && <span className="saving">Saving…</span>}
          <HouseholdMenu household={household} session={session} state={state} />
        </div>
        <Banner session={session} state={state} />
        <OpenScheduled value={openScheduled}>
        <div className="page">
          {screen === "overview"
            ? over
              ? <OverviewScreen view={over} household={household} session={session} today={today} onOpenAccount={openAccount} onOpenDay={openDay} />
              : <NoChequing />
            : screen === "calendar"
            ? (
              <CalendarScreen
                {...looking} household={household} session={session} today={today} onLook={(day, span = looking.span) => setLooking({ day, span })}
                onOpenAccount={openAccount}
              />
            )
            : screen === "scheduled"
            ? <ScheduledScreen household={household} session={session} today={today} picked={scheduled} onPick={setScheduled} />
            : shown
            ? (
              <CashFlowScreen
                account={picked === "all" ? undefined : selected} household={household} session={session} today={today}
                onPickAccount={(id) => setPicked(id ?? "all")} onUpdateBalance={() => setUpdating(true)} onOpenDay={openDay}
              />
            )
            : (
              <>
                <h1>Cash flow</h1>
                <p className="none">This household has no accounts yet.</p>
              </>
            )}
        </div>
        </OpenScheduled>
      </main>
      {updating && shown && (
        <UpdateBalance account={shown.account} balance={shown.balance} session={session} onClose={() => setUpdating(false)} />
      )}
    </div>
  )
}
