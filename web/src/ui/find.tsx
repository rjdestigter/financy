import { type ReactNode, useLayoutEffect, useMemo, useRef, useState } from "react"
import { Dialog, Input, Modal, ModalOverlay } from "react-aria-components"
import { type Found, find, foundWords, nothingTyped } from "../application/find.ts"
import { litFirst, type Shortcut, shortcuts } from "../application/shortcuts.ts"
import type { Household } from "../contexts/household/index.ts"
import { type Day, Days, type RowId } from "../shared-kernel/index.ts"
import { readSought } from "./field-number.ts"
import { Magnifier } from "./icons.tsx"
import { MoneyText } from "./money.tsx"

const Option = ({ children, id, isLit, onLight, onOpen }: {
  readonly id: string; readonly isLit: boolean; readonly onOpen: () => void; readonly onLight: () => void; readonly children: ReactNode
}) => <li id={id} role="option" aria-selected={isLit} className={`found${isLit ? " lit" : ""}`} onPointerMove={onLight} onClick={onOpen}>{children}</li>

const Transaction = ({ amount, day, detail, line, payee }: Found) => (
  <>
    <span className="detail">{Days.mediumDate(day)}</span>
    <span className="what">
      <span className="name">{payee || "No payee"}</span>
      <span className="detail">{line && <><strong>{line.name}</strong> <MoneyText cents={line.amount} sign /> · </>}{detail}</span>
    </span>
    <MoneyText cents={amount} sign />
  </>
)

/** Finds a recorded transaction in any account, or somewhere to go. The field keeps the focus: the arrows light a result, and Return opens it. */
export const Find = ({ household, onClose, onGo, onOpen, today }: {
  readonly household: Household; readonly today: Day; readonly onClose: () => void; readonly onOpen: (row: RowId) => void; readonly onGo: (to: Shortcut["to"]) => void
}) => {
  const [typed, setTyped] = useState(""), [moved, setMoved] = useState<number>(), list = useRef<HTMLDivElement>(null)
  const words = useMemo(() => readSought(typed), [typed]), { found, tally } = useMemo(() => find(household, words, today), [household, words, today])
  const ways = useMemo(() => shortcuts(household, words, today), [household, words, today])
  const count = ways.length + found.length, lit = moved ?? litFirst(ways, found.length)
  // What's lit to begin with may be further down than fits.
  useLayoutEffect(() => {
    list.current?.scrollTo(0, 0)
    document.getElementById(`found-${lit}`)?.scrollIntoView({ block: "nearest" })
  }, [words])
  const light = (i: number) => {
    setMoved(i)
    document.getElementById(`found-${i}`)?.scrollIntoView({ block: "nearest" })
  }
  const open = (i: number) => {
    const way = ways[i], row = found[i - ways.length]
    if (way) onGo(way.to)
    else if (row) onOpen(row.row)
  }
  const option = (i: number) => ({ id: `found-${i}`, isLit: i === lit, onLight: () => i !== lit && setMoved(i), onOpen: () => open(i) })
  return (
    <ModalOverlay className="find-over" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Modal className="find">
        <Dialog aria-label="Find">
          <div className="find-field">
            <Magnifier />
            <Input
              autoFocus role="combobox" aria-expanded={count > 0} aria-controls="found" aria-autocomplete="list" aria-label="Find"
              {...(count > 0 ? { "aria-activedescendant": `found-${lit}` } : {})}
              placeholder="Payee, category, month, amount or screen" value={typed}
              onChange={(e) => {
                setTyped(e.target.value)
                setMoved(undefined)
              }}
              onKeyDown={(e) => {
                // An input method has the keys until what it's writing is done.
                if (e.nativeEvent.isComposing) return
                const by = e.key === "ArrowDown" ? 1 : e.key === "ArrowUp" ? -1 : undefined
                if (by !== undefined) light(Math.max(0, Math.min(count - 1, lit + by)))
                if (e.key === "Enter") open(lit)
                if (by !== undefined || e.key === "Enter") e.preventDefault()
              }}
            />
            <span className="hint">Esc closes</span>
          </div>
          <p className="hint" role="status">
            {words.length === 0 ? nothingTyped : found.length > 0 ? foundWords(tally) : ways.length > 0 ? `No transactions match “${typed.trim()}”.` : `Nothing matches “${typed.trim()}”.`}
          </p>
          <div ref={list} id="found" className="results" role="listbox" aria-label="What's found">
            {ways.length > 0 && (
              <ul role="group" aria-labelledby="found-ways">
                <li id="found-ways" role="presentation" className="label">Go to</li>
                {ways.map((w, i) => (
                  <Option key={w.key} {...option(i)}>
                    <span className="what"><span className="name">{w.name}</span><span className="detail">{w.detail}</span></span>
                  </Option>
                ))}
              </ul>
            )}
            {found.length > 0 && (
              <ul role="group" aria-labelledby="found-rows">
                <li id="found-rows" role="presentation" className="label">Transactions</li>
                {found.map((f, i) => <Option key={f.row} {...option(ways.length + i)}><Transaction {...f} /></Option>)}
              </ul>
            )}
          </div>
        </Dialog>
      </Modal>
    </ModalOverlay>
  )
}
