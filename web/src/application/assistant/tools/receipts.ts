import { Result } from "effect"
import { assistantInSentence } from "../../../contexts/assistance/index.ts"
import { change, type Household } from "../../../contexts/household/index.ts"
import { categoryCalled, isImported, register, type RegisterRow, tell, type TypedLine } from "../../../contexts/ledger/index.ts"
import { asReceipt, type CatalogueNote, checkedReceipt, type Receipt, totalOf } from "../../../contexts/purchases/index.ts"
import { type CatalogueItemId, type Cents, nameKey, type RowId } from "../../../shared-kernel/index.ts"
import { NotDealt, refuse } from "../../dealing.ts"
import { type AddedReceipt, addReceipt, paymentHere, removeReceipt } from "../../receipts.ts"
import { day, flag, type Given, group, listOf, money, needed, number, oneOf, text } from "../arguments.ts"
import { lineChanges } from "../line-changes.ts"
import { type Asked, did, dollars, mayRead, tool } from "../tool.ts"
import { accountName, counted, formatMoney, mediumDate, pathOf } from "../words.ts"

/* What was bought, read off a receipt. It's put on the payment that's here for it, or waits for the statement with it. No payment is ever made. */

const failed = Result.mapError(({ message }: { readonly message: string }) => new NotDealt({ message }))
const takes = {
  store: needed(text("As printed, e.g. \"Costco Wholesale #101 Springfield\"")),
  date: needed(day()),
  time: text("e.g. \"14:32\", if printed"),
  lines: needed(listOf(needed(group({
    text: needed(text("As printed, e.g. \"KS MLK 2% 4L\"")),
    name: text("Plain name, e.g. \"Milk 2% 4L\". Use an existing catalogue item's name when it's the same product. The line always gets this name; if the printed text is linked to an item with another name, itemNames says what happens to the catalogue."),
    quantity: number(), unit: text("e.g. jug, kg"), unitPrice: money("Dollars for one"), amount: needed(money("The line's total in dollars; negative for a discount")),
    category: text("A category path from get_finance_context, e.g. \"Food › Groceries\"")
  })), "Every line, in order. A discount or coupon is its own line with a negative amount, right after what it applies to.")),
  taxes: listOf(needed(group({ name: needed(text()), amount: needed(money()) }))),
  subtotal: money(),
  total: needed(money("What was paid. Lines plus taxes must equal it to the cent. Negative for a refund.")),
  payment: group({
    method: text("e.g. Visa, American Express, Debit, Cash. Without last4, a card's kind picks the accounts named for it; Cash matches no statement."),
    last4: text("Last four digits of the card as printed (a phone wallet can print another number than the card's). It picks the account: only accounts with that card number are matched, and with none the receipt waits.")
  }),
  itemNames: oneOf(["auto", "rename", "newItem"], "When a line's name differs from the catalogue item its printed text is linked to. auto (default): rename the item if no other transaction's line uses it, otherwise make a new item for the name. rename: rename the item. newItem: make a new item and leave the old one. The answer says which happened."),
  source: text("Where it came from, e.g. \"Photo IMG_2041.jpg\""),
  note: text()
}
type Sent = Given<typeof takes>

/** Without what was left out. */
const given = <T extends object>(all: T): { readonly [K in keyof T]?: Exclude<T[K], undefined> } => Object.fromEntries(Object.entries(all).filter(([, v]) => v !== undefined)) as { [K in keyof T]?: Exclude<T[K], undefined> }
const inDollars = (c: Cents | undefined) => (c === undefined ? undefined : dollars(c))

const receiptFrom = ({ date, itemNames: _, lines, payment, store, subtotal, taxes, total, ...more }: Sent): Receipt => asReceipt({
  store, date, total: dollars(total), ...given({ ...more, subtotal: inDollars(subtotal) }), ...(payment ? { payment: given(payment) } : {}), ...(taxes ? { taxes: taxes.map((t) => ({ name: t.name, amount: dollars(t.amount) })) } : {}),
  lines: lines.map(({ amount, text, unitPrice, ...line }) => ({ text, amount: dollars(amount), ...given({ ...line, unitPrice: inDollars(unitPrice) }) }))
})

