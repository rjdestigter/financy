import { useMemo, useRef, useState } from "react"
import { Dialog, Input, Modal, ModalOverlay } from "react-aria-components"
import { type Found, find, foundWords, nothingTyped } from "../application/find.ts"
import type { Household } from "../contexts/household/index.ts"
import { Days, type RowId } from "../shared-kernel/index.ts"
import { readSought } from "./field-number.ts"
import { Magnifier } from "./icons.tsx"
import { MoneyText } from "./money.tsx"

const Result = ({ found: { amount, day, detail, line, payee }, id, isLit, onLight, onOpen }: {
  readonly found: Found; readonly id: string; readonly isLit: boolean; readonly onOpen: () => void; readonly onLight: () => void
}) => (
  <li id={id} role="option" aria-selected={isLit} className={isLit ? "found lit" : "found"} onPointerMove={onLight} onClick={onOpen}>
    <span className="detail">{Days.mediumDate(day)}</span>
    <span className="what">
      <span className="name">{payee || "No payee"}</span>
      <span className="detail">{line && <><strong>{line.name}</strong> <MoneyText cents={line.amount} sign /> · </>}{detail}</span>
    </span>
    <MoneyText cents={amount} sign />
  </li>
)

/** Finds a recorded transaction in any account. The field keeps the focus: the arrows light a result, and Return opens it. */
export const FindTransaction = ({ household, onClose, onOpen }: {
  readonly household: Household; readonly onClose: () => void; readonly onOpen: (row: RowId) => void
}) => {
  const [typed, setTyped] = useState(""), [lit, setLit] = useState(0), list = useRef<HTMLUListElement>(null)
  const words = useMemo(() => readSought(typed), [typed]), { count, found } = useMemo(() => find(household, words), [household, words])
  const light = (i: number) => {
    setLit(i)
    list.current?.children[i]?.scrollIntoView({ block: "nearest" })
  }
  return (
    <ModalOverlay className="find-over" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Modal className="find">
        <Dialog aria-label="Find a transaction">
          <div className="find-field">
            <Magnifier />
            <Input
              autoFocus role="combobox" aria-expanded={found.length > 0} aria-controls="found" aria-autocomplete="list" aria-label="Find a transaction"
              {...(found.length > 0 ? { "aria-activedescendant": `found-${lit}` } : {})}
              placeholder="Find a transaction: payee, note or amount" value={typed}
              onChange={(e) => {
                setTyped(e.target.value)
                light(0)
              }}
              onKeyDown={(e) => {
                // An input method has the keys until what it's writing is done.
                if (e.nativeEvent.isComposing) return
                const by = e.key === "ArrowDown" ? 1 : e.key === "ArrowUp" ? -1 : undefined
                if (by !== undefined) light(Math.max(0, Math.min(found.length - 1, lit + by)))
                const picked = found[lit]
                if (e.key === "Enter" && picked) onOpen(picked.row)
                if (by !== undefined || e.key === "Enter") e.preventDefault()
              }}
            />
            <span className="hint">Esc closes</span>
          </div>
          <p className="hint" role="status">
            {words.length === 0 ? nothingTyped : count === 0 ? `Nothing matches “${typed.trim()}” in any account.` : foundWords(count)}
          </p>
          <ul ref={list} id="found" role="listbox" aria-label="Transactions found">
            {found.map((f, i) => <Result key={f.row} id={`found-${i}`} found={f} isLit={i === lit} onLight={() => i !== lit && setLit(i)} onOpen={() => onOpen(f.row)} />)}
          </ul>
        </Dialog>
      </Modal>
    </ModalOverlay>
  )
}
