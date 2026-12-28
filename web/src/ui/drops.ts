import { type DragEvent, useState } from "react"

/** What can be dropped somewhere, by the kind a drag says it is, and what that does. */
export interface Drop {
  readonly kind: string
  readonly onDropped: (id: string) => void
}

const typeOf = (kind: string): string => `application/x-financy-${kind}`
export const startDrag = (e: DragEvent, kind: string, id: string): void => {
  e.stopPropagation()
  e.dataTransfer.setData(typeOf(kind), id)
  e.dataTransfer.effectAllowed = "move"
}

/** Makes something a place to drop on. A drag's kind is all it tells before it's dropped, so only what belongs here can be. */
export const useDrops = (drops: ReadonlyArray<Drop>) => {
  const [isOver, setIsOver] = useState(false)
  const fitting = (e: DragEvent) => drops.find((d) => e.dataTransfer.types.includes(typeOf(d.kind)))
  return [isOver, {
    onDragOver: (e: DragEvent) => {
      if (!fitting(e)) return
      e.preventDefault()
      setIsOver(true)
    },
    onDragLeave: (e: DragEvent) => {
      if (!e.currentTarget.contains(e.relatedTarget as Node | null)) setIsOver(false)
    },
    onDrop: (e: DragEvent) => {
      setIsOver(false)
      const drop = fitting(e), from = drop ? e.dataTransfer.getData(typeOf(drop.kind)) : ""
      if (from === "") return
      e.preventDefault()
      drop?.onDropped(from)
    }
  }] as const
}
