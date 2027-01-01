import type { ReactNode } from "react"
import { Button, Disclosure, DisclosurePanel, Heading } from "react-aria-components"
import { Chevron } from "./icons.tsx"

/** What's filled in once, folded to its name and what it's set to. */
export const Fold = ({ children, id, isOpen, onToggle, says, title }: {
  readonly id: string; readonly title: string; readonly says: string; readonly isOpen: boolean; readonly onToggle: (open: boolean) => void; readonly children: ReactNode
}) => (
  <section aria-labelledby={id}>
    <Disclosure className="fold" isExpanded={isOpen} onExpandedChange={onToggle}>
      <Heading level={2} id={id}><Button slot="trigger"><Chevron />{title}</Button></Heading>
      <p className="mute">{says}</p>
      <DisclosurePanel>{children}</DisclosurePanel>
    </Disclosure>
  </section>
)

/** Brings a part of the page to its top, and the keyboard with it. */
export const goToPart = (id: string): void => void requestAnimationFrame(() => {
  const to = document.getElementById(id), takesFocus = to?.querySelector("button") ?? to
  to?.scrollIntoView({ block: "start" })
  if (takesFocus === to && to && !to.hasAttribute("tabindex")) to.tabIndex = -1
  takesFocus?.focus({ preventScroll: true })
})
