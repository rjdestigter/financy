import { Result } from "effect"
import { change, type Household, type HouseholdCommand } from "../contexts/household/index.ts"
import { cardEndings } from "../contexts/importing/index.ts"
import {
  type Account, areLinesChanged, categoryCalled, entryTyped, isCash, isImported, type LineLink, register, type RegisterRow, toReview, type TypedIn, type TypedLine, waits, problemWith
} from "../contexts/ledger/index.ts"
import {
  addsUp, belongsOn, boughtLines, canRecordIn, copyOf, itemCalled, type Known, mainCategory, noteOf, type CatalogueNote, type Naming, type Payer, paymentOf, paymentWith, type Receipt, receiptsFitting, receiptsFor, type StoredReceipt, totalOf,
  waitingReceipts, whyWaiting
} from "../contexts/purchases/index.ts"
import { type AccountId, type CatalogueItemId, type Day, Days, type EntryId, type LineId, Money, type ReceiptId, remembered, type RowId } from "../shared-kernel/index.ts"
import { type Dealt, type Fresh, NotDealt, together } from "./dealing.ts"

/*
 * Receipts: a payment put in the lines of what was bought. One that comes before its statement waits for it, and nothing here moves any
 * money: the lines always add up to the payment.
 */

type Doing = Result.Result<Dealt, NotDealt>
const refuse = (message: string): Doing => Result.fail(new NotDealt({ message }))
const ledger = (command: Extract<HouseholdCommand, { domain: "ledger" }>["command"]): HouseholdCommand => ({ domain: "ledger", command })
const purchases = (command: Extract<HouseholdCommand, { domain: "purchases" }>["command"]): HouseholdCommand => ({ domain: "purchases", command })
const count = (n: number, one: string, more = `${one}s`): string => `${n} ${n === 1 ? one : more}`

// ── What's known ────────────────────────────────────────────────────────────────────────────────────────────────────

const payersOf = (h: Household): ReadonlyArray<Payer> => {
  const links = new Map(h.importing.links.map((l) => [l.account, l]))
  return h.ledger.accounts.map(({ id, kind, name }) => ({ id, name, kind, endings: cardEndings(links.get(id) ?? {}) }))
}
const known = remembered((h: Household): Known => ({ rows: register(h.ledger), payers: payersOf(h), receipts: h.purchases.receipts ?? [] }))
/** Whether a receipt says nothing against the payment it's on: a card it was paid with is that account's. */
export const isPaidFrom = (h: Household, receipt: Receipt, row: RegisterRow): boolean => belongsOn(receipt, row, payersOf(h), !isImported(row.posting))

/** A household with changes made to it one after another, as the one change they come to. */
interface Working {
  readonly h: Household
  readonly commands: ReadonlyArray<HouseholdCommand>
}
const start = (h: Household): Working => ({ h, commands: [] })
const then = ({ commands, h }: Working, ...more: ReadonlyArray<HouseholdCommand>): Working => ({
  h: Result.getOrThrow(change(h, together(more))), commands: [...commands, ...more]
})

// ── Reading one into the household ──────────────────────────────────────────────────────────────────────────────────

/** How often each item is on a line of a payment other than this one. */
const usesBesides = (h: Household, row: RowId | undefined): ((item: CatalogueItemId) => number) => {
  const items = register(h.ledger).flatMap((r) => (r.row === row ? [] : r.parts.flatMap((p) => (p.line?.item === undefined ? [] : [p.line.item]))))
  return (item) => items.filter((i) => i === item).length
}

/** Its things, in the catalogue now, and its lines on the payment when there is one. */
const read = (so: Working, s: StoredReceipt, row: RowId | undefined, { id }: Fresh, { isLookedAt = false, naming = "auto" }: { readonly isLookedAt?: boolean; readonly naming?: Naming } = {}): Working & { readonly notes: ReadonlyArray<CatalogueNote> } => {
  const { h } = so, { categories } = h.ledger, active = new Set(categories.filter((c) => !c.archived).map((c) => c.id)), before = h.purchases.catalogue ?? []
  const { catalogue, lines, notes } = boughtLines(before, s.receipt, { naming, categoryCalled: categoryCalled(categories), isInUse: (c) => active.has(c), uses: usesBesides(h, row), newId: id })
  const typed = lines.map(({ amount, category, item, name, quantity, unit }): TypedLine => ({
    amount, category, line: { id: id() as LineId, name, ...(quantity === undefined ? {} : { quantity }), ...(unit === undefined ? {} : { unit }), ...(item === undefined ? {} : { item }) }
  }))
  const { transactionID: _, ...waiting } = s
  return { notes, ...then(
    so, ...(catalogue === before ? [] : [purchases({ kind: "keepCatalogue", catalogue })]),
    purchases({ kind: "keepReceipt", receipt: row === undefined ? waiting : { ...waiting, transactionID: row } }),
    ...(row === undefined ? [] : [ledger({ kind: "splitRow", row, receipt: s.id, lines: typed, category: mainCategory(lines), note: noteOf(s.receipt), isLookedAt })])
  ) }
}

