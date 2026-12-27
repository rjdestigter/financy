import { Result } from "effect"
import { change, type Household, type HouseholdCommand } from "../../../contexts/household/index.ts"
import { accountPostings, amountKeptBack, balanceOn, isImported, leftOver, register, type RegisterRow, tell, type Told, type TypedIn, type TypedLine } from "../../../contexts/ledger/index.ts"
import { itemCalled } from "../../../contexts/purchases/index.ts"
import { type AccountId, type LineId, Money, type RowId } from "../../../shared-kernel/index.ts"
import { type NotDealt, recordedByItself, refuse, together } from "../../dealing.ts"
import { isPaidFrom } from "../../receipts.ts"
import { changeTransaction, recordTransaction } from "../../transactions.ts"
import { clearable, day, elsewhere, flag, type Given, group, listOf, money, needed, number, oneOf, text, whole } from "../arguments.ts"
import { accountTyped, categoryNamed, itemNamed, maybe, noteGiven, otherSide, transactionBy, transactionMeant, whichOne } from "../finding.ts"
import { lineChanges } from "../line-changes.ts"
import { answers, type Asked, type Answering, did, mayRead, tool } from "../tool.ts"
import { counted, formatMoney, heldAlready, mediumDate, moveWords, pathOf, rowWords } from "../words.ts"

/* Transactions an assistant records, changes, or asks the person to delete. */

const startUpper = (text: string): string => `${text.charAt(0).toUpperCase()}${text.slice(1)}`
const allNamed = <A, B>(all: ReadonlyArray<A> | undefined, find: (a: A, i: number) => Result.Result<B, NotDealt>): Result.Result<ReadonlyArray<B>, NotDealt> => Result.all((all ?? []).map(find))
/** The row a change left in an account: the same one, or the one that's new there. */
const rowLeft = (before: Household, after: Household, account: AccountId, was?: RowId): RegisterRow | undefined => {
  const rows = register(after.ledger), had = new Set(register(before.ledger).map((r) => r.row))
  return rows.find((r) => r.row === was) ?? rows.find((r) => !had.has(r.row) && r.account === account)
}

// ── Recording ───────────────────────────────────────────────────────────────────────────────────────────────────────

