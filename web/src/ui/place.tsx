import { type ReactNode, useRef, useState } from "react"
import { Button, Menu, MenuItem, Popover, Separator } from "react-aria-components"
import { type Drop, startDrag, useDrops } from "./drops.ts"
import { More } from "./icons.tsx"

export interface Choice {
  readonly name: string
  readonly isOff?: boolean
  readonly onDo: () => void
}

/**
 * Something in the sidebar that has a place among others: it's dragged, as its `kind`, onto another to take its place, and
 * its menu, by its button, a right-click or the keyboard's menu key, does the same a step at a time. A line goes before each list of
 * choices but the first.
 */
export const Place = ({ as: Tag = "li", children, choices, drops, id, kind, name }: {
  readonly as?: "li" | "div"; readonly kind: string; readonly id: string; readonly name: string; readonly children: ReactNode
  readonly choices: ReadonlyArray<ReadonlyArray<Choice>>
  /** What of the others can be dropped here. */
  readonly drops: ReadonlyArray<Drop>
}) => {
  const box = useRef<HTMLElement>(null), [isOpen, setIsOpen] = useState(false)
  const [isOver, dropped] = useDrops(drops.map((d) => ({ ...d, onDropped: (from) => from !== id && d.onDropped(from) })))
  return (
    <Tag
      ref={box as never} className={isOver ? "place over" : "place"} draggable
      onDragStart={(e) => startDrag(e, kind, id)} {...dropped}
      onContextMenu={(e) => {
        e.preventDefault()
        setIsOpen(true)
      }}
    >
      {children}
      <Button className="place-menu" aria-label={`Move or change ${name}`} aria-haspopup="menu" aria-expanded={isOpen} onPress={() => setIsOpen(true)}><More /></Button>
      <Popover className="popover" triggerRef={box} isOpen={isOpen} onOpenChange={setIsOpen} placement="bottom start">
        <Menu aria-label={name} autoFocus="first" onClose={() => setIsOpen(false)}>
          {choices.filter((c) => c.length > 0).flatMap((some, i) => [
            ...(i > 0 ? [<Separator key={`line${i}`} className="separator" />] : []),
            ...some.map((c) => <MenuItem key={c.name} isDisabled={c.isOff ?? false} onAction={c.onDo}>{c.name}</MenuItem>)
          ])}
        </Menu>
      </Popover>
    </Tag>
  )
}
