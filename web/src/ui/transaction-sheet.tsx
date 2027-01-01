import { Result } from "effect"
import type { DateValue } from "@internationalized/date"
import { useMemo, useRef, useState } from "react"
import { Button, Dialog, Heading, Input, Label, Modal, TextField, ToggleButton, ToggleButtonGroup } from "react-aria-components"
import {
  beforeDeleting, changeTransaction, deleteTransaction, losesParts, openTransaction, recordTransaction, standsFor
} from "../application/transactions.ts"
import { teaching } from "../application/review.ts"
import { usualCategories } from "../application/usual-categories.ts"
import type { Household } from "../contexts/household/index.ts"
import { findAccount, isDebt, problemWith, problemWithLines, takesTypedIn, type Told, type TypedIn } from "../contexts/ledger/index.ts"
import { type AccountId, type CategoryId, type Cents, type Day, Days, type Moment, Money, type RowId } from "../shared-kernel/index.ts"
import { AmountField, DayField, fromDateValue, readAmount, Sheet, toDateValue } from "./amount-and-day.tsx"
import { send } from "./dealing.tsx"
import { categoryOptions, likelyFirst, nowhere } from "./category-options.ts"
import { learnsRules } from "./learns-rules.ts"
import { showCents } from "./field-number.ts"
import { Picker } from "./picker.tsx"
import { Problem } from "./problem.tsx"
import { type Session, useServices } from "./services.ts"
import { draftOf, type LineDraft, readLines, SplitEditor } from "./split-editor.tsx"
import { useSuggestName } from "./suggest-name.ts"
import { useSheet } from "./use-sheet.ts"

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

const aboutOne = (h: Household, { isImported, recordedAt, typed }: Told, saidWhen: (at: Moment) => string): string =>
  isImported
    ? `From your ${findAccount(h.ledger, typed.account)?.name ?? "bank"} statement. The amount, date and account stay as the bank reported them.`
    : recordedAt === undefined ? "Not from a statement." : `Typed in ${saidWhen(recordedAt)}.`

const TransactionSheet = ({ account, household, onClose, onDelete, session, today, was }: SheetProps & {
  /** The account it's for to begin with. */
  readonly account?: AccountId | undefined
  /** The one that's changed. A new one without. */
  readonly was?: Told
  readonly onDelete?: () => void
}) => {
  const { fresh, sayWhen, preferences } = useServices(), suggest = useSuggestName()
  const accounts = household.ledger.accounts.filter((a) => takesTypedIn(a) || a.id === was?.typed.account || a.id === was?.typed.to)
  const first: TypedIn = was?.typed ?? {
    kind: "spending", account: accounts.find((a) => a.id === account)?.id ?? accounts[0]!.id, amount: Money.zero, day: today, payee: "", memo: ""
  }
  const [typed, setTyped] = useState(first)
  const [amount, setAmount] = useState(() => (was ? showCents(first.amount) : ""))
  const [day, setDay] = useState<DateValue | null>(() => toDateValue(first.day))
  const [lines, setLines] = useState<ReadonlyArray<LineDraft>>(() => (first.lines ?? []).map(draftOf))
  const [unlinked, setUnlinked] = useState(false)
  const [tried, setTried] = useState(false)
  const [refused, setRefused] = useState<string>()
  const set = (more: Partial<TypedIn>) => setTyped((now) => ({ ...now, ...more }))

  const isFixed = was?.isImported ?? false, isTransfer = typed.kind === "transfer", isArrival = isTransfer && typed.isArrival
  const read = readAmount(amount)
  const readIn = readLines(isTransfer ? [] : lines)
  const now: TypedIn = {
    ...typed, lines: "lines" in readIn ? readIn.lines : undefined, amount: "amount" in read ? read.amount : first.amount, day: day === null ? first.day : fromDateValue(day),
    to: isTransfer ? typed.to : undefined, category: isTransfer ? undefined : typed.category
  }
  // What can't be read is said first, then what can't be so.
  const over = "lines" in readIn && "amount" in read && (isFixed || read.amount >= 0) ? problemWithLines(now) : undefined
  const problem = isFixed ? "field" in readIn ? readIn : over
    : "problem" in read ? { field: "amount", message: read.problem }
    : day === null ? { field: "day", message: "Fill in the whole date." }
    : "field" in readIn ? readIn
    : problemWith(household.ledger, now, today, was)
  const problemAt = (field: string) => (tried && problem?.field === field ? problem.message : undefined)
  const stands = was && !unlinked ? standsFor(household, was) : undefined

  const usual = useMemo(() => usualCategories(household, { payee: typed.payee, category: typed.category, amount: (typed.kind === "moneyIn" ? 1 : -1) as Cents, row: was?.row }, today), [household, typed.payee, typed.category, typed.kind, was?.row, today])
  const categories = likelyFirst(categoryOptions(household, first.category), usual, typed.category)
  const save = () => {
    setTried(true)
    if (problem) return
    const saved = was
      ? Result.map(changeTransaction(household, was, now, today, fresh(), { unlink: unlinked }), (dealt) => teaching(household, was, dealt, fresh(), { learns: learnsRules(preferences) }))
      : Result.map(recordTransaction(household, now, today, fresh()), (dealt) => ({ ...dealt, suggests: undefined }))
    const why = send(session, saved)
    if (why !== undefined) return setRefused(why)
    if (Result.isSuccess(saved) && saved.success.suggests) suggest(saved.success.suggests)
    onClose()
  }

  const fields = useRef<HTMLDivElement>(null)
  /** Lines the category above doesn't reach. */
  const ownLines = lines.filter((l) => l.category !== undefined && l.category !== typed.category)
  const other = typed.to === undefined ? undefined : findAccount(household.ledger, typed.to)
  const picks = accounts.map((a) => ({ id: a.id, name: a.name }))
  return (
    <Sheet
      isWide isWider={!isTransfer && lines.length > 0} canSave={over === undefined} onSave={save} onClose={onClose}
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
            <div><dt>Amount</dt><dd>{Money.formatMoney(first.kind === "moneyIn" || first.isArrival ? first.amount : Money.negate(first.amount), { sign: true })}</dd></div>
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
              <AmountField label="Amount" value={amount} onChange={setAmount} problem={problemAt("amount")} />
              <DayField label="Date" value={day} onChange={setDay} max={today} problem={problemAt("day")} />
              <Picker label={isArrival ? "To" : labels[typed.kind]} options={picks} value={typed.account} onPick={(id) => set({ account: id })} problem={problemAt("account")} />
              {isTransfer && <Picker label={isArrival ? "From" : "To"} options={picks} value={typed.to} onPick={(to) => set({ to })} problem={problemAt("to")} />}
            </div>
          </>
        )}
      <div ref={fields} className="fields">
        {!isTransfer && (
          <Picker
            label="Category" searches options={categories} value={typed.category ?? nowhere}
            onPick={(id) => set({ category: id === nowhere ? undefined : id as CategoryId })}
            hint={ownLines.length > 0 ? "For what isn't in a line, and lines set to As above" : undefined}
          />
        )}
        <TextField value={typed.payee} onChange={(payee) => set({ payee })}>
          <Label>Description</Label><Input className="input" />
        </TextField>
        <TextField value={typed.memo} onChange={(memo) => set({ memo })}>
          <Label>Note</Label><Input className="input" />
        </TextField>
      </div>
      {was && !isTransfer && ownLines.length > 0 && typed.category !== first.category && (
        <p className="hint" role="status">
          {ownLines.length === 1 ? "1 line keeps a category of its own." : `${ownLines.length} lines keep categories of their own.`}{" "}
          <Button
            className="link"
            onPress={() => {
              // Before this goes, since the sheet would send the keyboard back to its top.
              fields.current?.querySelector("button")?.focus()
              setLines(lines.map((l) => ({ ...l, category: undefined })))
            }}
          >
            Set every line to As above
          </Button>
        </p>
      )}
      {!isTransfer && (
        <SplitEditor
          household={household} lines={lines} onChange={setLines} total={"amount" in read ? read.amount : undefined} category={typed.category}
          problem={tried ? problem : undefined} over={over?.message}
        />
      )}
      {was?.isInParts && (
        <p className={losesParts(was, now) ? "hint warn" : "hint"}>
          {losesParts(was, now) ? "Saving this puts the parts it's in together into one." : "It's in parts under more than one category, which stay as they are."}
        </p>
      )}
      {stands && <p className="hint">{stands} {!isFixed && <Button className="link" onPress={() => setUnlinked(true)}>Unlink</Button>}</p>}
      {isTransfer && !isFixed && !isArrival && other && isDebt(other) && (
        <p className="hint">It lowers what's owed there.</p>
      )}
    </Sheet>
  )
}

