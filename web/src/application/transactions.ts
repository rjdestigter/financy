import { Result } from "effect"
import type { Household, HouseholdCommand } from "../contexts/household/index.ts"
import {
  accountPostings, entryTyped, filedAs, filingOf, findAccount, isFiledAlike, problemWith, problemWithLines, type RecordedEntry, register, tell, type Told, type TypedIn
} from "../contexts/ledger/index.ts"
import { type CategoryId, type Day, Days, type EntryId, Money, type RowId } from "../shared-kernel/index.ts"
import { type Dealt, type Fresh, NotDealt } from "./dealing.ts"

/*
 * Transactions someone types in, changes or takes out. What a statement said stays as the bank said it: only what it was
 * for can be told in other words.
 */

type Doing = Result.Result<Dealt, NotDealt>
const refuse = (message: string): Doing => Result.fail(new NotDealt({ message }))
const goneSince = () => refuse("That transaction isn't there any more.")

const ledger = (command: Extract<HouseholdCommand, { domain: "ledger" }>["command"]): HouseholdCommand => ({ domain: "ledger", command })
const idsFor = (entry: RecordedEntry, fresh: Fresh) => accountPostings(entry).map(() => fresh.id() as EntryId)
const recording = (entry: RecordedEntry, fresh: Fresh) => ledger({ kind: "recordEntry", entry, adjustments: idsFor(entry, fresh) })
const typedIds = ({ id, now }: Fresh) => ({ entry: id() as EntryId, left: id() as RowId, arrived: id() as RowId, recordedAt: now })

/** A recorded transaction, opened from one of its rows. */
export const openTransaction = (h: Household, row: RowId): Told | undefined => tell(h.ledger, row)

/** Records something that happened and isn't in a statement yet. */
export const recordTransaction = (h: Household, typed: TypedIn, today: Day, fresh: Fresh): Doing => {
  const wrong = problemWith(h.ledger, typed, today)
  if (wrong) return refuse(wrong.message)
  const entry = entryTyped(h.ledger, typed, typedIds(fresh))
  const amount = typed.kind === "moneyIn" ? typed.amount : Money.negate(typed.amount)
  const name = findAccount(h.ledger, typed.account)?.name ?? "its account"
  return Result.succeed({
    command: recording(entry, fresh),
    says: `Recorded ${entry.payee}: ${Money.formatMoney(amount, { sign: true })} ${amount > 0 ? "into" : "from"} ${name} ${
      typed.day === today ? "today" : `on ${Days.mediumDate(typed.day)}`}.`
  })
}

/** An imported one: its words, and what it was for. */
const fileAgain = ({ row, typed: was }: Told, typed: TypedIn): Doing => {
  const { memo, payee } = typed
  // What the bank said of it stays.
  const filed: TypedIn = { ...was, category: typed.category, lines: typed.lines }, over = problemWithLines(filed)
  if (over) return refuse(over.message)
  const name = payee.trim() || was.payee
  const isRefiled = was.kind !== "transfer" && !isFiledAlike(was, filed)
  return Result.succeed({
    command: ledger({
      kind: "fileRow", row, payee: name, memo: memo.trim(),
      ...(isRefiled ? filingOf(filed) : {})
    }),
    says: `Saved ${name}.`
  })
}

/** Whether one is as it was when it was opened. Another window or device can have changed it since. */
const isAsOpened = (now: Told, was: Told): boolean => now.entry === was.entry || JSON.stringify(now.entry) === JSON.stringify(was.entry)
const changedSince = () => refuse("That transaction was changed somewhere else while this was open. Close this and open it again.")

/** Saves what was changed in the sheet it was opened in. `unlink` says it wasn't the scheduled payment it stood for. */
export const changeTransaction = (
  h: Household, was: Told, typed: TypedIn, today: Day, fresh: Fresh, { unlink = false }: { readonly unlink?: boolean } = {}
): Doing => {
  const { row } = was, now = tell(h.ledger, row)
  if (!now) return goneSince()
  if (!isAsOpened(now, was)) return changedSince()
  if (was.isImported) return fileAgain(was, typed)
  const wrong = problemWith(h.ledger, typed, today, was)
  if (wrong) return refuse(wrong.message)
  const next = entryTyped(h.ledger, typed, typedIds(fresh), unlink ? { ...was, settles: undefined } : was)
  return Result.succeed({
    command: {
      domain: "together",
      commands: [ledger({ kind: "removeRow", row, adjustments: idsFor(was.entry, fresh) }), recording(next, fresh)]
    },
    says: `Saved ${next.payee}.`
  })
}

/** Files a transaction under a category, from its row. */
export const fileUnder = (h: Household, row: RowId, category: CategoryId): Doing => {
  const it = register(h.ledger).find((r) => r.row === row)
  return it ? Result.succeed({
    command: ledger({ kind: "fileRow", row, payee: it.payee, memo: it.memo, ...filedAs(it.parts, category) }),
    says: `Filed ${it.payee || "it"} under ${h.ledger.categories.find((c) => c.id === category)?.name ?? "that category"}.`
  }) : goneSince()
}

export const deleteTransaction = (h: Household, was: Told, fresh: Fresh): Doing => {
  const { entry, row, typed } = was, now = tell(h.ledger, row)
  if (!now) return goneSince()
  if (!isAsOpened(now, was)) return changedSince()
  return Result.succeed({
    command: ledger({ kind: "removeRow", row, adjustments: idsFor(entry, fresh) }),
    says: `Deleted ${typed.payee || "that transaction"}.`
  })
}

/** Whether saving it like this puts the parts it's in, which aren't lines, together into one. */
export const losesParts = ({ isImported, isInParts, typed: was }: Told, now: TypedIn): boolean =>
  isInParts && (!isFiledAlike(was, now) || (!isImported && (now.kind !== was.kind || now.amount !== was.amount)))

/** What to know before one is deleted. */
export const beforeDeleting = ({ entry, isImported }: Told): string =>
  isImported
    ? "It came from a statement, so importing that statement again brings it back."
    : `Balances go back to what they were without it.${accountPostings(entry).length > 1 ? " Both sides of the transfer are removed." : ""}`

/** The scheduled payment one stands for, in words. */
export const standsFor = (h: Household, { settles }: Told): string | undefined => {
  const item = settles && h.scheduling.items.find((i) => i.id === settles.item)
  return item && `Counts as ${item.name}${settles.nominal === undefined ? "" : ` on ${Days.mediumDate(settles.nominal)}`}, so it comes off the forecast.`
}
