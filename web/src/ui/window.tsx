import { Result } from "effect"
import { useEffect, useMemo, useRef, useState } from "react"
import { Button, Menu, MenuItem, MenuTrigger, Popover } from "react-aria-components"
import { type Alike, alikeAfter, offerWords } from "../application/alike.ts"
import { groupsToday, mainAccount, moveAccount } from "../application/account-view.ts"
import { hiddenScreens, isUsual, type Screen, shownScreens, usualArrangement, usualScreens, withAScreen } from "../application/arrangement.ts"
import { downloadsStatements, freshness } from "../application/freshness.ts"
import { overview } from "../application/overview.ts"
import { suggestedWith } from "../application/review.ts"
import { type HeadingId, isSection, sidebarGroups } from "../application/sections.ts"
import { groupFrom, linksToSettings, type LinkToSettings, placeNamed, type SettingsGroup, type SettingsPlace } from "../application/settings-groups.ts"
import type { Span } from "../application/period.ts"
import type { Page } from "../application/places.ts"
import { isSaving } from "../application/session.ts"
import type { Household } from "../contexts/household/index.ts"
import type { SuggestedName } from "../contexts/importing/index.ts"
import { type AccountGroupId, accountGroups, findAccount } from "../contexts/ledger/index.ts"
import { type AccountId, type Day, type ScheduledItemId } from "../shared-kernel/index.ts"
import { BudgetScreen } from "./budget.tsx"
import { CalendarScreen } from "./calendar.tsx"
import { ImportScreen } from "./import.tsx"
import { InvestmentsScreen } from "./investments.tsx"
import { ItemsScreen } from "./items.tsx"
import { WhereItWentScreen } from "./where-it-went.tsx"
import { useImporting } from "./use-importing.tsx"
import { CashFlowScreen } from "./cash-flow.tsx"
import { Chevron, Magnifier, More, Stacked } from "./icons.tsx"
import { AlikeSheet } from "./alike-sheet.tsx"
import { dealNow } from "./dealing.tsx"
import { Find } from "./find.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { KeptCopies } from "./kept-copies.tsx"
import { Kept } from "./kept.ts"
import { useOpenFile } from "./open-file.ts"
import { type Session, type SessionSnapshot, useServices, useToday } from "./services.ts"
import { OpenScheduled } from "./open-scheduled.ts"
import { OpenPrivacy, OpenSettings, useOpenSettings } from "./open-settings.ts"
import { OverviewScreen } from "./overview.tsx"
import { withoutSuggestion } from "./rules.tsx"
import { BillsScreen } from "./bills.tsx"
import { MortgageScreen } from "./mortgage.tsx"
import { PayScreen } from "./pay.tsx"
import { PlanScreen } from "./plan.tsx"
import { PrivacyScreen } from "./privacy.tsx"
import { ScheduledScreen } from "./scheduled.tsx"
import { Sidebar } from "./sidebar.tsx"
import { SidebarPlace } from "./sidebar-place.tsx"
import { DownloadPage, pageChoices } from "./statements.tsx"
import { Banner, usePutAway } from "./banner.tsx"
import { ActivityScreen } from "./activity.tsx"
import { AssistantQuestions } from "./assistant-questions.tsx"
import { type Landing, SettingsScreen } from "./settings.tsx"
import { useCopyOut } from "./taking-out.tsx"
import { SuggestName } from "./suggest-name.ts"
import { useTransactions } from "./transaction-sheet.tsx"
import { useIsNarrow } from "./use-narrow.ts"
import { usePlaces } from "./use-places.ts"
import { useSheet } from "./use-sheet.ts"
import { useDownloads } from "./use-downloads.ts"
import { useWealthsimple } from "./use-wealthsimple.ts"
import { useCheckIn } from "./use-check-in.ts"
import { useMenuBar } from "./use-menu-bar.ts"
import { useArrangement } from "./use-arrangement.ts"
import { useSections } from "./use-sections.ts"
import { type Command, useCommands } from "./use-commands.ts"
import { UpdateBalance } from "./update-balance.tsx"

