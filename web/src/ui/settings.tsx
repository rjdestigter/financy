import { type ReactNode, useEffect } from "react"
import { Button } from "react-aria-components"
import { groupNamed, placesIn, type SettingsGroup, settingsGroups, type SettingsPlace } from "../application/settings-groups.ts"
import { nameInASentence } from "../contexts/calendar/index.ts"
import type { Household } from "../contexts/household/index.ts"
import type { AccountGroupId } from "../contexts/ledger/index.ts"
import type { AccountId, Day } from "../shared-kernel/index.ts"
import { ConnectAssistant, WhatTheyDid, WhatTheyMay } from "./assistants.tsx"
import type { Session } from "./services.ts"
import { AccountsEditor } from "./settings-accounts.tsx"
import { Copies, DataFile, StartOver, WhoCanSee } from "./settings-data.tsx"
import { HowFarAhead, LowBalances } from "./settings-alerts.tsx"
import { CategoriesEditor } from "./settings-categories.tsx"
import { Holidays, LivesIn } from "./settings-days-off.tsx"
import { About, HiddenScreens, InTheMenuBar, LightOrDark, type SidebarHere } from "./settings-look.tsx"
import { headingOf, SettingsSection } from "./settings-parts.tsx"
import type { MenuBar } from "./use-menu-bar.ts"
import type { AtWealthsimpleNow } from "./use-wealthsimple.ts"
import { WealthsimpleSettings } from "./wealthsimple.tsx"

/* What Financy knows and how it looks, in groups: one is open, beside the list of them all. */

export interface OfSettings {
  readonly household: Household
  readonly session: Session
  readonly today: Day
  /** Says where an account's statements are downloaded. */
  readonly onPage: (account: AccountId) => void
}
/** Where a link lands: a section, or one account in it. A new one each time. */
export interface Landing { readonly place: SettingsPlace; readonly account: AccountId | undefined }
interface Shown extends OfSettings { readonly at: AtWealthsimpleNow; readonly order: ReadonlyArray<AccountGroupId>; readonly landing: Landing | undefined; readonly menuBar: MenuBar | undefined; readonly sidebar: SidebarHere }

const abouts: Readonly<Record<SettingsGroup, string>> = {
  accounts: "What Financy keeps track of, and what's in each account today. Click one to change it. Importing statements keeps balances up to date, so you'll rarely need to.",
  alerts: "When Financy warns you, and how far ahead it looks.",
  categories: "The names your spending and income are sorted under, up to three levels, like Utilities › Electricity › Usage. Archive one you've stopped using and its history stays.",
  whereYouLive: "Your province and its holidays. They set your tax, and the days your pay and bills move.",
  assistants: "An assistant like Claude can do chores in Financy for you, like adding the receipts, bills and statements you hand it. Seeing your money and making changes are off until you turn them on.",
  privacy: "Where your finances are kept, who can see them, and how to take them with you. You bring bank statements in yourself. Financy signs in somewhere only if you connect Wealthsimple.",
  look: "How Financy looks. These choices stay on this computer.",
  about: "What Financy's figures are, and what they aren't."
}

/** Every section there is, so none can be left out. Without a line of its own, its group's or its title has said it. */
const sections: Readonly<Record<SettingsPlace, { readonly about?: string | ((h: Household) => string); readonly content: (of: Shown) => ReactNode }>> = {
  accounts: { content: ({ landing, ...of }) => <AccountsEditor {...of} opens={landing?.account} /> },
  wealthsimple: { about: "Sign in, and Financy keeps your Wealthsimple accounts up to date for you. It only reads: it can't trade or move money.", content: (of) => <WealthsimpleSettings {...of} /> },
  lowBalances: { about: "Tick an account, and Overview warns you when it's expected to drop below the amount you pick.", content: (of) => <LowBalances {...of} /> },
  howFarAhead: { about: "How far ahead Financy looks for low balances, and how far its everyday forecast runs. The Plan screen always looks further.", content: (of) => <HowFarAhead {...of} /> },
  categories: { content: (of) => <CategoriesEditor {...of} /> },
  province: {
    about: "Pick where you live. It sets your holidays, the tax on your pay and in your retirement plan, and the benefits for seniors Financy knows about. Quebec's own tax isn't built yet.",
    content: (of) => <LivesIn {...of} />
  },
  holidays: {
    about: ({ daysOff }) => `The days off in ${nameInASentence(daysOff.province)}. When banks are closed, a bill or mortgage payment moves to another day. When there's no payroll, your pay moves. Tick or untick a day to match your bank or employer.`,
    content: (of) => <Holidays {...of} />
  },
  connectAssistant: { about: "Works with Claude, and with any other AI app that supports MCP.", content: (of) => <ConnectAssistant {...of} /> },
  assistantSwitches: { content: (of) => <WhatTheyMay {...of} /> },
  assistantHistory: { content: (of) => <WhatTheyDid {...of} /> },
  whoCanSee: { about: "Only you, unless you connect an AI assistant or Wealthsimple.", content: () => <WhoCanSee /> },
  dataFile: { about: "The version before your last change is kept beside it, as household.backup.json.", content: (of) => <DataFile {...of} /> },
  copies: { about: "Save everything as a file Financy can open again, or just your transactions as a spreadsheet. Bills and pay statements you've attached aren't in either one.", content: (of) => <Copies {...of} /> },
  startOver: { about: "Replaces everything in this file with the starting data. Save a copy first if you might want it back.", content: (of) => <StartOver {...of} /> },
  appearance: { about: "Match your computer, or keep Financy light or dark.", content: () => <LightOrDark /> },
  menuBar: { about: "What's yours to spend until payday, at the edge of your screen. It's the same figure Budget shows. Anyone nearby can see it.", content: ({ menuBar }) => <InTheMenuBar menuBar={menuBar} /> },
  sidebar: {
    about: "Drag a screen up or down the sidebar to move it, or right-click it to move or hide it. Hidden screens are listed here. Drag a group of accounts by its heading to move it, or click the heading to fold it. New section, under them, makes one of your own: drag any account to it. That only changes the sidebar, not what an account counts as.",
    content: ({ sidebar }) => <HiddenScreens sidebar={sidebar} />
  },
  about: { content: () => <About /> }
}

export const SettingsScreen = ({ group, onGroup, ...of }: Shown & { readonly group: SettingsGroup; readonly onGroup: (group: SettingsGroup) => void }) => {
  const { household, landing } = of
  // After the window has put a new screen at its top.
  useEffect(() => {
    if (!landing) return
    const target = document.getElementById(landing.account === undefined ? headingOf(landing.place) : `row-${landing.account}`)
    target?.scrollIntoView({ block: "start" })
    target?.focus({ preventScroll: true })
  }, [landing])
  return (
    <div className="settings">
      <nav aria-label="Settings groups">
        <h1>Settings</h1>
        <ul>{settingsGroups.map((g) => <li key={g.id}><Button {...(g.id === group ? { "aria-current": "page" as const } : {})} onPress={() => onGroup(g.id)}>{g.name}</Button></li>)}</ul>
      </nav>
      {/* Another group starts with nothing open in it. */}
      <div key={group} className="settings-group">
        <h2 id="settings-group" className="group-title" tabIndex={-1}>{groupNamed(group).name}</h2>
        <p className="subtitle">{abouts[group]}</p>
        {placesIn(group).map(({ id }) => {
          const { about, content } = sections[id]
          return <SettingsSection key={id} place={id} about={typeof about === "function" ? about(household) : about}>{content(of)}</SettingsSection>
        })}
      </div>
    </div>
  )
}
