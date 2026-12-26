import { Disclosure, DisclosurePanel, Button, Heading, ListBox, ListBoxItem } from "react-aria-components"
import type { AccountGroup } from "../application/account-view.ts"
import { type AccountId, Money } from "../shared-kernel/index.ts"
import { Chevron } from "./icons.tsx"

export const Sidebar = ({ groups, onSelect, selected }: {
  readonly groups: ReadonlyArray<AccountGroup>; readonly selected: AccountId | undefined; readonly onSelect: (id: AccountId) => void
}) => (
  <nav className="sidebar" aria-label="Accounts">
    <p className="app-name">Financy</p>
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
            disallowEmptySelection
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
