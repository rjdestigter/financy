import { Result } from "effect"
import { change, type Household, type HouseholdCommand } from "../contexts/household/index.ts"
import {
  type AccountHere, type BankFile, FileRefusal, type FileRow, type FileToPlace, type Found, type Here, type ImportRecord, kindNamed, lookUp, newestBalance, ownersAmong, placeFile,
  type PlacedFile, unknownAccounts, type UnknownAccount, unnamedAccount, whatIsHere
} from "../contexts/importing/index.ts"
import { type Account, type AccountKind, findAccount, isDebt, type KnownBalance, register } from "../contexts/ledger/index.ts"
import { type AccountId, type Day, Days, type EntryId, type PartId } from "../shared-kernel/index.ts"
import type { Fresh } from "./dealing.ts"
import { type NewRow, statementEntries } from "./statement-entries.ts"

/*
 * Bringing a bank's file in: which account its rows are for, the ones that aren't here yet, and the balance it gives. All of it
 * is one change with one Undo, or nothing happens.
 */

export type FileToImport = FileToPlace

export interface Imported {
  readonly command: HouseholdCommand
  readonly says: string
  readonly record: ImportRecord
  /** Accounts in the file that none here answers to. Their rows wait until someone says. */
  readonly unknown: ReadonlyArray<UnknownAccount>
}

// ── What's here ─────────────────────────────────────────────────────────────────────────────────────────────────────

