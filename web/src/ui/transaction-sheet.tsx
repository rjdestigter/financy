import type { DateValue } from "@internationalized/date"
import { useState } from "react"
import { Button, Dialog, Heading, Input, Label, Modal, TextField, ToggleButton, ToggleButtonGroup } from "react-aria-components"
import { beforeDeleting, changeTransaction, deleteTransaction, recordTransaction, standsFor } from "../application/transactions.ts"
import type { Household } from "../contexts/household/index.ts"
import { categoryPath, findAccount, isDebt, type Told, type TypedIn } from "../contexts/ledger/index.ts"
import { type AccountId, type CategoryId, type Day, Days, type Moment, Money } from "../shared-kernel/index.ts"
import { AmountField, DayField, fromDateValue, readAmount, Sheet, toDateValue } from "./amount-and-day.tsx"
import { dealNow, send } from "./dealing.tsx"
import { showCents } from "./field-number.ts"
import { Picker } from "./picker.tsx"
import { Problem } from "./problem.tsx"
import { type Session, useServices } from "./services.ts"

/* A transaction typed in, changed, or taken out. */

interface SheetProps {
  readonly household: Household
  readonly session: Session
  readonly today: Day
  readonly onClose: () => void
}

const kinds = [
  { id: "spending", name: "Spending" }, { id: "moneyIn", name: "Money in" }, { id: "transfer", name: "Transfer or payment" }
] as const satisfies ReadonlyArray<{ id: TypedIn["kind"]; name: string }>
const labels = { spending: "Paid from", moneyIn: "Into", transfer: "From" } as const
const nowhere = "none"

const aboutOne = (h: Household, { isImported, recordedAt, typed }: Told, saidWhen: (at: Moment) => string): string =>
  isImported
    ? `From your ${findAccount(h.ledger, typed.account)?.name ?? "bank"} statement. The amount, date and account stay as the bank reported them.`
    : recordedAt === undefined ? "Not from a statement." : `Typed in ${saidWhen(recordedAt)}.`

/** Categories money can be filed under, in the order of their names. The one it has stays, also when it's not used any more. */
const categoryOptions = (h: Household, has: CategoryId | undefined) => {
  const path = categoryPath(h.ledger.categories)
  return [
    { id: nowhere, name: "No category" },
    ...h.ledger.categories.filter((c) => !c.archived || c.id === has).map((c) => ({ id: c.id as string, name: path(c.id) }))
      .toSorted((a, b) => a.name.localeCompare(b.name))
  ]
}

