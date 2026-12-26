import { type ReactNode, useRef } from "react"
import { Button, Disclosure, DisclosurePanel, Heading } from "react-aria-components"
import type { GroupView } from "../application/account-view.ts"
import { type Arrangement, moved, neighbour, ontoPlaceOf, type Screen, screens, shownScreens, toggled } from "../application/arrangement.ts"
import type { AccountFreshness } from "../application/freshness.ts"
import type { AccountGroupId } from "../contexts/ledger/index.ts"
import { type AccountId, Money } from "../shared-kernel/index.ts"
import { Bars, Cart, Chevron, Bolt, Gear, Grid, Growth, House, Lines, Month, Payday, Pie, Repeat, Sunset, Tray } from "./icons.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { type Choice, Place } from "./place.tsx"
import { LateDot } from "./statements.tsx"

const icons: { readonly [K in Screen]: () => ReactNode } = { overview: Grid, cashFlow: Lines, calendar: Month, scheduled: Repeat, budget: Pie, whereItWent: Bars, bills: Bolt, pay: Payday, investments: Growth, mortgage: House, items: Cart, plan: Sunset, import: Tray }
export const screenName = (id: Screen): string => screens.find((s) => s.id === id)!.name

export interface AccountChoices {
  readonly onSelect: (id: AccountId) => void
  readonly onMove: (id: AccountId, to: AccountId | -1 | 1) => void
  readonly onUpdate: (id: AccountId) => void
  readonly onRecord: (id: AccountId) => void
  readonly freshness: ReadonlyArray<AccountFreshness>
  /** What an account's menu has for the page its statements are on. */
  readonly pageOf: (id: AccountId) => ReadonlyArray<Choice>
}

const Accounts = ({ freshness, group, onMove, onRecord, onSelect, onUpdate, pageOf, selected }: AccountChoices & { readonly group: GroupView; readonly selected: AccountId | undefined }) => (
  <ul aria-label={group.name}>
    {group.accounts.map(({ account: { id, kind, name }, balance }, i) => {
      const of = freshness.find((f) => f.account === id)
      return (
      <Place
        key={id} kind={`account-${group.id}`} id={id} name={name} onDropped={(from) => onMove(from as AccountId, id)}
        choices={[
          [{ name: "Update balance…", onDo: () => onUpdate(id) }, ...(kind === "mortgage" ? [] : [{ name: "Record a transaction…", onDo: () => onRecord(id) }])],
          pageOf(id),
          [{ name: "Move up", isOff: i === 0, onDo: () => onMove(id, -1) }, { name: "Move down", isOff: i === group.accounts.length - 1, onDo: () => onMove(id, 1) }]
        ]}
      >
        <Button className="account" render={(props) => <button {...props as object} title={[Money.formatMoney(balance), ...(of ? [of.explains] : [])].join("\n")} />} {...(selected === id ? { "aria-current": "page" as const } : {})} onPress={() => onSelect(id)}>
          <span className="name">{name}</span>{of?.isLate && <LateDot />}<span className="balance">{Money.formatMoney(balance)}</span>
        </Button>
      </Place>
      )
    })}
  </ul>
)

export const Sidebar = ({ groupOrder, groups, onArrangeGroups, onArrangeScreens, onOpen, screen, screenOrder, selected, ...accounts }: AccountChoices & {
  readonly groups: ReadonlyArray<GroupView>
  readonly screenOrder: Arrangement<Screen>; readonly onArrangeScreens: (next: Arrangement<Screen>) => void
  readonly groupOrder: Arrangement<AccountGroupId>; readonly onArrangeGroups: (next: Arrangement<AccountGroupId>) => void
  /** The open screen. Missing while Cash flow shows an account other than the main one: that one's row is lit instead. */
  readonly screen: Screen | "settings" | undefined
  readonly onOpen: (screen: Screen | "settings") => void
  readonly selected: AccountId | undefined
}) => {
  const shown = shownScreens(screenOrder), isShown = (id: Screen) => shown.includes(id)
  const list = useRef<HTMLUListElement>(null)
  const hide = (id: Screen) => {
    const at = Math.min(shown.indexOf(id), shown.length - 2)
    onArrangeScreens(toggled(screenOrder, id))
    // The one that takes its place.
    whenFocusIsLost(() => list.current?.children[at]?.querySelector("button"))
  }
  const hasAccounts = (id: AccountGroupId) => groups.some((g) => g.id === id)
  return (
    <nav className="sidebar" aria-label="Screens and accounts">
      <p className="app-name">Financy</p>
      <ul className="screens" ref={list}>
        {shown.map((id) => {
          const Icon = icons[id], to = (by: -1 | 1) => ({ isOff: neighbour(screenOrder, id, by, isShown) === undefined, onDo: () => onArrangeScreens(moved(screenOrder, id, by, isShown)) })
          return (
            <Place
              key={id} kind="screen" id={id} name={screenName(id)} onDropped={(from) => onArrangeScreens(ontoPlaceOf(screenOrder, from as Screen, id))}
              choices={[
                [{ name: "Move Up", ...to(-1) }, { name: "Move Down", ...to(1) }],
                [{ name: "Hide from Sidebar", isOff: shown.length === 1, onDo: () => hide(id) }]
              ]}
            >
              <Button {...(screen === id ? { "aria-current": "page" as const } : {})} onPress={() => onOpen(id)}><Icon /><span>{screenName(id)}</span></Button>
            </Place>
          )
        })}
        {/* Always the last, where it can't be moved or hidden. */}
        <li className="settled"><Button {...(screen === "settings" ? { "aria-current": "page" as const } : {})} onPress={() => onOpen("settings")}><Gear /><span>Settings</span></Button></li>
      </ul>
      {groupOrder.order.flatMap((id) => groups.filter((g) => g.id === id)).map((g) => {
        const isFolded = groupOrder.put.has(g.id), fold = () => onArrangeGroups(toggled(groupOrder, g.id))
        const to = (by: -1 | 1) => ({ isOff: neighbour(groupOrder, g.id, by, hasAccounts) === undefined, onDo: () => onArrangeGroups(moved(groupOrder, g.id, by, hasAccounts)) })
        return (
          <Disclosure key={g.id} isExpanded={!isFolded} onExpandedChange={fold} className="group">
            <Place
              as="div" kind="group" id={g.id} name={g.name} onDropped={(from) => onArrangeGroups(ontoPlaceOf(groupOrder, from as AccountGroupId, g.id))}
              choices={[[{ name: isFolded ? "Unfold" : "Fold", onDo: fold }], [{ name: "Move up", ...to(-1) }, { name: "Move down", ...to(1) }]]}
            >
              <Heading level={2}>
                <Button slot="trigger"><Chevron /><span>{g.name}</span><span className="total">{Money.compactMoney(g.total)}</span></Button>
              </Heading>
            </Place>
            <DisclosurePanel><Accounts group={g} selected={selected} {...accounts} /></DisclosurePanel>
          </Disclosure>
        )
      })}
    </nav>
  )
}