/** Lines named like something in the catalogue are that. */
const link = (so: Working): Working => {
  const { catalogue = [] } = so.h.purchases, active = new Set(so.h.ledger.categories.filter((c) => !c.archived).map((c) => c.id))
  const links = catalogue.length === 0 ? [] : register(so.h.ledger).flatMap((r) => (r.isMove ? [] : r.parts.flatMap(({ line }): ReadonlyArray<LineLink> => {
    const item = line && line.item === undefined && line.billLine === undefined ? itemCalled(catalogue, line.name) : undefined
    return line && item ? [{ line: line.id, item: item.id, category: item.categoryID !== undefined && active.has(item.categoryID) ? item.categoryID : undefined }] : []
  })))
  return links.length === 0 ? so : then(so, ledger({ kind: "linkLines", links }))
}

/** Receipts whose payment is another row now, since it was moved to another account. */
const follow = (so: Working): Working => (known(so.h).receipts).reduce((now, s) => {
  if (s.transactionID === undefined) return now
  const row = paymentWith(s, known(now.h))
  return row === undefined || row.row === s.transactionID ? now : then(now, purchases({ kind: "keepReceipt", receipt: { ...s, transactionID: row.row } }))
}, so)

/** Finds the payments of those that wait, the earliest added first. */
const match = (so: Working, fresh: Fresh): Working & { readonly matched: number } =>
  waitingReceipts(known(so.h)).reduce<Working & { readonly matched: number }>((now, s) => {
    const row = paymentOf(s.receipt, known(now.h))
    return row ? { ...read(now, s, row.row, fresh), matched: now.matched + 1 } : now
  }, { ...so, matched: 0 })

/**
 * What follows by itself from any change: a receipt that waited finds its payment, one whose payment moved goes along, and lines are
 * linked to what they are. Undefined when nothing does.
 */
export const receiptsAfter = (h: Household, fresh: Fresh): { readonly command: HouseholdCommand; readonly matched: number } | undefined => {
  const { commands, matched, ...done } = match(follow(start(h)), fresh), all = link({ h: done.h, commands })
  return all.commands.length === 0 ? undefined : { command: together(all.commands), matched }
}

// ── Adding one ──────────────────────────────────────────────────────────────────────────────────────────────────────

const dated = (r: RegisterRow): string => `${r.payee || "a payment"} on ${Days.mediumDate(r.day)}`

/** Whether a payment's lines are what its receipt gave it, so reading that again would change nothing. */
const isAsRead = (h: Household, s: StoredReceipt, row: RegisterRow, fresh: Fresh): boolean => {
  if (!addsUp(s.receipt) || row.amount !== Money.negate(totalOf(s.receipt))) return false
  const again = register(link(read(start(h), s, row.row, fresh)).h.ledger).find((r) => r.row === row.row)
  return again !== undefined && !areLinesChanged(row.parts, again.parts)
}

export interface AddedReceipt extends Dealt {
  /** The copy of it that was here. */
  readonly had: StoredReceipt | undefined
  /** The payment it has now. */
  readonly row: RowId | undefined
  /** One it was on, that its card isn't on. */
  readonly letGoOf: RowId | undefined
  /** Lines that someone changed since it was read stay as they are, on the payment it has or on the one it let go of. */
  readonly isEdited: boolean
  /** Why it waits, when that's known. */
  readonly why: string | undefined
  readonly notes: ReadonlyArray<CatalogueNote>
}

