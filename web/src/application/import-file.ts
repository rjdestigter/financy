import { Result } from "effect"
import { isBillFile, readBill } from "../contexts/billing/index.ts"
import { change, type Household, type HouseholdCommand } from "../contexts/household/index.ts"
import {
  type AccountHere, accountsMatched, type BankFile, couldBeA, couldBeSameNumber, FileRefusal, type FileRow, type FileToPlace, type Found, type Here, type ImportRecord, kindNamed, lookUp, newsOfBalance, ownersAmong, placeFile,
  type PlacedFile, unknownAccounts, type UnknownAccount, unnamedAccount, whatIsHere
} from "../contexts/importing/index.ts"
import { type Account, type AccountKind, findAccount, type KnownBalance, register } from "../contexts/ledger/index.ts"
import { knownDay as mortgageKnownDay } from "../contexts/mortgage/index.ts"
import { type AccountId, type Day, Days, type EntryId, type PartId, type RowId } from "../shared-kernel/index.ts"
import { isReceiptFile, readReceipt } from "../contexts/purchases/index.ts"
import type { Dealt, Fresh } from "./dealing.ts"
import { inFileOrder } from "./day-order.ts"
import { fileBill } from "./bills/file-bill.ts"
import { addReceipt, receiptsAfter } from "./receipts.ts"
import { type NewRow, statementEntries } from "./statement-entries.ts"

/*
 * Bringing a bank's file in: which account its rows are for, the ones that aren't here yet, and the balance it gives. All of it
 * is one change with one Undo, or nothing happens.
 */

export interface FileToImport extends FileToPlace {
  /** The person's answer, for what it calls accounts that nothing here says. */
  readonly whose?: ReadonlyMap<string, AccountId>
}

export interface Imported {
  readonly command: HouseholdCommand
  readonly says: string
  readonly record: ImportRecord
  /** Accounts in the file that none here answers to. Their rows wait until someone says. */
  readonly unknown: ReadonlyArray<UnknownAccount>
}

// ── What's here ─────────────────────────────────────────────────────────────────────────────────────────────────────

export const accountsHere = (h: Household): ReadonlyArray<AccountHere> => {
  const rows = Map.groupBy(register(h.ledger), (r) => r.account), links = new Map(h.importing.links.map((l) => [l.account, l]))
  return h.ledger.accounts.map(({ id, kind, known, name }): AccountHere => {
    const { csv, importKey } = links.get(id) ?? {}, mine = rows.get(id) ?? []
    const days = mine.filter((r) => r.posting.bank?.fingerprint !== undefined).map((r) => r.day)
    return {
      id, kind, name, known, isUnused: mine.length === 0, ...(importKey === undefined ? {} : { importKey }), ...(csv ? { layout: csv } : {}),
      ...(days.length > 0 ? { imported: { first: days.reduce(Days.earliest), last: days.reduce(Days.latest) } } : {}),
      // Nothing kept says so, but any other file leaves a key or a layout, or gives its rows ids or balances.
      takesUnnamed: !importKey && !csv && mine.some(({ posting: { bank } }) => bank?.balance === undefined && bank?.fingerprint?.startsWith(`${id}|`) === true)
    }
  })
}

export const rowsHere = (h: Household): Here => whatIsHere(register(h.ledger).map((r) => ({ account: r.account, day: r.day, amount: r.amount, fingerprint: r.posting.bank?.fingerprint })))

const together = (...commands: ReadonlyArray<HouseholdCommand>): HouseholdCommand => ({ domain: "together", commands })
const after = (h: Household, command: HouseholdCommand): Result.Result<Household, FileRefusal> =>
  Result.mapError(change(h, command), (e) => new FileRefusal({ reason: "unrecognised", message: e.message }))

/** The accounts a file needs, and what their files are known by. */
const makeAccounts = ({ accounts, links }: Pick<PlacedFile, "accounts" | "links">, today: Day, { id, now }: Fresh): HouseholdCommand => together(
  ...accounts.flatMap(({ balance, day, id: account, isNew, kind, name }): ReadonlyArray<HouseholdCommand> => {
    const known: KnownBalance | undefined = balance && { amount: balance.amount, day: balance.day, setAt: now }
    if (!isNew) return known ? [{ domain: "ledger", command: { kind: "setKnownBalance", account, known, adjustment: id() as EntryId, today } }] : []
    const made: Account = { id: account, name, kind, known: known ?? { amount: 0 as KnownBalance["amount"], day }, includeInCash: isSpendingMoney(kind) }
    return [{ domain: "ledger", command: { kind: "openAccount", account: made, entry: id() as EntryId } }]
  }),
  ...links.map((link): HouseholdCommand => ({ domain: "importing", command: { kind: "link", link } }))
)
/** Counted as money for spending unless it's switched off. */
export const isSpendingMoney = (kind: AccountKind): boolean => kind === "chequing" || kind === "savings" || kind === "cash"