/** A transaction by its account and id. What the bank called it, and when it was, are only for an assistant that may read them. */
const rowNamed = (asked: Asked, h: Household, { account, day, payee, row }: RegisterRow): string =>
  `${mayRead(asked) ? `“${payee || "No name"}” on ${mediumDate(day)}` : "a transaction"} in ${accountName(h, account)} (transaction id ${row})`
const rowIn = (h: Household, id: RowId | undefined): RegisterRow | undefined => register(h.ledger).find((r) => r.row === id)
const linesOn = (h: Household, row: RowId): ReadonlyArray<TypedLine> => tell(h.ledger, row)?.typed.lines ?? []

const noteWords = (n: CatalogueNote): string => {
  const old = `“${n.from}”`, is = `“${n.to}”`
  if (n.kind === "linked") return `“${n.text}” now links to the catalogue item ${is} instead of ${old}.`
  if (n.kind === "renamed") {
    return `Renamed the catalogue item ${old} to ${is}${n.uses === 0 ? " (no other transaction's line used it)."
      : `; ${counted(n.uses, "past line links", "past lines link")} to it and keep their own names (rename_item with renameLines renames them).`}`
  }
  const keeps = n.uses === 0 ? "" : n.uses === 1 ? " and keeps its past line" : ` and keeps its ${n.uses} past lines`
  return `Made a new catalogue item ${is} for “${n.text}”. ${old} is unchanged${keeps}${nameKey(n.from) === nameKey(n.text) ? "." : `, and no longer matches “${n.text}”.`}`
}

/** What became of its lines on the transaction that it had already. */
const rewritten = (asked: Asked, after: Household, { had, isEdited }: AddedReceipt, row: RowId): string => {
  const before = linesOn(asked.household, row), now = linesOn(after, row), isSame = had !== undefined && paymentHere(asked.household, had)?.row === row
  if (isSame && isEdited) return "Its lines were changed since it was read, so they're left as they are."
  if (!mayRead(asked)) return `Its transaction now has this receipt's ${counted(now.length, "line")}.`
  if (!isSame) return before.length === 0 ? "" : `Its ${counted(before.length, "earlier line was", "earlier lines were")} replaced by this receipt's ${now.length}.`
  const changes = lineChanges(before, now)
  return changes.length === 0 ? "Its transaction's lines were already as this copy has them; nothing on it changed." : `Its transaction's lines: ${changes.join("; ")}.`
}
const letGo = (asked: Asked, { isEdited, letGoOf }: AddedReceipt): string | undefined => {
  const row = rowIn(asked.household, letGoOf)
  if (!row) return undefined
  return `It was matched to ${rowNamed(asked, asked.household, row)}, which its card isn't on, ${isEdited ? "but that was changed since, so the lines stay on it."
    : `so the lines it gave that were taken off.${isImported(row.posting) ? "" : " That one was typed in, maybe recorded from this receipt: delete_transaction can remove it if the user says so."}`}`
}

const noneYet = "No transaction matches it yet (same amount, from the day before to five days after, in an account its card can be in), so it will be matched when the statement with that purchase is imported."

const add = (sent: Sent, asked: Asked) => Result.gen(function*() {
  const { assistant, fresh, household: h } = asked, receipt = yield* failed(checkedReceipt(receiptFrom(sent)))
  const added = addReceipt(h, receipt, `From ${assistantInSentence(assistant)}`, fresh, sent.itemNames), after = yield* failed(change(h, added.command))
  const { had, notes, why } = added, what = `${receipt.store}, ${formatMoney(totalOf(receipt))} on ${mediumDate(receipt.date)}`, row = rowIn(after, added.row)
  const status = !row ? `Status: waiting. ${why ?? noneYet}` : had ? `Status: matched to ${rowNamed(asked, after, row)}.`
    : `Status: matched. It matched ${rowNamed(asked, after, row)}, which is now split into ${counted(linesOn(after, row.row).length, "line")}.`
  const first = [had ? `This receipt (${what}) was already in the app; it's been replaced with this copy.` : `Added the receipt from ${what}.`, letGo(asked, added), status]
  const inApp = categoryCalled(h.ledger.categories), known = new Set((h.purchases.catalogue ?? []).map((i): CatalogueItemId => i.id)), told = new Set(notes.map((n) => n.to))
  const made = (after.purchases.catalogue ?? []).filter((i) => !known.has(i.id) && !told.has(i.name)).map((i) => i.name)
  const unknown = [...new Set(receipt.lines.flatMap((l) => (l.category !== undefined && inApp(l.category) === undefined ? [l.category] : [])))]
  return yield* did(added.command, [
    first.filter((s) => s !== undefined).join(" "), had && row ? rewritten(asked, after, added, row.row) : "", notes.length > 0 ? `Catalogue: ${notes.map(noteWords).join(" ")}` : "",
    made.length > 0 ? `New in the item catalogue: ${made.toSorted().join(", ")}.` : "",
    unknown.length > 0 ? `Not categories the app has, so those lines go under the transaction's category: ${unknown.toSorted().join(", ")}.` : ""
  ].filter((s) => s !== "").join("\n"), `added a receipt from ${what}.`)
})