const usualGroups: ReadonlyArray<AccountGroupId> = accountGroups.map((g) => g.id)

/** Without an account there's nothing to show yet. */
const NoAccount = ({ says, screen, title }: { readonly screen: string; readonly title: string; readonly says: string }) => {
  const openSettings = useOpenSettings()
  return (
    <>
      <h1>{screen}</h1>
      <div className="empty">
        <h2>{title}</h2>
        <p className="detail">{says}</p>
        <div className="buttons-row start"><Button className="button" onPress={() => openSettings("firstAccount")}>Open Settings</Button></div>
      </div>
    </>
  )
}

/** Settings opens where it was last on this computer, or where a link says. */
const useSettingsAt = ({ place, visit }: Pick<ReturnType<typeof usePlaces>, "place" | "visit">) => {
  const { preferences } = useServices(), [landing, setLanding] = useState<Landing>(), group = place.group ?? groupFrom(preferences.read("settingsGroup"))
  const go = (group: SettingsGroup, landing?: Landing) => {
    preferences.write("settingsGroup", group)
    setLanding(landing)
    visit({ page: "settings", group }, { fromTop: true })
  }
  // What a link opened there is for once.
  if (landing && (place.page !== "settings" || group !== placeNamed(landing.place).group)) setLanding(undefined)
  const show = (to: SettingsPlace, account?: AccountId) => go(placeNamed(to).group, { place: to, account })
  return { group, landing, go, show, land: (link: LinkToSettings, account?: AccountId) => show(linksToSettings[link], account) }
}