// ── Its rows ────────────────────────────────────────────────────────────────────────────────────────────────────────

const oldestFirst = (a: FileRow, b: FileRow): number => a.day - b.day || b.index - a.index

/** The day an account's balance is known for. A mortgage's can be known for a later day than its account's. */
const knownDay = (h: Household, { id, known }: Account): Day =>
  h.mortgage?.accountID === id ? Days.latest(known.day, mortgageKnownDay(h.mortgage)) : known.day

const newBalance = (h: Household, account: Account, rows: ReadonlyArray<FileRow>, hasNews: boolean, today: Day): Pick<KnownBalance, "amount" | "day"> | undefined => {
  const given = newsOfBalance(rows, { hasNews, today, known: knownDay(h, account), isWaiting: account.waitingForBalance === true && account.known.setAt === undefined })
  return given && { amount: given.amount, day: given.day }
}

const newClosing = ({ known: now, waitingForBalance }: Account, { known }: Closing, closes: boolean): Closing["known"] | undefined =>
  closes && (waitingForBalance === true || now.amount !== known.amount || now.day !== known.day) ? known : undefined

const names = new Intl.ListFormat("en", { type: "conjunction", style: "long" })
const count = (n: number, one: string, more = `${one}s`): string => `${n} ${n === 1 ? one : more}`

const saying = (file: string, format: From, { accountNames, added, duplicates, matched, needsReview, receiptsMatched = 0 }: ImportRecord, made: ReadonlyArray<string>, unknown: ReadonlyArray<string>): string => {
  const into = accountNames.filter((n) => !made.includes(n))
  const parts = [
    `${added} added${into.length > 0 ? ` to ${names.format(into)}` : ""}${made.length > 0 ? `${into.length > 0 ? " and" : " to"} the new ${made.length === 1 ? "account" : "accounts"} ${names.format(made)}` : ""}`,
    ...(duplicates > 0 ? [`${duplicates} already here`] : []), ...(matched > 0 ? [`${matched} matched ${matched === 1 ? "a scheduled item" : "scheduled items"}`] : []),
    ...(needsReview > 0 ? [`${count(needsReview, "needs", "need")} a category`] : []), ...(receiptsMatched > 0 ? [`${count(receiptsMatched, "receipt")} matched`] : [])
  ]
  return `${file} (${format}): ${parts.join(", ")}.${unknown.length > 0 ? ` No account for: ${unknown.join(", ")}.` : ""}`
}

/** What it came as: a kind of file, or straight from where it's kept. */
type From = BankFile["format"] | "Wealthsimple" | "read"

const noAccount = "No account matched, so nothing was added. Say which account it's for, or import it again to be asked."
/** What a file calls an account, for the person. */
export const calledInFile = ({ accountText }: Pick<UnknownAccount, "accountText">): string => (accountText === "" || accountText === unnamedAccount ? "an account it doesn't name" : accountText)

/** How many of these rows still wait for a category. */
const waitingAmong = (h: Household, rows: ReadonlySet<RowId>): number => register(h.ledger).filter((r) => rows.has(r.row) && r.posting.needsReview).length

/** What a statement closes at, with all of its rows in it. */
export interface Closing {
  readonly account: AccountId
  readonly known: Pick<KnownBalance, "amount" | "day">
}
/** Whether it's the account's balance now: unless that's known for a later day. One that nothing was ever in, or that waits, has none of its own. */
export const isClosingNow = (h: Household, { account: id, known }: Closing): boolean => {
  const a = findAccount(h.ledger, id)
  if (!a) return false
  const isBlank = a.known.setAt === undefined && (a.waitingForBalance === true || (a.known.amount === 0 && !register(h.ledger).some((r) => r.account === id)))
  return isBlank || known.day >= a.known.day
}

