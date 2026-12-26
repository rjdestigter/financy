import type { DateValue } from "@internationalized/date"
import { useState } from "react"
import { type Account, isDebt } from "../contexts/ledger/index.ts"
import { type Cents, Days, Money } from "../shared-kernel/index.ts"
import { AmountField, DayField, fromDateValue, readAmount, Sheet, toDateValue } from "./amount-and-day.tsx"
import { showCents } from "./field-number.ts"
import { type Session, useServices } from "./services.ts"

/** Debts are typed as what's owed: 350 owed is a balance of −350, and a minus sign means it's in credit. */
export const UpdateBalance = ({ account, balance, onClose, session }: {
  readonly account: Account; readonly balance: Cents; readonly session: Session; readonly onClose: () => void
}) => {
  const services = useServices()
  const today = services.today()
  const owed = isDebt(account)
  const [typed, setTyped] = useState(() => showCents(owed ? Money.negate(balance) : balance))
  const [day, setDay] = useState<DateValue | null>(() => toDateValue(today))
  const [tried, setTried] = useState(false)
  const read = readAmount(typed)
  const dayProblem = day === null ? "Fill in the whole date." : fromDateValue(day) > today ? "Pick today or an earlier day." : undefined

  const save = () => {
    setTried(true)
    if (!("amount" in read) || day === null || dayProblem) return
    const known = { amount: owed ? Money.negate(read.amount) : read.amount, day: fromDateValue(day), setAt: services.now() }
    session.send({
      type: "change",
      says: `${account.name}'s balance is ${Money.formatMoney(known.amount)} as of ${Days.mediumDate(known.day)}.`,
      command: {
        domain: "ledger",
        command: { kind: "setKnownBalance", account: account.id, adjustment: services.newEntryId(), today, known }
      }
    })
    onClose()
  }

  return (
    <Sheet title={`Update ${account.name}`} action="Save" onSave={save} onClose={onClose}>
      <div className="fields">
        <AmountField
          label={owed ? "Owed" : "Balance"} value={typed} onChange={setTyped}
          problem={tried && "problem" in read ? read.problem : undefined}
          hint={owed ? "As your statement shows it. A minus sign means it's in credit." : undefined}
        />
        <DayField label="At the end of" value={day} onChange={setDay} max={today} problem={tried ? dayProblem : undefined} />
      </div>
      <p className="hint">Transactions after that day are added to it.</p>
    </Sheet>
  )
}
