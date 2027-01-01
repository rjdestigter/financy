import { Result } from "effect"
import { useState } from "react"
import { Checkbox } from "react-aria-components"
import { type Alike, fileAlike } from "../application/alike.ts"
import type { Household } from "../contexts/household/index.ts"
import { categoryPath, findAccount } from "../contexts/ledger/index.ts"
import { Days, type RowId } from "../shared-kernel/index.ts"
import { Sheet } from "./amount-and-day.tsx"
import { dealNow } from "./dealing.tsx"
import { MoneyText } from "./money.tsx"
import { type Session, useServices } from "./services.ts"

/** The rest of a payee, after one of its transactions was filed somewhere else. Nothing changes until it's said which. */
export const AlikeSheet = ({ alike, household, onClose, onDone, session }: {
  readonly alike: Alike; readonly household: Household; readonly session: Session; readonly onClose: () => void
  /** What was told of it, with what followed from it, so it isn't offered once more for the ones left out. */
  readonly onDone: (told: string | undefined) => void
}) => {
  const { fresh } = useServices(), { category, next, others, payee } = alike, [kept, setKept] = useState<ReadonlySet<RowId>>(new Set()), [always, setAlways] = useState(others.length === 0)
  const path = categoryPath(household.ledger.categories), to = path(category), from = others[0]?.category, count = others.length - kept.size
  const doesNothing = count === 0 && !(always && next === "ifAsked")
  return (
    <Sheet
      isWide title={`File ${payee} as ${to}`} canSave={!doesNothing} onClose={onClose}
      action={count === 0 ? "Do it from now on" : count === 1 ? "Change 1" : `Change ${count}`}
      {...(others.length === 0 ? {} : { subtitle: `${others.length === 1 ? "This one is" : `These ${others.length} are`} ${from === undefined ? "without a category" : `in ${path(from)}`} now. Untick any that should stay there.` })}
      onSave={() => {
        const dealt = fileAlike(household, alike, new Set(others.map((r) => r.row).filter((r) => !kept.has(r))), always && next === "ifAsked", fresh())
        dealNow(session, dealt)
        if (Result.isSuccess(dealt)) onDone(session.getSnapshot().context.told?.step.of)
        onClose()
      }}
    >
      {others.length > 1 && (
        <Checkbox className="checkbox every" isSelected={kept.size === 0} isIndeterminate={kept.size > 0 && count > 0} onChange={(isOn) => setKept(new Set(isOn ? [] : others.map((r) => r.row)))}>
          <span className="box" aria-hidden="true" />All of them
        </Checkbox>
      )}
      {others.length > 0 && (
        <ul className="same-words">
          {others.map((r) => (
            <li key={r.row}>
              <Checkbox
                className="checkbox" isSelected={!kept.has(r.row)} aria-label={`Change ${r.payee} on ${Days.mediumDate(r.day)}`}
                onChange={(isOn) => setKept(new Set(isOn ? [...kept].filter((k) => k !== r.row) : [...kept, r.row]))}
              >
                <span className="box" aria-hidden="true" />
              </Checkbox>
              <span className="when">{Days.mediumDate(r.day)}</span>
              <span className="what"><span className="name">{r.payee}</span><span className="detail">{findAccount(household.ledger, r.account)?.name}</span></span>
              <MoneyText cents={r.amount} sign />
            </li>
          ))}
        </ul>
      )}
      {next === "ifAsked" && (
        <Checkbox className="checkbox" isSelected={always} onChange={setAlways}><span className="box" aria-hidden="true" />File new ones from {payee} as {to} from now on</Checkbox>
      )}
      {next === "already" && <p className="hint">New ones from {payee} go to {to} by themselves from now on.</p>}
    </Sheet>
  )
}