/** Brings rows in, each to the account it's given or that answers to what the file calls it. */
export const withRows = (h: Household, { closing, format, rows }: Pick<PlacedFile, "rows"> & { readonly format: From; readonly closing?: Closing }, file: Pick<FileToImport, "name" | "whose">, made: ReadonlyArray<string>, today: Day, fresh: Fresh, saidHere?: ReadonlyMap<RowId, AccountId>): Imported => {
  const accounts = accountsHere(h), owners = new Map([...ownersAmong(accounts)(rows), ...(file.whose ?? [])])
  const own = rows.toSorted(oldestFirst).flatMap((row) => {
    const account = findAccount(h.ledger, (row.account ?? owners.get(row.accountText)) as AccountId)
    return account ? [{ account, row }] : []
  })
  const listed = own.filter((r) => !r.row.isBalanceOnly)
  const found = lookUp(listed.map(({ account, row }) => ({ row, account: account.id })), rowsHere(h))
  const isNew = (f: Found) => !f.isHere, added = listed.flatMap((r, i): ReadonlyArray<NewRow> => {
    const f = found[i]!
    return f.isHere ? [] : [{ ...r, fingerprint: f.fingerprint }]
  })
  const closes = closing !== undefined && isClosingNow(h, closing)
  // What's on a statement was in the account when that closed, so also in a balance that's known for a later day.
  const { needCategory, matched, replaced, ...entries } = statementEntries(h, closing ? added.map((r) => ({ ...r, isInBalance: true })) : added, fresh, saidHere)
  const sides = (some: typeof entries.added): number => some.reduce((n, e) => n + e.postings.filter((p) => p.to === "account").length, 0)
  const recorded: HouseholdCommand = {
    domain: "ledger",
    command: { kind: "recordStatement", ...entries, adjustments: Array.from({ length: sides(entries.added) + 2 * sides(entries.revised) + 2 * (entries.removed.length + entries.revised.length) }, () => fresh.id() as EntryId) }
  }

  const news = new Set(listed.flatMap((r, i) => (isNew(found[i]!) || (found[i] as { isRead: boolean }).isRead ? [r.account.id] : [])))
  const balances = [...Map.groupBy(own, (r) => r.account)].flatMap(([account, mine]) => {
    const known = closing ? newClosing(account, closing, closes) : newBalance(h, account, mine.map((r) => r.row), news.has(account.id), today)
    return known ? [{ account, known }] : []
  })
  const touched = new Set([...news, ...balances.map((b) => b.account.id)]), into = h.ledger.accounts.filter((a) => touched.has(a.id)), days = added.map((r) => r.row.day)
  const unknown = unknownAccounts(rows, accounts, today).filter((u) => file.whose?.has(u.accountText) !== true)
  const inOrder = Result.match(change(h, recorded), {
    onFailure: () => [], onSuccess: (now) => inFileOrder(h, now, added.map((r) => ({ account: r.account.id, fingerprint: r.fingerprint })))
  })
  const brought = together(recorded, ...inOrder, ...balances.map(({ account, known }): HouseholdCommand => (
    { domain: "ledger", command: { kind: "setKnownBalance", account: account.id, known: { ...known, setAt: fresh.now }, adjustment: fresh.id() as EntryId, today } })))
  // What was bought is told on the payments that just came in, or that these are the bank's copy of.
  const receipts = Result.match(change(h, brought), {
    onFailure: () => undefined,
    onSuccess: (now) => {
      const found = receiptsAfter(now, fresh), left = found && Result.getOrElse(change(now, found.command), () => now)
      return found && left && { ...found, filed: waitingAmong(now, needCategory) - waitingAmong(left, needCategory) }
    }
  })
  const record: ImportRecord = {
    id: fresh.id() as PartId, date: fresh.now, fileName: file.name, accountNames: into.map((a) => a.name), accountIDs: into.map((a) => a.id),
    added: added.length, duplicates: listed.length - added.length, matched, needsReview: Math.max(0, needCategory.size - (receipts?.filed ?? 0)),
    ...(days.length > 0 ? { firstDay: days.reduce(Days.earliest), lastDay: days.reduce(Days.latest) } : {}),
    ...(replaced > 0 ? { replacedManual: replaced } : {}),
    ...(receipts && receipts.matched > 0 ? { receiptsMatched: receipts.matched } : {}),
    ...(listed.length === 0 && unknown.length > 0 && into.length === 0 ? { problem: noAccount } : {})
  }
  return {
    command: together(brought, ...(receipts ? [receipts.command] : []), { domain: "importing", command: { kind: "keepRecord", record } }),
    record, unknown, says: saying(file.name, format, record, made, unknown.map(calledInFile))
  }
}

/** Reads a bank's file, and says what bringing it in does, or why it can't be. */
export const importFile = (h: Household, file: FileToImport, today: Day, fresh: Fresh): Result.Result<Imported, FileRefusal> => Result.gen(function*() {
  const placed = yield* placeFile(file, { accounts: accountsHere(h), here: rowsHere(h), today, newId: () => fresh.id() as AccountId })
  const accounts = makeAccounts(placed, today, fresh), ready = yield* after(h, accounts)
  const imported = withRows(ready, placed, file, placed.accounts.flatMap((a) => (a.isNew ? [a.name] : [])), today, fresh)
  return { ...imported, command: together(accounts, imported.command) }
})