const recording = {
  kind: oneOf(["spending", "income", "transfer"], "spending (the default), income, or transfer between the user's own accounts."),
  amount: needed(money("Dollars, positive."), "`amount` should be dollars, more than zero."),
  account: needed(text("The account it was paid from or into; for a transfer, where the money left."), "It needs the `account`'s name."),
  toAccount: text("Transfers only: where the money went."), date: day("yyyy-mm-dd it happened, today or earlier. Leave out for today."),
  payee: text("Who was paid or who paid, e.g. \"Plumber\"."), note: text(), category: text("A category path, e.g. \"Home › Repairs\". Not for a transfer."),
  lines: listOf(needed(group({ name: needed(text()), amount: needed(money("Dollars, positive.")), category: text("A category path; leave out for `category`.") })),
    "Optional split, as the sheet's: each part with its own category. They may add up to less than the amount; the rest is filed under `category`."),
  again: flag("true to record a second one of the same amount on the same account and day.")
}
const record = (given: Given<typeof recording>, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, { again, amount, date = today, kind = "spending", payee = "", toAccount } = given, isTransfer = kind === "transfer"
  if (amount <= 0) return yield* refuse("`amount` should be dollars, more than zero.")
  const account = yield* accountTyped(h, given.account)
  if (date > today) return yield* refuse("`date` is after today. Something that hasn't happened yet belongs in Scheduled (add_scheduled_item).")
  if (isTransfer && toAccount === undefined) return yield* refuse("A transfer needs `toAccount`, where the money went.")
  if (!isTransfer && toAccount !== undefined) return yield* refuse("`toAccount` is for a transfer; give kind: transfer.")
  const to = yield* maybe(toAccount, (n) => accountTyped(h, n))
  if (to?.id === account.id) return yield* refuse("`toAccount` is the same account the money left.")
  if (isTransfer && (given.category !== undefined || given.lines !== undefined)) return yield* refuse("A transfer between the user's own accounts isn't filed under a category or split into lines.")
  const category = yield* maybe(given.category, (n) => categoryNamed(h, "category", n)), memo = (yield* noteGiven(given.note)) ?? ""
  const lines = yield* allNamed(given.lines, (l, i): Result.Result<TypedLine, NotDealt> => l.amount <= 0 ? refuse(`Line ${i + 1}'s \`amount\` should be dollars, more than zero.`)
    : Result.map(maybe(l.category, (n) => categoryNamed(h, `lines[${i}].category`, n)), (category) => ({ line: { id: fresh.id() as LineId, name: l.name }, amount: l.amount, category })))
  if (leftOver({ amount, lines }) < 0) return yield* refuse(`The lines add up to ${formatMoney(Money.sum(lines.map((l) => l.amount)))}, more than the ${formatMoney(amount)} amount.`)
  const signed = kind === "income" ? amount : Money.negate(amount), same = again ? undefined : register(h.ledger).find((r) => r.account === account.id && r.day === date && r.amount === signed)
  if (same) {
    return yield* refuse(`${formatMoney(amount)} is already recorded on ${account.name} on ${mediumDate(date)}${
      mayRead(asked) ? ` (“${same.payee}”, id ${same.row})` : ""}. If this is another one, send it again with again: true.`)
  }
  const typed: TypedIn = { kind: kind === "income" ? "moneyIn" : kind, account: account.id, to: to?.id, amount, day: date, category, lines, payee, memo }
  const { command } = yield* recordTransaction(h, typed, today, fresh), after = Result.getOrElse(change(h, command), () => h), row = rowLeft(h, after, account.id)
  if (!row) return yield* refuse("It couldn't be recorded.")
  const move = moveWords(h, signed, account.id, to?.id), { nominal, item } = row.posting.settles ?? {}, stood = after.scheduling.items.find((i) => i.id === item)
  const split = row.parts.filter((p) => p.line).length
  return yield* did(command, [
    `Recorded “${row.payee}”: ${move}, dated ${mediumDate(date)}${row.category === undefined || row.isMove ? "" : `, under ${pathOf(h, row.category)}`}.`, `Its id is ${row.row}.`,
    ...(stood ? [`It was matched to ${stood.name}${nominal === undefined ? "" : `, expected ${mediumDate(nominal)}`}, which is now off the forecast.`] : []),
    ...(stood && category === undefined && row.category !== undefined ? ["Its category came from there."] : []),
    ...(balanceOn(after.ledger, account.id, today) === balanceOn(h.ledger, account.id, today) ? [heldAlready(account)] : []),
    ...(split > 0 ? [lines.length > 0 ? `It's split into ${counted(split, "line")}.` : `The app split it into ${counted(split, "line")} from what it already has for it.`] : [])
  ].join(" "), `recorded ${row.payee} (${move}).`)
})

// ── Changing one ────────────────────────────────────────────────────────────────────────────────────────────────────

/** What a transaction is called to an assistant that may not see it: nothing it wasn't sent is told. */
const labelled = (asked: Asked, row: RegisterRow): string => mayRead(asked) ? rowWords(asked.household, row) : "the transaction"
/** Why the bank's facts of it stay. */
const came = (row: RegisterRow): string => (isImported(row.posting) ? "came from a statement" : "is one side of a transfer whose other side came from a statement")
/** Its lines that say what changed, or that nothing did. */
const saved = (asked: Asked, { row, told: { typed: was } }: { readonly row: RegisterRow; readonly told: Told }, typed: TypedIn, command: HouseholdCommand, changes: ReadonlyArray<string>, notes: ReadonlyArray<string> = []): Answering => {
  const { household: h } = asked, after = Result.getOrElse(change(h, command), () => h), now = rowLeft(h, after, typed.account, row.row)
  const isAnew = now !== undefined && now.row !== row.row, called = typed.payee.trim() || was.payee
  const sides = now && was.kind === "transfer" && typed.kind === "transfer" ? accountPostings(tell(after.ledger, now.row)!.entry).length : 1
  const receipt = now && h.purchases.receipts?.find((r) => r.transactionID === row.row)?.receipt, card = now && h.ledger.accounts.find((a) => a.id === now.account)
  return did(command, [
    `Changed ${labelled(asked, row)}: ${changes.join(", ")}.${now === undefined ? "" : isAnew ? ` It was recorded again with the change; its id is now ${now.row}.` : ` Its id is still ${now.row}.`}${
      sides === 2 ? " Both sides of the transfer changed." : ""}`, ...notes,
    ...(isAnew && receipt && card && !isPaidFrom(after, receipt, now) ? [`Its receipt (${receipt.store}) was paid with a card that isn't on ${card.name}.`] : [])
  ].join("\n"), `edited ${called} (${mediumDate(typed.day)}): ${changes.join(", ")}.`)
}