// ── Taking one away ─────────────────────────────────────────────────────────────────────────────────────────────────

const needs = "It needs the receipt's store, date (yyyy-mm-dd) and total."
const removing = {
  store: needed(text(), needs), date: needed(day(), needs), total: needed(money(), needs), time: text("As list_receipts gives it, when two receipts are alike otherwise"),
  clear_lines: flag("Also take off the lines this receipt gave its transaction. Default false.")
}

const remove = ({ clear_lines: clears = false, date, store, time, total }: Given<typeof removing>, asked: Asked) => Result.gen(function*() {
  const { household: h } = asked, key = nameKey(store), found = (h.purchases.receipts ?? []).filter(({ receipt: r }) => {
    const its = nameKey(r.store)
    return r.date === date && totalOf(r) === total && (its.includes(key) || key.includes(its)) && (time === undefined || r.time === time)
  }), [s] = found
  if (!s || found.length > 1) {
    return yield* refuse(s ? "More than one receipt fits; give the store's full name, or the time list_receipts shows."
      : `No receipt from ${store} on ${mediumDate(date)} for ${formatMoney(total)}${time === undefined ? "" : ` at ${time}`}.`)
  }
  const { command } = yield* removeReceipt(h, s.id, { withLines: clears }), after = yield* failed(change(h, command)), row = paymentHere(h, s), what = `the receipt from ${s.receipt.store} on ${mediumDate(date)}`
  if (!row) return yield* did(command, `Removed ${what}. It wasn't matched to a transaction.`, `removed ${what}.`)
  const isCleared = linesOn(h, row.row).length > 0 && linesOn(after, row.row).length === 0, category = rowIn(after, row.row)?.category
  const lines = isCleared ? `no longer has its lines${mayRead(asked) ? `: it's filed under ${category === undefined ? "no category yet" : pathOf(h, category)} as one amount` : ""}.`
    : clears ? "keeps its lines: they didn't come from this receipt." : "keeps its lines (clear_lines takes them off)."
  return yield* did(command, [
    `Removed ${what}. Its transaction, ${rowNamed(asked, h, row)}, ${lines} A receipt can be matched to it again.`,
    ...(isImported(row.posting) ? [] : ["It was typed in, maybe recorded from this receipt: the user can delete it (delete_transaction) if it shouldn't be there."])
  ].join(" "), `removed ${what}.`)
})

export const addingReceipts = {
  add_receipt: tool("Adds a receipt. The app splits the matching card or bank transaction into its lines, or keeps the receipt waiting until the statement with that purchase is imported, and adds new products to its item catalogue. Only a transaction in an account the receipt's card can be in is matched: the card's last four digits pick the account (an account can have several card numbers), and a card no account has leaves it waiting; it never creates a transaction. A transaction whose lines came from a receipt since removed can be matched again. Returns its status (matched, with the transaction's id and account, or waiting and why) and what happened to the catalogue. Adding the same receipt again (same store, date and total, and the same time or, without one, the same lines) replaces it and rewrites its transaction's lines, saying line by line what changed; another purchase alike is added as its own.", takes, add),
  remove_receipt: tool("Removes a receipt, e.g. one added by mistake. Its transaction can then be matched by a receipt again. With clear_lines, the lines this receipt gave the transaction are taken off too, leaving it under its one category; without, it keeps them. A transaction recorded from the receipt (cash) is left for the user to delete (delete_transaction). Returns the affected transaction's id.", removing, remove)
}