/** Asks before a transaction is taken out. */
const DeleteTransaction = ({ household, onClose, session, was }: Omit<SheetProps, "today"> & { readonly was: Told }) => {
  const { fresh } = useServices()
  const [refused, setRefused] = useState<string>()
  return (
    <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog role="alertdialog">
        <Heading slot="title">Delete {was.typed.payee || "this transaction"}?</Heading>
        <p className="subtitle">{beforeDeleting(was)}</p>
        {refused && <Problem text={refused} />}
        <div className="buttons">
          <Button className="button" autoFocus onPress={onClose}>Cancel</Button>
          <Button
            className="button danger"
            onPress={() => {
              const why = send(session, deleteTransaction(household, was, fresh()))
              if (why === undefined) onClose()
              else setRefused(why)
            }}
          >
            Delete
          </Button>
        </div>
      </Dialog>
    </Modal>
  )
}

/** Recording, changing and deleting transactions from a screen: what its rows ask for, and the sheet that's open. */
export const useTransactions = (screen: Omit<SheetProps, "onClose">, account?: AccountId) => {
  const [sheet, setSheet] = useSheet<{ readonly kind: "record"; readonly account?: AccountId | undefined } | { readonly kind: "edit" | "delete"; readonly was: Told }>(screen.session)
  const ask = (kind: "edit" | "delete") => (row: RowId) => {
    const was = openTransaction(screen.household, row)
    if (was) setSheet({ kind, was })
  }
  const close = () => setSheet(undefined)
  return {
    onRecord: (into?: AccountId) => {
      if (screen.household.ledger.accounts.some(takesTypedIn)) setSheet({ kind: "record", account: into ?? account })
      else screen.session.send({ type: "tell", notice: { kind: "problem", text: "There's no account to record a transaction in. A mortgage's payments follow its own terms, so mark them as paid instead." } })
    },
    onEdit: ask("edit"), onDelete: ask("delete"),
    sheet: sheet?.kind === "record" ? <TransactionSheet {...screen} account={sheet.account} onClose={close} />
      : sheet?.kind === "edit" ? <TransactionSheet {...screen} was={sheet.was} onClose={close} onDelete={() => setSheet({ kind: "delete", was: sheet.was })} />
      : sheet?.kind === "delete" ? <DeleteTransaction {...screen} was={sheet.was} onClose={close} />
      : null
  }
}