const notEdited = elsewhere("A transaction's category is changed with categorize_transaction; its lines in the app.")
const editing = {
  ...whichOne, newAmount: money("Typed-in only: the right amount, dollars, positive."), newDate: day("Typed-in only: yyyy-mm-dd it happened, today or earlier."),
  newAccount: text("Typed-in only: the account it was really paid from or into."), newPayee: text("A new description."), note: clearable("A new note; an empty string clears it."),
  transfer: flag("true: it's a move between the user's own accounts; false: it isn't."), toAccount: text("Typed-in transfers only: where money that went out went."),
  fromAccount: text("Typed-in income made a transfer: where the money came from."), category: notEdited, lines: notEdited
}

interface Moved { readonly typed: Pick<TypedIn, "kind" | "account" | "to" | "isArrival">; readonly change: string | undefined }
/** Whether it's a move between the person's own accounts, and between which, as sent. `asCameIn`: it was picked by the side it arrived on. Accounts are named only as they were sent. */
const asMove = (h: Household, { isImported, typed }: Told, asCameIn: boolean, sent: Pick<Given<typeof editing>, "fromAccount" | "toAccount" | "transfer">, label: string): Result.Result<Moved, NotDealt> => Result.gen(function*() {
  const { account, isArrival, kind, to } = typed, { fromAccount, toAccount, transfer } = sent, isOther = fromAccount !== undefined || toAccount !== undefined
  const as = { kind, account, to, isArrival }, isMove = kind === "transfer", same: Moved = { typed: as, change: undefined }
  if (isOther && !(transfer ?? isMove)) return yield* refuse("`toAccount` and `fromAccount` are for a transfer; give transfer: true.")
  if (transfer === false && isMove && asCameIn && to !== undefined) return { typed: { kind: "moneyIn", account: to, to: undefined, isArrival: undefined }, change: "not a transfer" } as Moved
  if (transfer === false) return isMove ? { typed: { ...as, kind: isArrival ? "moneyIn" : "spending", to: undefined, isArrival: undefined }, change: "not a transfer" } as Moved : same
  if (transfer === undefined && !isOther) return same
  if (!isMove && (typed.lines ?? []).length > 0) return yield* refuse(`${label} is split into lines, each with its own category, so it can't be a transfer. The user can change it in the app.`)
  if (isImported) {
    return isOther ? yield* refuse("A transfer from a statement has its other side in that account's own statement, so `toAccount` and `fromAccount` aren't needed.")
      : isMove ? same : { typed: { ...as, kind: "transfer" }, change: "a transfer between the user's own accounts" } as Moved
  }
  if (kind === "moneyIn") {
    if (fromAccount === undefined || toAccount !== undefined) return yield* refuse(`${label} is money that came in: give \`fromAccount\`, where it came from.`)
    const from = yield* accountTyped(h, fromAccount)
    return from.id === account ? yield* refuse("`fromAccount` is the account the money came into.")
      : { typed: { kind: "transfer", account: from.id, to: account, isArrival: undefined }, change: `a transfer from ${from.name}` } as Moved
  }
  if (fromAccount !== undefined) return yield* refuse("`fromAccount` is for money that came in. For money that went out, give `toAccount`, where it went.")
  if (toAccount === undefined) return isMove ? same : yield* refuse("A typed-in transfer needs `toAccount`, where the money went.")
  const there = yield* accountTyped(h, toAccount)
  return there.id === account ? yield* refuse("`toAccount` is the account the money left.")
    : isMove && there.id === to ? same : { typed: { ...as, kind: "transfer", to: there.id }, change: `a transfer to ${there.name}` } as Moved
})