/** Keeps that a file couldn't be read, and why. */
export const keepRefusal = (file: string, { message }: FileRefusal, { id, now }: Fresh): HouseholdCommand => ({
  domain: "importing",
  command: {
    kind: "keepRecord",
    record: { id: id() as PartId, date: now, fileName: file, accountNames: [], added: 0, duplicates: 0, matched: 0, needsReview: 0, problem: message }
  }
})

// ── Saying whose it is ──────────────────────────────────────────────────────────────────────────────────────────────

/** The accounts a file's unknown one can be: not one whose kind rules it out. */
export const couldBe = (h: Household, unknown: UnknownAccount): ReadonlyArray<Account> => h.ledger.accounts.filter((a) => couldBeA(a.kind, unknown))

/** A new account for what a file calls one, as the person put it. */
export interface NewAccount {
  readonly name: string
  readonly kind: AccountKind
}
/** What to start a new one from. */
export const proposedAccount = ({ kind, name }: UnknownAccount): NewAccount => ({ name, kind: kind ?? kindNamed(name) ?? "chequing" })

/** Ties what a file calls an account to one that's here, or to a new one, so that this file and the next find it. */
const tieAccount = ({ balance, importKey, to: last }: UnknownAccount, account: AccountId, isNew: NewAccount | undefined, today: Day, fresh: Fresh): HouseholdCommand => makeAccounts({
  accounts: isNew ? [{ ...isNew, id: account, isNew: true, balance, day: Days.earliest(last, today) }] : [],
  links: importKey === undefined ? [] : [{ account, importKey }]
}, today, fresh)

// ── What was dropped ────────────────────────────────────────────────────────────────────────────────────────────────

export interface DroppedFile {
  readonly name: string
  /** Undefined when it couldn't be opened. */
  readonly text: string | undefined
}
/** Files for an account that isn't here, until the person says whose it is. */
export interface Waiting {
  /** Tells apart two that give no name of their own. */
  readonly id: string
  readonly unknown: UnknownAccount
  readonly files: ReadonlyArray<FileToImport>
}
export interface Brought {
  readonly command: HouseholdCommand
  /** A line for each file. */
  readonly says: string
  /** No file did anything: there's nothing to undo. */
  readonly isRefused: boolean
  /** The ones that don't say which way their amounts go. Nothing of them is taken. */
  readonly asks: ReadonlyArray<FileToImport>
  readonly waiting: ReadonlyArray<Waiting>
}

const unopened = new FileRefusal({ reason: "unrecognised", message: "Financy couldn't open this file. It may have moved, or be far larger than a statement." })

/** Files for one account wait together, when the files say it's the same. */
export const waitingWith = (waiting: ReadonlyArray<Waiting>, more: ReadonlyArray<Waiting>): ReadonlyArray<Waiting> => more.reduce((all, w) => {
  const keyed = all.filter((o) => o.unknown.importKey !== undefined && w.unknown.importKey !== undefined)
  const had = keyed.find((o) => o.unknown.accountText === w.unknown.accountText) ?? keyed.find((o) => o.unknown.importKey === w.unknown.importKey)
  if (had && !couldBeSameNumber(had.unknown.accountText, w.unknown.accountText)) {
    // Two cards that end alike: each goes by the whole of its number.
    const whole = (o: Waiting): Waiting => ({ ...o, unknown: { ...o.unknown, importKey: o.unknown.accountText.trim() } })
    return [...all.map((o) => (o === had ? whole(o) : o)), whole(w)]
  }
  if (!had) return [...all, w]
  // A file can be read again while it waits. Banks give different ones the same name, so it's the text that says.
  const again = (f: FileToImport) => w.files.find((n) => n.name === f.name && n.text === f.text)
  const files = had.files.map((f) => again(f) ?? f), more = w.files.filter((f) => !files.includes(f)), [older, newer] = had.unknown.to > w.unknown.to ? [w.unknown, had.unknown] : [had.unknown, w.unknown]
  const both: Waiting = more.length === 0 ? { ...had, files } : {
    id: had.id, unknown: { ...newer, importKey: had.unknown.importKey, balance: newer.balance ?? older.balance, from: Days.earliest(older.from, newer.from), transactions: older.transactions + newer.transactions },
    files: [...files, ...more]
  }
  return all.map((o) => (o === had ? both : o))
}, waiting)