export const TransactionSheet = ({ account, household, onClose, onDelete, session, today, was }: SheetProps & {
  /** The account it's for to begin with. */
  readonly account?: AccountId | undefined
  /** The one that's changed. A new one without. */
  readonly was?: Told
  readonly onDelete?: () => void
}) => {
  const { fresh, sayWhen } = useServices()
  // A mortgage is paid from another account, and nothing is spent from a house.
  const accounts = household.ledger.accounts.filter((a) => a.kind !== "asset" || a.id === was?.typed.account || a.id === was?.typed.to)
  const first: TypedIn = was?.typed ?? {
    kind: "spending", account: account ?? accounts[0]!.id, amount: Money.zero, day: today, payee: "", memo: ""
  }
  const [typed, setTyped] = useState(first)
  const [amount, setAmount] = useState(() => (was ? showCents(first.amount) : ""))
  const [day, setDay] = useState<DateValue | null>(() => toDateValue(first.day))
  const [unlinked, setUnlinked] = useState(false)
  const [tried, setTried] = useState(false)
  const [refused, setRefused] = useState<string>()
  const set = (more: Partial<TypedIn>) => setTyped((now) => ({ ...now, ...more }))

  const isFixed = was?.isImported ?? false, isTransfer = typed.kind === "transfer"
  const read = readAmount(amount)
  const amountProblem = "problem" in read ? read.problem : read.amount <= 0 ? "The amount should be more than zero." : undefined
  const dayProblem = day === null ? "Fill in the whole date." : fromDateValue(day) > today ? "That's in the future. Pick today or an earlier day." : undefined
  const wentNowhereKnown = was?.typed.kind === "transfer" && was.typed.to === undefined
  const toProblem = !isTransfer || isFixed ? undefined
    : typed.to === undefined ? (wentNowhereKnown ? undefined : "Pick the account it went to.")
    : typed.to === typed.account ? "Pick two different accounts." : undefined
  const stands = was && !unlinked ? standsFor(household, was) : undefined
  const isChanged = "amount" in read && (read.amount !== first.amount || typed.category !== first.category || typed.kind !== first.kind)

  const save = () => {
    setTried(true)
    if (!isFixed && (!("amount" in read) || amountProblem || dayProblem || toProblem)) return
    const now: TypedIn = {
      ...typed, amount: "amount" in read ? read.amount : first.amount, day: day === null ? first.day : fromDateValue(day),
      to: isTransfer ? typed.to : undefined, category: isTransfer ? undefined : typed.category
    }
    const why = send(session, was
      ? changeTransaction(household, was, now, today, fresh(), { unlink: unlinked })
      : recordTransaction(household, now, today, fresh()))
    if (why === undefined) onClose()
    else setRefused(why)
  }

  const picks = accounts.map((a) => ({ id: a.id, name: a.name }))
  return (
    <Sheet
      isWide onSave={save} onClose={onClose}
      title={!was ? "Record a transaction" : isFixed ? "File transaction" : "Edit transaction"} action={was ? "Save" : "Record"}
      subtitle={was
        ? aboutOne(household, was, sayWhen)
        : "For something that's already happened and isn't in a statement yet. It counts toward your balances right away."}
      aside={onDelete && <Button className="link warn" onPress={onDelete}>Delete…</Button>}
    >
      {refused && <Problem text={refused} />}
      {isFixed
        ? (
          <dl className="fixed-facts">
            <div><dt>Amount</dt><dd>{Money.formatMoney(typed.kind === "moneyIn" ? first.amount : Money.negate(first.amount), { sign: true })}</dd></div>
            <div><dt>Date</dt><dd>{Days.mediumDate(first.day)}</dd></div>
            <div><dt>Account</dt><dd>{findAccount(household.ledger, first.account)?.name}</dd></div>
          </dl>
        )
        : (
          <>
            <ToggleButtonGroup
              className="segments" aria-label="Kind" selectionMode="single" disallowEmptySelection selectedKeys={[typed.kind]}
              onSelectionChange={(keys) => {
                const kind = kinds.find((k) => keys.has(k.id))
                if (kind) set({ kind: kind.id })
              }}
            >
              {kinds.map((k) => <ToggleButton key={k.id} id={k.id}>{k.name}</ToggleButton>)}
            </ToggleButtonGroup>
            <div className="fields">
              <AmountField label="Amount" value={amount} onChange={setAmount} problem={tried ? amountProblem : undefined} />
              <DayField label="Date" value={day} onChange={setDay} max={today} problem={tried ? dayProblem : undefined} />
              <Picker label={labels[typed.kind]} options={picks} value={typed.account} onPick={(id) => set({ account: id })} />
              {isTransfer && <Picker label="To" options={picks} value={typed.to} onPick={(to) => set({ to })} problem={tried ? toProblem : undefined} />}
            </div>
          </>
        )}
      <div className="fields">
        {!isTransfer && (
          <Picker
            label="Category" options={categoryOptions(household, first.category)} value={typed.category ?? nowhere}
            onPick={(id) => set({ category: id === nowhere ? undefined : id as CategoryId })}
          />
        )}
        <TextField value={typed.payee} onChange={(payee) => set({ payee })}>
          <Label>Description</Label><Input className="input" />
        </TextField>
        <TextField value={typed.memo} onChange={(memo) => set({ memo })}>
          <Label>Note</Label><Input className="input" />
        </TextField>
      </div>
      {was?.isSplit && !isTransfer && (
        <p className={isChanged ? "hint warn" : "hint"}>
          {isChanged ? "Saving this replaces the parts it's split into with one." : "It's split into parts, which stay as they are."}
        </p>
      )}
      {stands && <p className="hint">{stands} {!isFixed && <Button className="link" onPress={() => setUnlinked(true)}>Unlink</Button>}</p>}
      {isTransfer && !isFixed && typed.to !== undefined && isDebt(findAccount(household.ledger, typed.to)!) && (
        <p className="hint">It lowers what's owed there.</p>
      )}
    </Sheet>
  )
}

/** Asks before a transaction is taken out. */
export const DeleteTransaction = ({ household, onClose, session, was }: Omit<SheetProps, "today"> & { readonly was: Told }) => {
  const { fresh } = useServices()
  return (
    <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog role="alertdialog">
        <Heading slot="title">Delete {was.typed.payee || "this transaction"}?</Heading>
        <p className="subtitle">{beforeDeleting(was)}</p>
        <div className="buttons">
          <Button className="button" autoFocus onPress={onClose}>Cancel</Button>
          <Button
            className="button danger"
            onPress={() => {
              dealNow(session, deleteTransaction(household, was.row, fresh()))
              onClose()
            }}
          >
            Delete
          </Button>
        </div>
      </Dialog>
    </Modal>
  )
}