const edit = (given: Given<typeof editing>, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, { newAmount, newDate, newPayee } = given, found = yield* transactionMeant(h, given), { row, told } = found, { isImported, typed: was } = told
  const label = labelled(asked, row), Label = startUpper(label), account = yield* maybe(given.newAccount, (n) => accountTyped(h, n)), note = yield* noteGiven(given.note)
  if (isImported && (newAmount !== undefined || newDate !== undefined || account)) return yield* refuse(`${Label} ${came(row)}, so its amount, date and account stay as the bank reported them.`)
  if (newAmount !== undefined && newAmount <= 0) return yield* refuse("`newAmount` should be dollars, more than zero.")
  const lines = was.lines ?? []
  if (newAmount !== undefined && leftOver({ amount: newAmount, lines }) < 0) {
    return yield* refuse(`Its lines add up to${mayRead(asked) ? ` ${formatMoney(Money.sum(lines.map((l) => l.amount)))},` : ""} more than ${formatMoney(newAmount)}. The user can change the lines in the app.`)
  }
  if (newDate !== undefined && newDate > today) return yield* refuse("`newDate` is after today. Something that hasn't happened yet belongs in Scheduled.")
  // A transfer is told from the side it left. Picked by the side it came in on, what's said of its account is of that one.
  const asCameIn = was.kind === "transfer" && was.account !== row.account && was.to === row.account
  const placed: TypedIn = account === undefined ? was : asCameIn ? { ...was, to: account.id } : { ...was, account: account.id }
  const moved = yield* asMove(h, { ...told, typed: placed }, asCameIn, given, Label), isAmount = newAmount !== undefined && newAmount !== was.amount
  // The app's own note lets a pay statement set the amount again; the one given now is right.
  const isOwnNote = isAmount && was.memo === recordedByItself, memo = note ?? (isOwnNote ? "" : was.memo)
  const typed: TypedIn = { ...was, ...moved.typed, ...(isAmount ? { amount: newAmount } : {}), day: newDate ?? was.day, payee: newPayee ?? was.payee, memo, ...(moved.change === undefined ? {} : { category: undefined }) }
  if (typed.kind === "transfer" && typed.to === typed.account) return yield* refuse("A transfer can't go to the account the money left.")
  if (isAmount && !mayRead(asked) && typed.kind === "transfer" && newAmount <= amountKeptBack(told)) {
    return yield* refuse("Part of it was kept back, such as tax, and `newAmount` isn't more than that part. The user can see it in the app.")
  }
  const changes = [
    isAmount ? `amount ${formatMoney(newAmount)}` : undefined, isOwnNote ? "no longer marked as recorded by the app" : undefined, typed.day === was.day ? undefined : `date ${mediumDate(typed.day)}`,
    account && account.id !== row.account ? `account ${account.name}` : undefined, typed.payee === was.payee ? undefined : `description “${typed.payee}”`,
    note === undefined || note === was.memo ? undefined : note === "" ? "note cleared" : `note “${note}”`, moved.change
  ].filter((c) => c !== undefined)
  if (changes.length === 0) return yield* answers(`${Label} already is as asked. Nothing changed.`)
  // The bank's own row stays where it is: only what it's called, and what it was, is said again.
  const says = isImported && moved.change !== undefined ? [{ domain: "ledger", command: { kind: "sayMove", row: told.row, isMove: typed.kind === "transfer" } } as const] : []
  const { command } = yield* changeTransaction(h, told, isImported ? { ...was, payee: typed.payee, memo } : typed, today, fresh)
  const all = together([command, ...says]), wrong = change(h, all)
  const other = was.kind === "transfer" && typed.kind !== "transfer" && !isImported ? asCameIn ? was.account : was.to : undefined
  return yield* Result.isFailure(wrong) ? refuse(wrong.failure.message) : saved(asked, found, typed, all, changes, other === undefined ? []
    : [`Its other side${mayRead(asked) ? `, in ${h.ledger.accounts.find((a) => a.id === other)?.name},` : ""} was taken out with it, as it isn't a transfer any more.`])
})

// ── Its lines ───────────────────────────────────────────────────────────────────────────────────────────────────────

const lineSaid = {
  name: text(), amount: money("Dollars, positive in the transaction's direction; negative for a discount."),
  category: clearable("A category path from get_finance_context; leave out to file it under the transaction's."), quantity: number(), unit: clearable("e.g. jug, kg"),
  item: clearable("The catalogue item to link it to, by name; an empty string unlinks it. Left out: the item named like the line, if there is one.")
}
const updating = {
  id: needed(text("The transaction's id from get_transaction or get_calendar.")), description: text("A new description."), note: clearable("A new note; an empty string clears it."),
  category: text("A category path; what its lines don't file goes under it."), account: text("Typed-in only: the account it was really in, by name."),
  date: day("Typed-in only: yyyy-mm-dd it happened, today or earlier."),
  lines: listOf(needed(group({ ...lineSaid, name: needed(lineSaid.name), amount: needed(lineSaid.amount) })), "Every line, replacing the ones there. An empty list takes the lines off."),
  editLines: listOf(needed(group({ line: needed(whole("The line's number from get_transaction, from 1.", 1, 999)), ...lineSaid })), "Changes to some lines, by number as get_transaction gives it.")
}
type LineSaid = Given<typeof lineSaid>
interface LineMade { readonly made: TypedLine; readonly note: string | undefined }