/** Brings in what was dropped, one after another, as one change. */
export const importFiles = (h: Household, files: ReadonlyArray<DroppedFile & Pick<FileToImport, "positiveIs" | "whose">>, today: Day, fresh: Fresh): Brought => {
  interface So extends Omit<Brought, "command" | "says"> {
    readonly h: Household
    readonly commands: ReadonlyArray<HouseholdCommand>
    readonly says: ReadonlyArray<string>
  }
  const refused = (so: So, name: string, why: FileRefusal): So => {
    const command = keepRefusal(name, why, fresh)
    return { ...so, h: Result.getOrElse(after(so.h, command), () => so.h), commands: [...so.commands, command], says: [...so.says, `${name}: ${why.message}`] }
  }
  const { commands, says, ...rest } = files.reduce<So>((so, { name, text, ...said }) => {
    if (text === undefined) return refused(so, name, unopened)
    const one: Result.Result<Dealt, { readonly message: string }> | undefined = isReceiptFile(text) ? Result.map(readReceipt(text), (receipt) => addReceipt(so.h, receipt, name, fresh))
      : isBillFile(text) ? Result.flatMap(readBill(text), (bill) => fileBill(so.h, bill, name, today, fresh)) : undefined
    if (one) {
      return Result.match(one, {
        onFailure: ({ message }) => refused(so, name, new FileRefusal({ reason: "unrecognised", message })),
        onSuccess: ({ command, says }) => ({ ...so, h: Result.getOrElse(after(so.h, command), () => so.h), commands: [...so.commands, command], says: [...so.says, says], isRefused: false })
      })
    }
    const file: FileToImport = { name, text, ...said }
    return Result.match(Result.flatMap(importFile(so.h, file, today, fresh), (i) => Result.map(after(so.h, i.command), (next) => ({ ...i, h: next }))), {
      onFailure: (why) => (why.reason === "whichWayIn" ? { ...so, asks: [...so.asks, file] } : refused(so, name, why)),
      onSuccess: ({ command, h: next, record, says: line, unknown }) => ({
        ...so, h: next, commands: [...so.commands, command], says: [...so.says, line], isRefused: so.isRefused && record.problem !== undefined,
        waiting: waitingWith(so.waiting, unknown.map((u) => ({ id: fresh.id(), unknown: u, files: [file] })))
      })
    })
  }, { h, commands: [], says: [], isRefused: true, asks: [], waiting: [] })
  return { ...rest, command: together(...commands), says: says.join("\n") }
}

/** What becomes of a file nobody handed over. */
export type ByItself =
  | (Imported & { readonly kind: "imported"; readonly household: Household })
  /** It's an account's, and there's nothing new in it. */
  | { readonly kind: "alreadyHere" }
  | { readonly kind: "notOurs" }

/**
 * Brings in a bank's file that nobody handed over, or leaves it. Only one whose rows all go to accounts that are here is taken,
 * with no account made and nothing to ask, and only for something new: rows, or a later balance.
 */
export const importByItself = (h: Household, file: Pick<FileToImport, "name" | "text">, today: Day, fresh: Fresh): ByItself => {
  const matched = accountsMatched(file.text, accountsHere(h))
  if (!matched) return { kind: "notOurs" }
  const taken = Result.getOrUndefined(Result.flatMap(importFile(h, file, today, fresh), (i) => Result.map(after(h, i.command), (household) => ({ ...i, household }))))
  if (!taken) return { kind: "alreadyHere" }
  const { household, record, unknown } = taken, isSame = h.ledger.accounts.length === household.ledger.accounts.length && h.ledger.accounts.every((a, i) => a.id === household.ledger.accounts[i]!.id)
  const isNews = record.added > 0 || h.ledger.accounts.some((a, i) => a.known !== household.ledger.accounts[i]!.known)
  return isSame && isNews && unknown.length === 0 && (record.accountIDs ?? []).every((id) => matched.has(id)) ? { kind: "imported", ...taken } : { kind: "alreadyHere" }
}

/** Brings in the files that waited for an account, now that the person said which it is. Undone together. */
export const importWaiting = (h: Household, { files, unknown }: Waiting, to: AccountId | NewAccount, today: Day, fresh: Fresh): Result.Result<Brought, FileRefusal> => {
  const isHere = typeof to === "string", account = isHere ? to : fresh.id() as AccountId, tie = tieAccount(unknown, account, isHere ? undefined : to, today, fresh)
  return Result.map(after(h, tie), (tied) => {
    const brought = importFiles(tied, files.map((f) => ({ ...f, whose: new Map([...(f.whose ?? []), [unknown.accountText, account]]) })), today, fresh)
    return { ...brought, command: together(tie, brought.command) }
  })
}