const accountsHere = (h: Household): ReadonlyArray<AccountHere> => {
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

const rowsHere = (h: Household): Here => whatIsHere(register(h.ledger).map((r) => ({ account: r.account, day: r.day, amount: r.amount, fingerprint: r.posting.bank?.fingerprint })))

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
const isSpendingMoney = (kind: AccountKind): boolean => kind === "chequing" || kind === "savings" || kind === "cash"

// ── Its rows ────────────────────────────────────────────────────────────────────────────────────────────────────────

const oldestFirst = (a: FileRow, b: FileRow): number => a.day - b.day || b.index - a.index

/** The day an account's balance is known for. A mortgage's can be known for a later day than its account's. */
const knownDay = (h: Household, { id, known }: Account): Day =>
  h.mortgage?.accountID === id ? Days.latest(known.day, h.mortgage.balanceKnown ?? h.mortgage.balanceDate) : known.day

/**
 * The balance a file gives an account, when it's news: as of the day the account's is known for or later. Strictly later when the
 * file has nothing else that's new for it. An account that was added without one takes the first it's given.
 */
const newBalance = (h: Household, account: Account, rows: ReadonlyArray<FileRow>, hasNews: boolean, today: Day): Pick<KnownBalance, "amount" | "day"> | undefined => {
  const given = newestBalance(rows, today), since = knownDay(h, account)
  if (!given) return undefined
  const isWaiting = account.waitingForBalance === true && account.known.setAt === undefined
  return isWaiting || given.day > since || (hasNews && !given.isAlone && given.day === since) ? { amount: given.amount, day: given.day } : undefined
}

const names = new Intl.ListFormat("en", { type: "conjunction", style: "long" })
const count = (n: number, one: string, more = `${one}s`): string => `${n} ${n === 1 ? one : more}`

const saying = (file: string, format: BankFile["format"], { accountNames, added, duplicates, matched, needsReview }: ImportRecord, made: ReadonlyArray<string>, unknown: ReadonlyArray<string>): string => {
  const into = accountNames.filter((n) => !made.includes(n))
  const parts = [
    `${added} added${into.length > 0 ? ` to ${names.format(into)}` : ""}${made.length > 0 ? `${into.length > 0 ? " and" : " to"} the new ${made.length === 1 ? "account" : "accounts"} ${names.format(made)}` : ""}`,
    ...(duplicates > 0 ? [`${duplicates} already here`] : []), ...(matched > 0 ? [`${matched} matched ${matched === 1 ? "a scheduled item" : "scheduled items"}`] : []),
    ...(needsReview > 0 ? [`${count(needsReview, "needs", "need")} a category`] : [])
  ]
  return `${file} (${format}): ${parts.join(", ")}.${unknown.length > 0 ? ` No account for: ${unknown.join(", ")}.` : ""}`
}

const noAccount = "No account matched. Say below which account it's for."
/** What a file calls an account, for the person. */
export const calledInFile = ({ accountText }: Pick<UnknownAccount, "accountText">): string => (accountText === "" || accountText === unnamedAccount ? "an account it doesn't name" : accountText)

const withRows = (h: Household, { format, rows }: PlacedFile, file: FileToImport, made: ReadonlyArray<string>, today: Day, fresh: Fresh): Imported => {
  const accounts = accountsHere(h), owners = ownersAmong(accounts)(rows)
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
  const { needCategory, matched, replaced, ...entries } = statementEntries(h, added, fresh)
  const sides = (some: typeof entries.added): number => some.reduce((n, e) => n + e.postings.filter((p) => p.to === "account").length, 0)
  const recorded: HouseholdCommand = {
    domain: "ledger",
    command: { kind: "recordStatement", ...entries, adjustments: Array.from({ length: sides(entries.added) + 2 * sides(entries.revised) + 2 * (entries.removed.length + entries.revised.length) }, () => fresh.id() as EntryId) }
  }

  const news = new Set(listed.flatMap((r, i) => (isNew(found[i]!) || (found[i] as { isRead: boolean }).isRead ? [r.account.id] : [])))
  const balances = [...Map.groupBy(own, (r) => r.account)].flatMap(([account, mine]) => {
    const known = newBalance(h, account, mine.map((r) => r.row), news.has(account.id), today)
    return known ? [{ account, known }] : []
  })
  const touched = new Set([...news, ...balances.map((b) => b.account.id)]), into = h.ledger.accounts.filter((a) => touched.has(a.id)), days = added.map((r) => r.row.day)
  const unknown = unknownAccounts(rows, accounts, today)
  const record: ImportRecord = {
    id: fresh.id() as PartId, date: fresh.now, fileName: file.name, accountNames: into.map((a) => a.name), accountIDs: into.map((a) => a.id),
    added: added.length, duplicates: listed.length - added.length, matched, needsReview: needCategory,
    ...(days.length > 0 ? { firstDay: days.reduce(Days.earliest), lastDay: days.reduce(Days.latest) } : {}),
    ...(replaced > 0 ? { replacedManual: replaced } : {}),
    ...(listed.length === 0 && unknown.length > 0 && into.length === 0 ? { problem: noAccount } : {})
  }
  return {
    command: together(
      recorded,
      ...balances.map(({ account, known }): HouseholdCommand => (
        { domain: "ledger", command: { kind: "setKnownBalance", account: account.id, known: { ...known, setAt: fresh.now }, adjustment: fresh.id() as EntryId, today } })),
      { domain: "importing", command: { kind: "keepRecord", record } }
    ),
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
export const couldBe = (h: Household, { kind }: UnknownAccount): ReadonlyArray<Account> =>
  h.ledger.accounts.filter((a) => a.kind !== "asset" && a.kind !== "cash" && (kind === undefined || a.kind === kind || isDebt(a) === (kind === "creditCard" || kind === "loan" || kind === "mortgage")))

/** Ties what a file calls an account to one that's here, or to a new one, so that this file and the next find it. */
export const tieAccount = (unknown: UnknownAccount, to: AccountId | "new", today: Day, { id, now }: Fresh): HouseholdCommand => {
  const account = to === "new" ? id() as AccountId : to, kind = unknown.kind ?? kindNamed(unknown.name) ?? "chequing"
  return to === "new"
    ? makeAccounts({
      accounts: [{ id: account, isNew: true, name: unknown.name, kind, balance: unknown.balance, day: Days.earliest(unknown.to, today) }],
      links: unknown.importKey === undefined ? [] : [{ account, importKey: unknown.importKey }]
    }, today, { id, now })
    : together(...(unknown.importKey === undefined ? [] : [{ domain: "importing", command: { kind: "link", link: { account, importKey: unknown.importKey } } } as const]))
}
