import { type RefObject, useRef } from "react"
import { Button, Menu, MenuItem, MenuTrigger, Popover } from "react-aria-components"
import { receiptsHere, recordReceipt, removeReceipt } from "../application/receipts.ts"
import type { Household } from "../contexts/household/index.ts"
import { type StoredReceipt, totalOf } from "../contexts/purchases/index.ts"
import { type Day, Days, Money, type RowId } from "../shared-kernel/index.ts"
import { dealNow } from "./dealing.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { Check, Clock } from "./icons.tsx"
import { MoneyText } from "./money.tsx"
import { type Session, useServices } from "./services.ts"

/* Receipts: the ones that wait for their payment, and the latest that have it. */

const Told = ({ stored: { fileName, receipt: r }, why }: { readonly stored: StoredReceipt; readonly why?: string | undefined }) => (
  <>
    <span className="what">
      <span className="name">{r.store}</span>
      <span className="detail">{Days.mediumDate(r.date)} · {r.lines.length} {r.lines.length === 1 ? "line" : "lines"} · {fileName}</span>
      {why !== undefined && <span className="why">{why}</span>}
    </span>
    <MoneyText cents={Money.negate(totalOf(r))} sign />
  </>
)

export const Receipts = ({ household, next, onEdit, session, today }: {
  readonly household: Household; readonly session: Session; readonly today: Day; readonly onEdit: (row: RowId) => void
  /** Where the keyboard goes when the last one is gone, and all of this with it. */
  readonly next: RefObject<HTMLElement | null>
}) => {
  const { fresh } = useServices(), here = receiptsHere(household), title = useRef<HTMLHeadingElement>(null)
  if (!here) return null
  /** The one that was dealt with goes, and the keyboard with it. */
  const deal = (dealt: Parameters<typeof dealNow>[1]) => {
    dealNow(session, dealt)
    whenFocusIsLost(() => title.current ?? next.current)
  }
  return (
    <section aria-labelledby="receipts">
      <h2 id="receipts" ref={title} tabIndex={-1}>Receipts</h2>
      <p className="subtitle">{here.says}</p>
      <ul className="receipts">
        {here.waiting.map(({ payable, stored, why }) => {
          const about = `the ${stored.receipt.store} receipt, ${Days.mediumDate(stored.receipt.date)}`
          return (
            <li key={stored.id} className="waiting">
              <Clock />
              <Told stored={stored} why={why} />
              <span className="ways">
                {payable.length > 0 && (
                  <MenuTrigger>
                    <Button className="link" aria-label={`Record ${about}, as paid from`}>Record as paid from…</Button>
                    <Popover className="popover list">
                      <Menu>
                        {payable.map((a) => <MenuItem key={a.id} id={a.id} textValue={a.name} onAction={() => deal(recordReceipt(household, stored.id, a.id, today, fresh()))}>{a.name}</MenuItem>)}
                      </Menu>
                    </Popover>
                  </MenuTrigger>
                )}
                <Button className="link" aria-label={`Remove ${about}`} onPress={() => deal(removeReceipt(household, stored.id))}>Remove</Button>
              </span>
            </li>
          )
        })}
        {here.matched.map(({ row, stored }) => (
          <li key={stored.id}>
            <Check />
            <Told stored={stored} />
            <span className="ways"><Button className="link" aria-label={`Open the transaction of the ${stored.receipt.store} receipt, ${Days.mediumDate(stored.receipt.date)}`} onPress={() => onEdit(row)}>Open transaction</Button></span>
          </li>
        ))}
      </ul>
    </section>
  )
}