const HouseholdMenu = ({ household, session, state }: {
  readonly household: Household; readonly session: Session; readonly state: SessionSnapshot
}) => {
  const exportCopy = useCopyOut(household), openFile = useOpenFile(session)
  const picker = useRef<HTMLInputElement>(null)
  const [showsCopies, setShowsCopies] = useState(false)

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
  const services = useServices(), today = useToday(), { dayOf } = services
  /** Where the keyboard was before finding, to go back to when what was found is closed. */
  const before = useRef<Element>(null), page = useRef<HTMLElement>(null)
  const places = usePlaces(page, state.context.opened), { amend, place, visit } = places, { account: picked, page: screen, scheduled = [] } = place, settings = useSettingsAt(places)
  const looking = place.looking ?? { day: today, span: "day" }, kept = useMemo(() => new Map<string, unknown>(), [state.context.opened])
  /** Sent to the budget to build one. */
  const [builds, setBuilds] = useState(false)
  if (builds && screen !== "budget") setBuilds(false)
  const [updating, setUpdating] = useState<AccountId>()
  useDownloads(session, services.downloads, household.preferences.importFromDownloads === true, state.context.opened)
  const wealthsimple = useWealthsimple(session, household)
  const [paging, setPaging] = useSheet<AccountId>(session)
  const [keptScreens, arrangeScreens] = useArrangement("screens", usualScreens), screenOrder = withAScreen(keptScreens)
  const [sections, keepSections] = useSections(), usualHeadings: ReadonlyArray<HeadingId> = [...usualGroups, ...sections.map((s) => s.id)]
  const [groupOrder, arrangeGroups] = useArrangement("groups", usualHeadings)
  const [filingAlike, setFilingAlike] = useSheet<Alike>(session), [filedAlike, setFiledAlike] = useState<string>()
  const [finding, setFinding] = useSheet<true>(session)
  const isNarrow = useIsNarrow(), [showsSidebar, setShowsSidebar] = useState(false)
  // With room for it beside the page again, it's no longer open over it.
  if (showsSidebar && !isNarrow) setShowsSidebar(false)
  /** On a phone the sidebar is in the way of what was chosen in it. */
  const leaving = <A extends ReadonlyArray<unknown>>(go: (...of: A) => void) => (...of: A) => {
    setShowsSidebar(false)
    go(...of)
  }
  // A balance half typed was for the household that was here. It isn't carried over to another one.
  if (updating && !state.matches("ready")) setUpdating(undefined)
  const groups = useMemo(() => groupsToday(household, today), [household, today])
  const main = mainAccount(household)?.id ?? groups[0]?.accounts[0]?.account.id
  const selected = household.ledger.accounts.find((a) => a.id === picked)?.id ?? main
  const shown = groups.flatMap((g) => g.accounts).find((a) => a.account.id === selected)
  const isUpdated = groups.flatMap((g) => g.accounts).find((a) => a.account.id === updating)
  /** Offered for as long as the app is open. */
  const [suggested = [], setSuggested] = useSheet<ReadonlyArray<SuggestedName>>(session)
  const { onEdit, onRecord, sheet } = useTransactions({ household, session, today }, screen !== "cashFlow" ? main : picked === "all" ? undefined : selected)
  const statements = useMemo(() => freshness(household, today, dayOf), [household, today, dayOf])
  const over = useMemo(() => overview(household, today), [household, today])
  const payday = useCheckIn(household, session, today)
  const menuBar = useMenuBar(household, statements, today)
  // The main account's is the one without a name, so that Back knows the two ways to it as one.
  const openAccount = (id: AccountId) => visit({ page: "cashFlow", account: id === main ? undefined : id })
  /** Cash flow with what moves money around a day in sight. */
  const openCause = (id: AccountId, on: Day) => visit({ page: "cashFlow", account: id === main ? undefined : id, on }, { fromTop: true })
  const openDay = (day: Day, span: Span = "day") => visit({ page: "calendar", looking: { day, span } }, { fromTop: true })
  const openScheduled = (id: ScheduledItemId) => visit({ page: "scheduled", scheduled: [id] }, { fromTop: true })
  /** A page the way it was last seen. Cash flow is the main account's or every account's: the others have a place of their own. */
  const open = (to: Page) => {
    setBuilds(false)
    const last = places.lastOn(to)
    visit(to === "settings" ? { page: to, group: last.group ?? settings.group } : to === "cashFlow" && last.account !== "all" ? { page: to } : last)
  }
  const openSettings = settings.land
  const isDealing = finding !== undefined || sheet !== null
  useEffect(() => {
    if (isDealing || !(before.current instanceof HTMLElement)) return
    const back = before.current
    before.current = null
    whenFocusIsLost(() => (back.isConnected ? back : page.current))
  }, [isDealing])
  const findNow = () => {
    before.current = document.activeElement
    setFinding(true)
  }
  const importing = useImporting({ onAsk: () => open("import"), session, today })
  const run = (command: Command) => {
    if (command === "find") findNow()
    else if (command === "record") onRecord()
    else if (command === "import") importing.onChoose()
    else if (command === "review") {
      open("import")
      requestAnimationFrame(() => document.querySelector<HTMLElement>(".review")?.focus())
    }
    else if (command === "updateBalance") {
      const id = screen === "cashFlow" ? selected : main
      if (id) setUpdating(id)
      else session.send({ type: "tell", notice: { kind: "problem", text: "There's no account to update the balance of yet." } })
    }
    else if (command === "back") history.back()
    else if (command === "forward") history.forward()
    else if (command === "undo" || command === "redo") session.send({ type: command })
    else if (command === "assistants") openSettings("assistantsMenu")
    else {
      open(command.slice("open:".length) as Screen | "settings")
      whenFocusIsLost(() => page.current)
    }
  }
  useCommands(shownScreens(screenOrder), hiddenScreens(screenOrder), run)
  // Offered right after filing one of a payee's, by hand, and not for the ones that were left out on purpose.
  const { told, undo } = state.context, lastStep = told && !told.isUndone && told.step === undo && !undo.run && told.step.of !== filedAlike ? told.step : undefined
  const alike = useMemo(() => lastStep && alikeAfter(lastStep.change.before, lastStep.change.after), [lastStep])
  const putAway = usePutAway(), says = <Banner session={session} state={state} putAway={putAway} offer={alike && { says: offerWords(alike), onTake: () => setFilingAlike(alike) }} />
  const isElsewhere = screen === "cashFlow" && picked !== "all" && selected !== main

  return (
    <Kept value={kept}>
    <SuggestName value={(s) => setSuggested((all = []) => suggestedWith(all, s))}>
    <div className="window">
      <SidebarPlace isNarrow={isNarrow} isOpen={isNarrow && showsSidebar} onOpenChange={setShowsSidebar}>
      <Sidebar
        groups={sidebarGroups(groups, sections)} sections={sections} onSections={keepSections} newId={() => services.fresh().id()}
        screen={isElsewhere ? undefined : screen === "privacy" ? "settings" : screen} selected={isElsewhere ? selected : undefined} onSelect={leaving(openAccount)} onOpen={leaving(open)}
        screenOrder={screenOrder} onArrangeScreens={arrangeScreens} groupOrder={groupOrder} onArrangeGroups={arrangeGroups}
        onUpdate={leaving(setUpdating)} onRecord={leaving(onRecord)} freshness={statements}
        pageOf={(id) => {
          const account = findAccount(household.ledger, id)
          return account && downloadsStatements(household, account) ? pageChoices(household.importing.links.find((l) => l.account === id)?.downloadPage, leaving(() => setPaging(id))) : []
        }}
        onMove={(id, onto) => {
          const dealt = moveAccount(household, id, onto)
          if (dealt) dealNow(session, Result.succeed(dealt))
        }}
      />
      </SidebarPlace>
      <main ref={page} tabIndex={-1}>
        <div className="toolbar">
          <div className="ways">
            {isNarrow && <Button className="button icon to-sidebar" aria-label="Screens and accounts" aria-haspopup="dialog" aria-expanded={showsSidebar} onPress={() => setShowsSidebar(true)}><Stacked /></Button>}
            <Button className="button icon" aria-label="Back" isDisabled={!places.canGoBack} onPress={() => history.back()}><span className="back"><Chevron /></span></Button>
            <Button className="button icon" aria-label="Forward" isDisabled={!places.canGoOn} onPress={() => history.forward()}><Chevron /></Button>
          </div>
          {isSaving(state) && <span className="saving">Saving…</span>}
          <Button className="button icon" aria-label="Find" onPress={findNow}><Magnifier /></Button>
          <HouseholdMenu household={household} session={session} state={state} />
        </div>
        {services.assistants && <AssistantQuestions desk={services.assistants.desk} household={household} />}
        <OpenSettings value={openSettings}>
        <OpenPrivacy value={() => { open("privacy"); whenFocusIsLost(() => document.getElementById("privacy-title")) }}>
        <OpenScheduled value={openScheduled}>
        <div key={state.context.opened} className="page">
          {screen === "overview"
            ? over
              ? <OverviewScreen view={over} payday={payday} household={household} session={session} today={today} onOpenAccount={openAccount} onOpenCause={openCause} onOpenDay={openDay} onReview={() => open("import")} freshness={statements} onImport={importing.onChoose} onPage={setPaging} onOpen={open} onBuild={() => { open("budget"); setBuilds(true) }} />
              : <NoAccount screen="Overview" title="Add a chequing account" says="Overview follows your main chequing account." />
            : screen === "calendar"
            ? (
              <CalendarScreen
                {...looking} household={household} session={session} today={today} onLook={(day, span = looking.span) => amend({ page: "calendar", looking: { day, span } })}
                onOpenAccount={openAccount}
              />
            )
            : screen === "scheduled"
            ? <ScheduledScreen wasHere={places.wasHere} household={household} session={session} today={today} picked={scheduled} onPick={(scheduled) => amend({ page: "scheduled", scheduled })} />
            : screen === "budget"
            ? <BudgetScreen household={household} session={session} today={today} startsBuilding={builds} onEdit={onEdit} onOpen={open} onOpenAccount={openAccount} />
            : screen === "whereItWent"
            ? <WhereItWentScreen says={says} groups={groups} household={household} session={session} today={today} onEdit={onEdit} />
            : screen === "pay"
            ? <PayScreen household={household} session={session} today={today} />
            : screen === "bills"
            ? <BillsScreen household={household} session={session} today={today} />
            : screen === "mortgage"
            ? (
              <MortgageScreen
                household={household} session={session} today={today}
                onConnect={() => openSettings("mortgageAssistant")}
              />
            )
            : screen === "investments"
            ? <InvestmentsScreen household={household} session={session} today={today} onOpenPlan={() => open("plan")} />
            : screen === "plan"
            ? <PlanScreen household={household} session={session} today={today} onOpen={open} />
            : screen === "items"
            ? <ItemsScreen household={household} session={session} today={today} onEdit={onEdit} />
            : screen === "activity"
            ? <ActivityScreen />
            : screen === "settings"
            ? (
              <SettingsScreen
                household={household} session={session} today={today} at={wealthsimple} group={settings.group} landing={settings.landing} onGroup={(group) => settings.go(group)}
                order={groupOrder.order.filter((id) => !isSection(id))} onPage={setPaging} menuBar={menuBar}
                sidebar={{
                  screenOrder, onArrange: arrangeScreens, isUsual: isUsual(screenOrder, usualScreens) && isUsual(groupOrder, usualHeadings),
                  onReset: () => {
                    arrangeScreens(usualArrangement(usualScreens))
                    arrangeGroups(usualArrangement(usualHeadings))
                  }
                }}
              />
            )
            : screen === "privacy"
            ? <PrivacyScreen household={household} session={session} at={wealthsimple} />
            : screen === "import"
            ? (
              <ImportScreen
                household={household} importing={importing} session={session} today={today} onEdit={onEdit} freshness={statements} onPage={setPaging}
                suggested={suggested} onLeaveSuggestion={(s) => setSuggested((all = []) => withoutSuggestion(all, s))}
              />
            )
            : shown
            ? (
              <CashFlowScreen
                account={picked === "all" ? undefined : selected} household={household} session={session} today={today}
                wasHere={places.wasHere} at={place} onPickAccount={(id) => amend({ page: "cashFlow", account: id === undefined ? "all" : id === main ? undefined : id })} onUpdateBalance={() => setUpdating(selected)} onOpenDay={openDay} onOpen={open}
              />
            )
            : (
              <NoAccount screen="Cash flow" title="No accounts yet" says="Add an account in Settings, then import a statement." />
            )}
        </div>
        </OpenScheduled>
        </OpenPrivacy>
        </OpenSettings>
        {says}
      </main>
      {paging && <DownloadPage account={paging} household={household} session={session} onClose={() => setPaging(undefined)} />}
      {isUpdated && <UpdateBalance account={isUpdated.account} balance={isUpdated.balance} session={session} onClose={() => setUpdating(undefined)} />}
      {importing.over}
      {filingAlike && <AlikeSheet alike={filingAlike} household={household} session={session} onClose={() => setFilingAlike(undefined)} onDone={setFiledAlike} />}
      {finding && (
        <Find
          household={household} today={today} onClose={() => setFinding(undefined)}
          onOpen={(row) => {
            setFinding(undefined)
            onEdit(row)
          }}
          onGo={(to) => {
            setFinding(undefined)
            if ("setting" in to) settings.show(to.setting)
            else if (to.page === "cashFlow" && to.account === main) visit({ ...to, account: undefined }, { fromTop: true })
            else if (to.page === "cashFlow" || to.looking || to.scheduled) visit(to, { fromTop: true })
            else open(to.page)
            whenFocusIsLost(() => page.current)
          }}
        />
      )}
      {sheet}
    </div>
    </SuggestName>
    </Kept>
  )
}
