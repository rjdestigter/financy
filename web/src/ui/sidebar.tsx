import { type ReactNode, useRef, useState } from "react"
import { Button, Disclosure, DisclosurePanel, Heading } from "react-aria-components"
import { type Arrangement, moved, neighbour, ontoPlaceOf, type Screen, screens, shownScreens, toggled } from "../application/arrangement.ts"
import type { AccountFreshness } from "../application/freshness.ts"
import {
  type HeadingId, isSection, nameProblem, placesFor, putIn, renamed, type SectionId, sectionOf, type Sections, type SidebarGroup, takenOut, withoutSection, withSection
} from "../application/sections.ts"
import { type AccountGroupId, accountGroups, groupOf } from "../contexts/ledger/index.ts"
import { type AccountId, Money } from "../shared-kernel/index.ts"
import { Bars, Bolt, Cart, Chevron, Gear, Grid, Growth, History, House, Lines, Month, Payday, Pie, Plus, Repeat, Sunset, Tray } from "./icons.tsx"
import { type Drop, useDrops } from "./drops.ts"
import { whenFocusIsLost } from "./focus.ts"
import { NameSection } from "./name-section.tsx"
import { type Choice, Place } from "./place.tsx"
import { LateDot } from "./statements.tsx"

const icons: { readonly [K in Screen]: () => ReactNode } = { overview: Grid, cashFlow: Lines, calendar: Month, scheduled: Repeat, budget: Pie, whereItWent: Bars, bills: Bolt, pay: Payday, investments: Growth, mortgage: House, items: Cart, plan: Sunset, import: Tray, activity: History }
export const screenName = (id: Screen): string => screens.find((s) => s.id === id)!.name

export interface AccountChoices {
  readonly onSelect: (id: AccountId) => void
  /** Takes the place of another one of its group. */
  readonly onMove: (id: AccountId, onto: AccountId) => void
  readonly onUpdate: (id: AccountId) => void
  readonly onRecord: (id: AccountId) => void
  readonly freshness: ReadonlyArray<AccountFreshness>
  /** What an account's menu has for the page its statements are on. */
  readonly pageOf: (id: AccountId) => ReadonlyArray<Choice>
}

/** What a dragged account says it is: a group takes only those of its own kinds, and a section takes any. */
const dragged = (group: AccountGroupId) => `account-${group}`
const accountsFor = (heading: HeadingId, onDropped: (account: AccountId) => void): ReadonlyArray<Drop> =>
  (isSection(heading) ? accountGroups.map((g) => g.id) : [heading]).map((g) => ({ kind: dragged(g), onDropped: (id) => onDropped(id as AccountId) }))

/** A section with nothing in it still has somewhere to drop. */
const EmptySection = ({ drops }: { readonly drops: ReadonlyArray<Drop> }) => {
  const [isOver, dropped] = useDrops(drops)
  return <p className={isOver ? "empty-section over" : "empty-section"} {...dropped}>Drag an account here, or pick this section in an account's menu.</p>
}

const Accounts = ({ freshness, group, onMove, onNewSection, onPut, onRecord, onSelect, onUpdate, pageOf, sections, selected }: AccountChoices & {
  readonly group: SidebarGroup; readonly selected: AccountId | undefined; readonly sections: Sections
  /** Puts one from anywhere here in a section, in the place of another there, or back in the group of its kind. */
  readonly onPut: (id: AccountId, to: HeadingId, onto?: AccountId) => void
  readonly onNewSection: (id: AccountId) => void
}) => {
  const move = (id: AccountId, onto: AccountId) => isSection(group.id) || sectionOf(sections, id) !== undefined ? onPut(id, group.id, onto) : onMove(id, onto)
  if (group.accounts.length === 0) return <EmptySection drops={accountsFor(group.id, (id) => onPut(id, group.id))} />
  return (
    <ul aria-label={group.name}>
      {group.accounts.map(({ account, balance }, i) => {
        const { id, kind, name } = account, of = freshness.find((f) => f.account === id)
        const step = (by: -1 | 1) => {
          const other = group.accounts[i + by]?.account.id
          return { isOff: other === undefined, onDo: () => other !== undefined && move(id, other) }
        }
        return (
        <Place
          key={id} kind={dragged(groupOf(account).id)} id={id} name={name} drops={accountsFor(group.id, (from) => move(from, id))}
          choices={[
            [{ name: "Update balance…", onDo: () => onUpdate(id) }, ...(kind === "mortgage" ? [] : [{ name: "Record a transaction…", onDo: () => onRecord(id) }])],
            pageOf(id),
            [{ name: "Move up", ...step(-1) }, { name: "Move down", ...step(1) }],
            [...placesFor(sections, account).map((to) => ({ name: `Move to ${to.name}`, onDo: () => onPut(id, to.id) })), { name: "Move to a new section…", onDo: () => onNewSection(id) }]
          ]}
        >
          <Button className="account" data-account={id} render={(props) => <button {...props as object} title={[Money.formatMoney(balance), ...(of ? [of.explains] : [])].join("\n")} />} {...(selected === id ? { "aria-current": "page" as const } : {})} onPress={() => onSelect(id)}>
            <span className="name">{name}</span>{of?.isLate && <LateDot />}<span className="balance">{Money.formatMoney(balance)}</span>
          </Button>
        </Place>
        )
      })}
    </ul>
  )
}

