import { CalendarDate, type DateValue } from "@internationalized/date"
import { useState } from "react"
import {
  Button, DateField, DateInput, DateSegment, Dialog, FieldError, Form, Heading, Input, Label, Modal, Text, TextField
} from "react-aria-components"
import { type Account, isDebt } from "../contexts/ledger/index.ts"
import { type Cents, Days, Money } from "../shared-kernel/index.ts"
import { readNumber, showCents } from "./field-number.ts"
import { type Session, useServices } from "./services.ts"

const toDateValue = (d: Days.Day): DateValue => {
  const { day, month, year } = Days.civil(d)
  return new CalendarDate(year, month, day)
}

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
  const dollars = readNumber(typed)
  const amount = dollars === undefined ? undefined : Money.centsFromDollars(dollars)
  const isReady = day !== null && day.compare(toDateValue(today)) <= 0

  const save = () => {
    setTried(true)
    if (amount === undefined || !isReady) return
    session.send({
      type: "change",
      says: `${account.name}'s balance is ${Money.formatMoney(owed ? Money.negate(amount) : amount)} as of ${Days.mediumDate(Days.day(day.year, day.month, day.day))}.`,
      command: {
        domain: "ledger",
        command: {
          kind: "setKnownBalance",
          account: account.id,
          adjustment: services.newEntryId(),
          today,
          known: {
            amount: owed ? Money.negate(amount) : amount,
            day: Days.day(day.year, day.month, day.day),
            setAt: services.now()
          }
        }
      }
    })
    onClose()
  }

  return (
    <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog>
        <Form onSubmit={(e) => { e.preventDefault(); save() }} validationBehavior="aria">
          <Heading slot="title">Update {account.name}</Heading>
          <div className="fields">
            <TextField value={typed} onChange={setTyped} isInvalid={tried && amount === undefined} autoFocus>
              <Label>{owed ? "Owed" : "Balance"}</Label>
              <Input className="input amount" inputMode="decimal" placeholder="0.00" onFocus={(e) => e.target.select()} />
              {owed && <Text slot="description" className="hint">As your statement shows it. A minus sign means it's in credit.</Text>}
              <FieldError className="field-error">{dollars === undefined ? `Type an amount, such as ${showCents(125_000)}.` : "That's more than Financy can keep: a billion dollars at most."}</FieldError>
            </TextField>
            <DateField value={day} onChange={setDay} maxValue={toDateValue(today)} isInvalid={tried && !isReady}>
              <Label>At the end of</Label>
              <DateInput className="input">{(segment) => <DateSegment segment={segment} />}</DateInput>
              <FieldError className="field-error">{day ? "Pick today or an earlier day." : "Fill in the whole date."}</FieldError>
            </DateField>
          </div>
          <p className="hint">Transactions after that day are added to it.</p>
          <div className="buttons">
            <Button className="button" onPress={onClose}>Cancel</Button>
            <Button className="button prominent" type="submit">Save</Button>
          </div>
        </Form>
      </Dialog>
    </Modal>
  )
}
