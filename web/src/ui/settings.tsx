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
import { HowFarAhead, LowBalances } from "./settings-alerts.tsx"
import { CategoriesEditor } from "./settings-categories.tsx"
import { Holidays, LivesIn } from "./settings-days-off.tsx"
import { headingOf, SettingsSection } from "./settings-parts.tsx"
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
interface Shown extends OfSettings { readonly at: AtWealthsimpleNow; readonly order: ReadonlyArray<AccountGroupId>; readonly landing: Landing | undefined }

const abouts: Readonly<Record<SettingsGroup, string>> = {
  accounts: "What Financy keeps track of, and what's in each account today. Click one to change it. Importing statements keeps balances up to date, so you'll rarely need to.",
  alerts: "When Financy warns you, and how far ahead it looks.",
  categories: "The names your spending and income are sorted under, up to three levels, like Utilities › Electricity › Usage. Archive one you've stopped using and its history stays.",
  whereYouLive: "Your province and its holidays. They set your tax, and the days your pay and bills move.",
  assistants: "An assistant like Claude can do chores in Financy for you, like adding the receipts, bills and statements you hand it. Seeing your money and making changes are off until you turn them on."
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
  assistantHistory: { content: (of) => <WhatTheyDid {...of} /> }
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