/** The section being named: a new one, with the account that goes in it if that's where it began, or one there is. */
type Naming = { readonly isNew: true; readonly account?: AccountId } | { readonly isNew: false; readonly section: SectionId; readonly name: string }

export const Sidebar = ({ groupOrder, groups, newId, onArrangeGroups, onArrangeScreens, onOpen, onSections, screen, screenOrder, sections, selected, ...accounts }: AccountChoices & {
  readonly groups: ReadonlyArray<SidebarGroup>
  readonly sections: Sections; readonly onSections: (next: Sections) => void; readonly newId: () => string
  readonly screenOrder: Arrangement<Screen>; readonly onArrangeScreens: (next: Arrangement<Screen>) => void
  readonly groupOrder: Arrangement<HeadingId>; readonly onArrangeGroups: (next: Arrangement<HeadingId>) => void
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
  const isListed = (id: HeadingId) => groups.some((g) => g.id === id)
  const [naming, setNaming] = useState<Naming>(), nav = useRef<HTMLElement>(null)
  /** It went to another list, so it's looked for again. */
  const toTheAccount = (id: AccountId) => whenFocusIsLost(() => nav.current?.querySelector<HTMLElement>(`[data-account="${CSS.escape(id)}"]`))
  const put = (id: AccountId, to: HeadingId, onto?: AccountId) => {
    onSections(isSection(to) ? putIn(sections, id, to, onto) : takenOut(sections, id))
    // Unfolded, to see where it went.
    if (groupOrder.put.has(to)) onArrangeGroups(toggled(groupOrder, to))
    toTheAccount(id)
  }
  const add = (name: string, account?: AccountId) => {
    const id: SectionId = `section-${newId()}`, all = withSection(sections, id, name)
    onSections(account === undefined ? all : putIn(all, account, id))
    // Last, whatever the others' order: right above the button that made it.
    onArrangeGroups({ ...groupOrder, order: [...groupOrder.order, id] })
    if (account !== undefined) toTheAccount(account)
  }
  const remove = (id: SectionId) => {
    onSections(withoutSection(sections, id))
    whenFocusIsLost(() => nav.current?.querySelector<HTMLElement>(".new-section"))
  }
  return (
    <nav ref={nav} className="sidebar" aria-label="Screens and accounts">
      <p className="app-name">Financy</p>
      <ul className="screens" ref={list}>
        {shown.map((id) => {
          const Icon = icons[id], to = (by: -1 | 1) => ({ isOff: neighbour(screenOrder, id, by, isShown) === undefined, onDo: () => onArrangeScreens(moved(screenOrder, id, by, isShown)) })
          return (
            <Place
              key={id} kind="screen" id={id} name={screenName(id)} drops={[{ kind: "screen", onDropped: (from) => onArrangeScreens(ontoPlaceOf(screenOrder, from as Screen, id)) }]}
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
        const to = (by: -1 | 1) => ({ isOff: neighbour(groupOrder, g.id, by, isListed) === undefined, onDo: () => onArrangeGroups(moved(groupOrder, g.id, by, isListed)) })
        const own = isSection(g.id) ? g.id : undefined
        return (
          <Disclosure key={g.id} isExpanded={!isFolded} onExpandedChange={fold} className="group">
            <Place
              as="div" kind="group" id={g.id} name={g.name}
              drops={[
                { kind: "group", onDropped: (from) => onArrangeGroups(ontoPlaceOf(groupOrder, from as HeadingId, g.id)) },
                ...accountsFor(g.id, (id) => sectionOf(sections, id) !== own && put(id, g.id))
              ]}
              choices={[
                [{ name: isFolded ? "Unfold" : "Fold", onDo: fold }], [{ name: "Move up", ...to(-1) }, { name: "Move down", ...to(1) }],
                own === undefined ? [] : [{ name: "Rename…", onDo: () => setNaming({ isNew: false, section: own, name: g.name }) }, { name: "Remove section", onDo: () => remove(own) }]
              ]}
            >
              <Heading level={2}>
                <Button slot="trigger"><Chevron /><span className="name">{g.name}</span><span className="total">{Money.compactMoney(g.total)}</span></Button>
              </Heading>
            </Place>
            <DisclosurePanel><Accounts group={g} selected={selected} sections={sections} onPut={put} onNewSection={(account) => setNaming({ isNew: true, account })} {...accounts} /></DisclosurePanel>
          </Disclosure>
        )
      })}
      <Button className="link with-icon new-section" onPress={() => setNaming({ isNew: true })}><Plus />New section</Button>
      {naming && (
        <NameSection
          title={naming.isNew ? "New section" : "Rename section"} does={naming.isNew ? "Add" : "Rename"} name={naming.isNew ? "" : naming.name}
          problemWith={(name) => nameProblem(sections, name, naming.isNew ? undefined : naming.section)}
          onName={(name) => naming.isNew ? add(name, naming.account) : onSections(renamed(sections, naming.section, name))} onClose={() => setNaming(undefined)}
        />
      )}
    </nav>
  )
}