/** Adds a receipt. The same one read again takes its earlier copy's place, and its payment's lines are what this copy says. */
export const addReceipt = (h: Household, receipt: Receipt, fileName: string, fresh: Fresh, naming: Naming = "auto"): AddedReceipt => {
  const had = copyOf(receipt, h.purchases.receipts ?? []), time = receipt.time ?? had?.receipt.time
  const copy: Receipt = { ...receipt, ...(time === undefined ? {} : { time }) }
  const held = had && paymentWith(had, known(h)), stays = held && belongsOn(copy, held, payersOf(h), !isImported(held.posting))
  const s: StoredReceipt = had ? { ...had, receipt: copy, fileName } : { id: fresh.id() as ReceiptId, receipt: copy, fileName, added: fresh.now }
  const { transactionID: _, ...waiting } = s
  // It was matched where its card isn't, which only a file from before can have: that payment is let go of.
  // Lines someone changed since stay on it, as theirs.
  const isEdited = had !== undefined && held !== undefined && !isAsRead(h, had, held, fresh), isLetGo = held !== undefined && !stays, isIts = held?.posting.receipt === undefined || held.posting.receipt === s.id
  const so = isLetGo ? then(start(h), purchases({ kind: "keepReceipt", receipt: waiting }), ...(isIts ? [ledger({ kind: "unsplitRow", row: held.row, note: noteOf(had!.receipt), keepsLines: isEdited })] : [])) : start(h)
  const row = stays ? held : paymentOf(copy, known(so.h))
  const isChanged = stays === true && isEdited
  const lined = isChanged ? { ...then(so, purchases({ kind: "keepReceipt", receipt: s })), notes: [] } : read(so, s, row?.row, fresh, { naming }), done = isChanged ? lined : link(lined), what = `${fileName}: receipt from ${copy.store}, ${Money.formatMoney(totalOf(copy))} on ${Days.mediumDate(copy.date)}`
  const why = row ? undefined : whyWaiting(copy, payersOf(done.h))
  return {
    had, row: row?.row, letGoOf: isLetGo ? held.row : undefined, isEdited, why, notes: lined.notes, command: together(done.commands),
    says: had ? `${what}, read before: updated.${isLetGo ? ` It was on ${dated(held)}, which its card isn't on, ${isEdited ? "but that was changed since, so the lines stay on it" : "so its lines were taken off that"}.` : isChanged ? ` ${dated(held)} was changed since, so its lines were left as they are.` : ""}${why === undefined ? "" : ` ${why}`}`
      : row ? `${what}, matched to ${dated(row)} and split into ${count(copy.lines.length, "line")}.`
      : `${what}. ${why ?? "It's waiting for the statement with that purchase."}`
  }
}

// ── Splitting what waits to be looked at ────────────────────────────────────────────────────────────────────────────

/** The receipt each of these rows could be split with. */
export const receiptsOffered = (h: Household, rows: ReadonlyArray<RegisterRow>): ReadonlyMap<RowId, StoredReceipt> => receiptsFitting(rows, known(h))

interface Split {
  readonly payee: string
  readonly items: number
  /** Of its lines' own. */
  readonly categories: ReadonlyArray<string>
  readonly isStillHere: boolean
}
const splitWords = (splits: ReadonlyArray<Split>, without: number): string => {
  const [one] = splits
  if (one && splits.length === 1 && without === 0) {
    const what = `Split ${one.payee || "it"} using its receipt`
    return one.isStillHere ? `${what}. It still needs a category, so it's still here. Press C to choose one.`
      : `${what}: ${count(one.items, "item")}${one.categories.length === 0 ? "" : one.categories.length === 1 ? `, all in ${one.categories[0]}` : ` in ${count(one.categories.length, "category", "categories")}`}.`
  }
  const still = splits.filter((s) => s.isStillHere).length
  return `Split ${count(splits.length, "purchase")} using ${splits.length === 1 ? "its receipt" : "their receipts"}.${
    still === 0 ? "" : ` ${still} still ${still === 1 ? "needs a category, so it's" : "need a category, so they're"} still here.`}${
    without === 0 ? "" : ` ${without} ${without === 1 ? "has no receipt and is" : "have no receipt and are"} still here.`}`
}

/** Splits rows that wait to be looked at by the receipts that fit them. The ones without a receipt stay as they are. */
export const splitWithReceipts = (h: Household, rows: ReadonlySet<RowId>, fresh: Fresh): Doing => {
  const waiting = toReview(h.ledger).filter((r) => rows.has(r.row)), plan = receiptsFor(waiting, known(h))
  if (plan.size === 0) return refuse(waiting.length === 1 ? "No receipt fits that one." : "No receipt fits any of those.")
  const done = link([...plan].reduce<Working>((so, [row, s]) => read(so, s, row, fresh, { isLookedAt: true }), start(h))), after = new Map(register(done.h.ledger).map((r) => [r.row, r]))
  const names = new Map(h.ledger.categories.map((c) => [c.id, c.name]))
  const splits = [...plan].map(([row, s]): Split => {
    const r = after.get(row)!, own = new Set(r.parts.flatMap((p) => (p.category === undefined || p.line?.followsPayment ? [] : [p.category])))
    return { payee: r.payee, items: s.receipt.lines.length, categories: [...own].flatMap((c) => names.get(c) ?? []), isStillHere: waits(r) }
  })
  return Result.succeed({ command: together(done.commands), says: splitWords(splits, waiting.length - plan.size) })
}

// ── The list of them ────────────────────────────────────────────────────────────────────────────────────────────────

