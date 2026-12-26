import { type DragEvent, type ReactNode, useRef, useState } from "react"
import { Button, Menu, MenuItem, Popover, Separator } from "react-aria-components"
import { More } from "./icons.tsx"

export interface Choice {
  readonly name: string
  readonly isOff?: boolean
  readonly onDo: () => void
}

/**
 * Something in the sidebar that has a place among others of its `kind`: it's dragged onto another to take its place, and
 * its menu, by its button, a right-click or the keyboard's menu key, does the same a step at a time. A line goes before each list of
 * choices but the first.
 */
export const Place = ({ as: Tag = "li", children, choices, id, kind, name, onDropped }: {
  readonly as?: "li" | "div"; readonly kind: string; readonly id: string; readonly name: string; readonly children: ReactNode
  readonly choices: ReadonlyArray<ReadonlyArray<Choice>>
  /** Another one was dropped here. */
  readonly onDropped: (id: string) => void
}) => {
  const box = useRef<HTMLElement>(null), [isOpen, setIsOpen] = useState(false), [isOver, setIsOver] = useState(false)
  // The kind is what a drag says of itself before it's dropped, so only what belongs here can be.
  const type = `application/x-financy-${kind}`, fits = (e: DragEvent) => e.dataTransfer.types.includes(type)
  return (
    <Tag
      ref={box as never} className={isOver ? "place over" : "place"} draggable
      onDragStart={(e) => {
        e.stopPropagation()
        e.dataTransfer.setData(type, id)
        e.dataTransfer.effectAllowed = "move"
      }}
      onDragOver={(e) => {
        if (!fits(e)) return
        e.preventDefault()
        setIsOver(true)
      }}
      onDragLeave={(e) => !e.currentTarget.contains(e.relatedTarget as Node | null) && setIsOver(false)}
      onDrop={(e) => {
        setIsOver(false)
        const from = e.dataTransfer.getData(type)
        if (from === "") return
        e.preventDefault()
        if (from !== id) onDropped(from)
      }}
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