/** A line as it was sent, on top of what it was. */
const lineFrom = (asked: Asked, sent: LineSaid, was: TypedLine, at: string): Result.Result<LineMade, NotDealt> => Result.gen(function*() {
  const { household: h } = asked, { catalogue = [] } = h.purchases, { item: hadItem, quantity: hadQuantity, unit: hadUnit, ...line } = was.line
  const name = sent.name ?? line.name, isNamed = name.trim().toLowerCase() !== line.name.trim().toLowerCase(), alike = itemCalled(catalogue, name)
  const category = sent.category === undefined ? was.category : sent.category === "" ? undefined : yield* categoryNamed(h, `${at}.category`, sent.category)
  if (sent.item === "" && alike) {
    // Unlinked, the app would link it again by its name.
    return yield* refuse(`${mayRead(asked) ? `“${name}” is how the catalogue item “${alike.name}” is named or written` : "That line's name is how a catalogue item is named or written"
      }, so the app links the line to it. Give the line another name, or take that writing off the item with remove_written_as.`)
  }
  const item = sent.item === "" ? undefined : sent.item !== undefined ? (yield* itemNamed(h, sent.item)).id : isNamed ? alike?.id : hadItem
  const quantity = sent.quantity ?? hadQuantity, unit = sent.unit ?? hadUnit, had = sent.item === undefined && isNamed && hadItem !== item ? catalogue.find((i) => i.id === hadItem) : undefined
  return {
    made: { line: { ...line, name, ...(quantity === undefined ? {} : { quantity }), ...(unit ? { unit } : {}), ...(item === undefined ? {} : { item }) }, amount: sent.amount ?? was.amount, category },
    note: had && mayRead(asked) ? `“${name}” is no longer linked to the catalogue item “${had.name}”; ${alike ? `it's linked to “${alike.name}”` : "no item has that name (rename_item or add_written_as can link it)"}.` : undefined
  }
})

const update = (given: Given<typeof updating>, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, found = yield* transactionBy(h, given.id), { row, told } = found, { isImported, typed: was } = told, reads = mayRead(asked)
  const label = labelled(asked, row), Label = startUpper(label), before = was.lines ?? [], isMove = was.kind === "transfer", note = yield* noteGiven(given.note)
  if (given.category !== undefined && isMove) return yield* refuse(`${Label} is a move between the user's own accounts, so it isn't filed under a category.`)
  const category = (yield* maybe(given.category, (n) => categoryNamed(h, "category", n))) ?? was.category
  const all = given.lines === undefined ? before.map((made): LineMade => ({ made, note: undefined }))
    : yield* allNamed(given.lines, (l, i) => lineFrom(asked, l, { line: { id: fresh.id() as LineId, name: "" }, amount: Money.zero }, `lines[${i}]`))
  const off = (given.editLines ?? []).find((e) => e.line > all.length)
  if (off) return yield* refuse(`\`editLines\` names a line the transaction doesn't have${reads ? all.length === 0 ? ": it has none" : `: lines go from 1 to ${all.length}` : ""}.`)
  const edited = yield* (given.editLines ?? []).reduce<Result.Result<ReadonlyArray<LineMade>, NotDealt>>((so, e, i) => Result.flatMap(so, (now) =>
    Result.map(lineFrom(asked, e, now[e.line - 1]!.made, `editLines[${i}]`), (one) => now.with(e.line - 1, one))), Result.succeed(all))
  const lines = edited.map((l) => l.made), whatChanged = lineChanges(before, lines), isEdited = whatChanged.length > 0
  if (isMove && lines.length > 0) return yield* refuse("A move between the user's own accounts isn't split into lines.")
  const sum = Money.sum(lines.map((l) => l.amount)), isSummed = given.lines !== undefined || lines.some((l, i) => l.amount !== before[i]?.amount)
  // Lines that left a part over still may.
  const left = leftOver({ amount: was.amount, lines }), isAllowed = left === 0 || (left > 0 && given.lines === undefined && leftOver(was) > 0)
  if (isSummed && lines.length > 0 && !isAllowed) {
    return yield* refuse(reads ? `The lines add up to ${formatMoney(sum)}, not the transaction's ${formatMoney(was.amount)}. They must match to the cent.`
      : "The lines don't add up to the transaction's amount. They must match to the cent.")
  }
  const account = (yield* maybe(given.account, (n) => accountTyped(h, n)))?.id ?? was.account, date = given.date ?? was.day, isElsewhere = account !== was.account
  if (isElsewhere || date !== was.day) {
    if (isImported) return yield* refuse(`${Label} ${came(row)}, so its account and date stay as the bank reported them.`)
    if (isMove) return yield* refuse("A transfer's accounts are changed with edit_transaction.")
    if (date > today) return yield* refuse("`date` is after today. Something that hasn't happened yet belongs in Scheduled.")
  }
  const payee = given.description ?? was.payee, memo = note ?? was.memo
  const changes = [
    payee === was.payee ? undefined : `description “${payee}”`, memo === was.memo ? undefined : memo === "" ? "note cleared" : `note “${memo}”`,
    category === was.category ? undefined : `category ${pathOf(h, category!)}`,
    !isEdited ? undefined : lines.length === 0 ? "lines taken off" : before.length === 0 ? `split into ${counted(lines.length, "line")}` : reads ? `lines: ${whatChanged.join("; ")}` : `lines changed (${lines.length} now)`,
    isElsewhere ? `account ${h.ledger.accounts.find((a) => a.id === account)?.name}` : undefined, date === was.day ? undefined : `date ${mediumDate(date)}`
  ].filter((c) => c !== undefined)
  if (changes.length === 0) return yield* answers(`${Label} already is as asked. Nothing changed.`)
  const typed: TypedIn = { ...was, payee, memo, category, account, day: date, ...(isEdited ? { lines } : {}) }, { command } = yield* changeTransaction(h, told, typed, today, fresh), wrong = change(h, command)
  return yield* Result.isFailure(wrong) ? refuse(wrong.failure.message) : saved(asked, found, typed, command, changes, edited.flatMap((l) => l.note ?? []))
})