export interface WaitingReceipt {
  readonly stored: StoredReceipt
  /** Why no statement will settle it by itself, when that's known. */
  readonly why: string | undefined
  /** The accounts it can be recorded in. None when its card is on none. */
  readonly payable: ReadonlyArray<Account>
}
export interface ReceiptsHere {
  readonly says: string
  readonly waiting: ReadonlyArray<WaitingReceipt>
  /** The latest few that have their payment. */
  readonly matched: ReadonlyArray<{ readonly stored: StoredReceipt; readonly row: RowId }>
}
const matchedShown = 5

/** Receipts, the ones that wait first. Undefined when there are none. */
export const receiptsHere = (h: Household, mostMatched = matchedShown): ReceiptsHere | undefined => {
  const k = known(h)
  if (k.receipts.length === 0) return undefined
  const waiting = waitingReceipts(k).toSorted((a, b) => b.receipt.date - a.receipt.date), waits = new Set(waiting), payers = new Map(k.payers.map((p) => [p.id, p]))
  return {
    says: waiting.length === 0 ? "All matched to their transactions." : `${waiting.length} waiting for the statement with that purchase. They match when it's imported.`,
    waiting: waiting.map((stored) => ({
      stored, why: whyWaiting(stored.receipt, k.payers),
      payable: !addsUp(stored.receipt) ? [] : h.ledger.accounts.filter((a) => (isCash(a) || a.kind === "creditCard") && canRecordIn(stored.receipt, payers.get(a.id)!))
    })),
    matched: k.receipts.filter((s) => !waits.has(s)).toSorted((a, b) => b.added - a.added).slice(0, mostMatched)
      .flatMap((stored) => {
        const row = paymentWith(stored, k)
        return row ? [{ stored, row: row.row }] : []
      })
  }
}

const isWaiting = (h: Household, id: ReceiptId): StoredReceipt | undefined => waitingReceipts(known(h)).find((s) => s.id === id)

/** Records what a waiting receipt was for as paid from an account: in cash, say, which no statement has. */
export const recordReceipt = (h: Household, id: ReceiptId, account: AccountId, today: Day, fresh: Fresh): Doing => {
  const s = isWaiting(h, id), there = h.ledger.accounts.find((a) => a.id === account), payer = known(h).payers.find((p) => p.id === account)
  if (!s) return refuse("That receipt isn't waiting any more.")
  if (!there || !payer || !canRecordIn(s.receipt, payer)) return refuse(`Its card isn't on ${there?.name ?? "that account"}.`)
  if (!addsUp(s.receipt)) return refuse("Its lines and taxes don't add up to its total.")
  const { receipt } = s, total = totalOf(receipt), row = fresh.id() as RowId
  const typed: TypedIn = { kind: total < 0 ? "moneyIn" : "spending", account, amount: Money.cents(Math.abs(total)), day: receipt.date, payee: receipt.store, memo: noteOf(receipt) }
  const wrong = problemWith(h.ledger, typed, today)
  if (wrong) return refuse(wrong.message)
  const plain = entryTyped(h.ledger, typed, { entry: fresh.id() as EntryId, left: row, arrived: fresh.id() as RowId, recordedAt: fresh.now })
  // Nobody has looked at it yet, so it's in To review unless its lines say where all of it goes.
  const entry = { ...plain, postings: plain.postings.map((p) => (p.to === "account" ? { ...p, needsReview: true as const } : p)) }
  const recorded = then(start(h), ledger({ kind: "recordEntry", entry, adjustments: [fresh.id() as EntryId] }))
  return Result.succeed({ command: together(link(read(recorded, s, row, fresh)).commands), says: `Recorded the ${receipt.store} receipt ${total < 0 ? "into" : "from"} ${there.name}.` })
}

/** The payment a receipt has. */
export const paymentHere = (h: Household, s: StoredReceipt): RegisterRow | undefined => paymentWith(s, known(h))

/** Takes a receipt away. The lines it gave stay, and another receipt can take their place, unless they're to go with it. */
export const removeReceipt = (h: Household, id: ReceiptId, { withLines = false }: { readonly withLines?: boolean } = {}): Doing => {
  const s = h.purchases.receipts?.find((r) => r.id === id), row = s && paymentHere(h, s), removed = purchases({ kind: "removeReceipt", receipt: id })
  if (!s) return refuse("That receipt isn't there any more.")
  const isIts = row !== undefined && (row.posting.receipt === undefined ? row.memo === noteOf(s.receipt) : row.posting.receipt === id)
  return Result.succeed({
    command: withLines && isIts ? together([removed, ledger({ kind: "unsplitRow", row: row.row, note: noteOf(s.receipt) })]) : removed, says: `Removed the ${s.receipt.store} receipt.`
  })
}
