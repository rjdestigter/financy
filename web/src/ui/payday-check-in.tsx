import { Button, Menu, MenuItem, MenuTrigger, Popover } from "react-aria-components"
import { checkInAsks, checkInLines, whyExtra } from "../application/budget/check-in.ts"
import { toTheScreen } from "./focus.ts"
import { Close, Payday } from "./icons.tsx"
import type { PaydayNow } from "./use-check-in.ts"

/** Accounts with a button of their own. The rest are under "Another account…". */
const buttons = 2

/** After a pay lands: what came in, what goes out before the next, and where what's extra should go. */
export const PaydayCheckIn = ({ now, onHide, onLeave, onMove }: PaydayNow) => {
  const first = now.choices.slice(0, buttons), rest = now.choices.slice(buttons)
  /** The card goes away with the answer. */
  const answering = (work: () => void) => () => {
    work()
    toTheScreen()
  }
  return (
    <section className="check-in" aria-labelledby="check-in">
      <div className="section-title">
        <h2 id="check-in"><Payday />Payday check-in</h2>
        <Button className="close" aria-label="Hide until next payday" onPress={answering(onHide)}><Close /></Button>
      </div>
      {checkInLines(now).map((line) => <p key={line}>{line}</p>)}
      <p className="asks">{checkInAsks(now)}</p>
      <p className="detail">{whyExtra(now)}</p>
      <div className="answers">
        {first.map((a) => <Button key={a.id} className="button prominent" onPress={answering(() => onMove(a))}>Move to {a.name}</Button>)}
        {rest.length > 0 && (
          <MenuTrigger>
            <Button className="button">Another account…</Button>
            <Popover placement="bottom start" className="popover">
              <Menu>{rest.map((a) => <MenuItem key={a.id} onAction={answering(() => onMove(a))}>Move to {a.name}</MenuItem>)}</Menu>
            </Popover>
          </MenuTrigger>
        )}
        <Button className="button" onPress={answering(onLeave)}>Leave it in {now.account.name}</Button>
      </div>
    </section>
  )
}