// ── Deleting one ────────────────────────────────────────────────────────────────────────────────────────────────────

const deleting = { id: needed(text("The transaction's id from get_transaction or get_calendar."), "It needs the transaction's `id`.") }
const askToDelete = ({ id }: Given<typeof deleting>, asked: Asked): Answering => Result.map(transactionBy(asked.household, id), ({ row, told }) => {
  const { household: h } = asked, receipt = h.purchases.receipts?.find((r) => r.transactionID === row.row)?.receipt
  const other = otherSide(h, row)
  return {
    text: [
      `Financy is asking the user, in its own window, whether to delete ${labelled(asked, row)}. Nothing is deleted unless they choose Delete there; tell them to look at Financy. get_transaction says afterwards whether it's still there.`,
      ...(receipt ? [`If it's deleted, the receipt from ${receipt.store} goes back to waiting.`] : []),
      ...(other && other.posting.bank?.fingerprint === undefined ? ["The other side of this transfer goes with it."] : [])
    ].join(" "),
    deletes: { was: told, words: rowWords(h, row) }
  }
})

const anId = "which the answer gives."
export const recordingTransactions = {
  record_transaction: tool("Records income, spending or a transfer that has already happened and isn't in a statement yet, like the app's \"Record a transaction\": e.g. a cash payment. When it fits something scheduled (a bill, pay, a transfer), the app matches it, which takes that off the forecast, and the answer says so. For a scheduled item paid as expected, mark_paid is simpler. `account`, `toAccount` and `category` are names from get_finance_context. Refused when the same amount is already recorded on that account that day, unless `again` is true.", recording, record),
  edit_transaction: tool(`Fixes a transaction that's already recorded, like the app's Edit…: its amount, date or account (only one typed in by hand: one from a statement keeps what the bank reported), its description or note, or whether it's a move between the user's own accounts. Pick it out with \`id\` (from get_calendar), or with \`payee\`, \`date\` and, if there's more than one that day, \`amount\`. Its category is changed with categorize_transaction. One typed in can get a new id with the change, ${anId}`, editing, edit),
  update_transaction: tool(`Changes a recorded transaction by its id: its description, note, category, and its lines (replace them all with \`lines\`, or change some with \`editLines\`: rename, recategorize, change quantity, unit or amount, relink to a catalogue item). The lines must add up to the transaction's amount to the cent, or nothing changes. Its account and date can change only for one typed in (one from a statement keeps what the bank reported); that can give it a new id, ${anId} The answer says what changed, line by line.`, updating, update),
  delete_transaction: tool("Asks the user to delete a recorded transaction, by its id. It isn't deleted by this call: Financy asks the user in its own window, and deletes it only if they choose Delete (and they can undo it from the banner). A receipt matched to it goes back to waiting. Tell the user to look at Financy.", deleting, askToDelete)
}
