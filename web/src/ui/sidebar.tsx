import { Disclosure, DisclosurePanel, Button, Heading, ListBox, ListBoxItem } from "react-aria-components"
import type { AccountGroup } from "../application/account-view.ts"
import { type AccountId, Money } from "../shared-kernel/index.ts"
import type { ReactNode } from "react"
import { Chevron, Grid, Lines, Month, Repeat } from "./icons.tsx"

export type Screen = "overview" | "cashFlow" | "calendar" | "scheduled"
const screens: ReadonlyArray<{ readonly id: Screen; readonly name: string; readonly Icon: () => ReactNode }> = [
  { id: "overview", name: "Overview", Icon: Grid }, { id: "cashFlow", name: "Cash flow", Icon: Lines },
  { id: "calendar", name: "Calendar", Icon: Month }, { id: "scheduled", name: "Scheduled", Icon: Repeat }
]

export const Sidebar = ({ groups, onOpen, onSelect, screen, selected }: {
  readonly groups: ReadonlyArray<AccountGroup>
  /** The open screen. Missing while Cash flow shows an account other than the main one: that one's row is lit instead. */
  readonly screen: Screen | undefined
  readonly onOpen: (screen: Screen) => void
  readonly selected: AccountId | undefined
  readonly onSelect: (id: AccountId) => void
}) => (
  <nav className="sidebar" aria-label="Screens and accounts">
    <p className="app-name">Financy</p>
    <ul className="screens">
      {screens.map(({ Icon, id, name }) => (
        <li key={id}>
          <Button {...(screen === id ? { "aria-current": "page" as const } : {})} onPress={() => onOpen(id)}><Icon /><span>{name}</span></Button>
        </li>
      ))}
    </ul>
    {groups.map((g) => (
      <Disclosure key={g.name} defaultExpanded className="group">
        <Heading level={2}>
          <Button slot="trigger"><Chevron /><span>{g.name}</span><span className="total">{Money.compactMoney(g.total)}</span></Button>
        </Heading>
        <DisclosurePanel>
          <ListBox
            aria-label={g.name}
            selectionMode="single"
            selectedKeys={g.accounts.some((a) => a.account.id === selected) ? [selected!] : []}
            onSelectionChange={(keys) => {
              const picked = keys === "all" ? undefined : g.accounts.find((a) => keys.has(a.account.id))
              if (picked) onSelect(picked.account.id)
            }}
          >
            {g.accounts.map(({ account, balance }) => (
              <ListBoxItem key={account.id} id={account.id} textValue={account.name} className="account">
                <span className="name">{account.name}</span>
                <span className="balance">{Money.formatMoney(balance)}</span>
              </ListBoxItem>
            ))}
          </ListBox>
        </DisclosurePanel>
      </Disclosure>
    ))}
  </nav>
)
