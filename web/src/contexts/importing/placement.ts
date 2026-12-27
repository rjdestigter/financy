import { Result } from "effect"
import { type AccountId, type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { type AccountKind, debtKinds } from "../ledger/index.ts"
import { type Found, type Here, lookUp } from "./already-here.ts"
import { type BankFile, isEveryRowWhole, type KeptLayout, readBankFile, readKnown, unnamedAccount } from "./bank-file.ts"
import { type CsvGuess, guessLayout, readingPositiveAs } from "./csv-guess.ts"
import { type CsvLayout, readByLayout } from "./csv-layout.ts"
import { empty, FileRefusal, type FileRow, type Read, severalAccounts, unsure, whichWayIn } from "./file-row.ts"
import { type GivenBalance, type KeyedAccount, kindNamed, ownersAmong, type UnknownAccount, unknownAccounts } from "./whose.ts"

/*
 * Where a file's rows go. One that names its account is left to the import keys. One that doesn't can be more of an account
 * that's here or another account at the same bank, and nothing in it says which, so it's compared with those it could be.
 */

/** What an account here has, for a file to be compared with. */
export interface AccountHere extends KeyedAccount {
  readonly name: string
  /** The balance it's known to have had last, and the day. */
  readonly known: { readonly amount: Cents; readonly day: Day }
  readonly layout?: CsvLayout
  /** Nothing is recorded in it. */
  readonly isUnused: boolean
  /** The first and last day that came from a statement. */
  readonly imported?: { readonly first: Day; readonly last: Day }
  /** A file with no names and no account in it has come into it. */
  readonly takesUnnamed: boolean
}

/** An account made for a file, or an unused one that it's for. */
export interface AccountForFile {
  readonly id: AccountId
  readonly isNew: boolean
  readonly name: string
  readonly kind: AccountKind
  /** What the file says it has. */
  readonly balance: GivenBalance | undefined
  /** With no balance in the file it begins at nothing, as of this day. */
  readonly day: Day
}

/** What an account's files are known by from now on. */
export interface NewLink {
  readonly account: AccountId
  readonly importKey?: string
  readonly csv?: CsvLayout
}

export interface PlacedFile {
  readonly format: BankFile["format"]
  /** Each with its account, where the file doesn't name it. */
  readonly rows: ReadonlyArray<FileRow>
  readonly accounts: ReadonlyArray<AccountForFile>
  readonly links: ReadonlyArray<NewLink>
}

export interface FileToPlace {
  readonly name: string
  readonly text: string
  /** The person's answer, for a file that doesn't say which way its amounts go. */
  readonly positiveIs?: "moneyIn" | "moneyOut" | undefined
}

interface Among {
  readonly accounts: ReadonlyArray<AccountHere>
  readonly here: Here
  readonly today: Day
  readonly newId: () => AccountId
}

const given = (rows: ReadonlyArray<FileRow>, account: AccountId, called?: string): ReadonlyArray<FileRow> =>
  rows.map((r) => (called === undefined || (r.account === undefined && r.accountText === called) ? { ...r, account } : r))

// ── More of an account that's here ──────────────────────────────────────────────────────────────────────────────────

const alreadyIn = (rows: ReadonlyArray<FileRow>, account: AccountId, here: Here): number =>
  lookUp(rows.map((row) => ({ row, account })), here).filter((f: Found) => f.isHere).length

const oldestFirst = (a: FileRow, b: FileRow): number => a.day - b.day || b.index - a.index

/** The rows come after everything that was imported into it, or before it all. */
const sharesNoDays = (rows: ReadonlyArray<FileRow>, { imported }: AccountHere): boolean => {
  const inOrder = rows.toSorted(oldestFirst), oldest = inOrder[0], newest = inOrder.at(-1)
  return imported !== undefined && oldest !== undefined && newest !== undefined && (oldest.day > imported.last || newest.day < imported.first)
}

/** How long after an account's last row a file can begin and still have to carry on from its balance, in days. */
const carriesOnWithin = 7

/**
 * How much says that these rows are more of an account. One that has some of them already, or whose balance they carry on
 * from. With neither, a file for the same days is another account's: that's 0. `isAlone`: it can be no other.
 */
const likeness = (rows: ReadonlyArray<FileRow>, account: AccountHere, here: Here, isAlone: boolean): number => {
  const already = alreadyIn(rows, account.id, here), oldest = rows.toSorted(oldestFirst)[0], last = account.imported?.last
  if (already > 0) return 2 + already
  if (last === undefined || oldest === undefined) return 0
  if (oldest.day >= last && oldest.balance !== undefined) {
    if (Money.subtract(oldest.balance, oldest.amount) === account.known.amount) return 2
    // Later than that, some of it can be what wasn't downloaded in between.
    if (account.known.day <= oldest.day && oldest.day - last <= carriesOnWithin) return 0
  }
  return isAlone && sharesNoDays(rows, account) ? 1 : 0
}

/** A file with neither names nor an account in it is of the account that has most of it, else of the only one such files came into. */
const accountForUnnamed = (rows: ReadonlyArray<FileRow>, { accounts, here }: Among): Read<AccountHere | undefined> => {
  const keyed = ownersAmong(accounts)(rows).get(unnamedAccount)
  const having = accounts.map((account) => ({ account, count: alreadyIn(rows, account.id, here) })).filter((a) => a.count > 0)
  if (having.length > 0) {
    if (having.some((a) => a.account.id === keyed)) return Result.succeed(undefined)
    const most = Math.max(...having.map((a) => a.count)), [one, ...more] = having.filter((a) => a.count === most)
    return more.length > 0 ? severalAccounts(having.filter((a) => a.count === most).map((a) => a.account.name)) : Result.succeed(one!.account)
  }
  const open = keyed === undefined ? accounts.filter((a) => a.takesUnnamed && sharesNoDays(rows, a)) : []
  return open.length > 1 ? severalAccounts(open.map((a) => a.name)) : Result.succeed(open[0])
}

// ── Reading it as whose it is ───────────────────────────────────────────────────────────────────────────────────────

interface ReadAs {
  readonly format: BankFile["format"]
  readonly rows: ReadonlyArray<FileRow>
  readonly guess?: CsvGuess | undefined
}

/** An account whose layout reads the file, with its rows as that account's. */
interface Fit {
  readonly account: AccountHere
  readonly rows: ReadonlyArray<FileRow>
}
const fitting = (text: string, accounts: ReadonlyArray<AccountHere>): Read<ReadonlyArray<Fit>> => Result.gen(function*() {
  const fits: Array<Fit> = []
  for (const account of accounts) {
    const rows = account.layout && account.layout.account === undefined ? yield* readByLayout(account.layout, text) : undefined
    if (rows?.length) fits.push({ account, rows: given(rows, account.id) })
  }
  return fits
})
const keptLayouts = (accounts: ReadonlyArray<AccountHere>): ReadonlyArray<KeptLayout> =>
  accounts.flatMap(({ id, layout, name }): ReadonlyArray<KeptLayout> => (layout ? [{ account: id, name, layout }] : []))

const readForWhom = (text: string, { accounts, here }: Pick<Among, "accounts" | "here">): Read<ReadAs> => Result.gen(function*() {
  const fits = yield* fitting(text, accounts), read = readBankFile(text, keptLayouts(accounts), ownersAmong(accounts))
  if (Result.isFailure(read) && (read.failure.reason !== "severalAccounts" || fits.length === 0)) return yield* Result.fail(read.failure)
  const known = Result.getOrUndefined(read)
  if (known && (known.guess !== undefined || !fits.some((f) => f.account.id === known.rows[0]?.account))) return known
  // It's laid out like what these keep.
  const likely = fits.map((f) => ({ ...f, like: likeness(f.rows, f.account, here, fits.length === 1) }))
  const best = likely.reduce((so, f) => (f.like > so.like ? f : so))
  // It could be either, or another account at the same bank, and there's no way to say.
  if (likely.length > 1 && (best.like === 0 || likely.filter((f) => f.like === best.like).length > 1)) return yield* severalAccounts(likely.map((f) => f.account.name))
  if (best.like > 0) return { format: "CSV" as const, rows: best.rows }
  // An account of its own is read by its own layout: a card's can look like a chequing account's, with its amounts the other way.
  const guess = guessLayout(text), own = guess && (yield* readByLayout(guess.layout, text))
  return own?.length ? { format: "CSV" as const, rows: own, guess } : yield* unsure(new Set(["columns"]))
})

/** The one account here that all the rows go to. */
const onlyAccount = (rows: ReadonlyArray<FileRow>, accounts: ReadonlyArray<AccountHere>): AccountHere | undefined => {
  const owners = ownersAmong(accounts)(rows), ids = [...new Set(rows.map((r) => r.account ?? owners.get(r.accountText)))]
  return ids.length === 1 ? accounts.find((a) => a.id === ids[0]) : undefined
}

const isSaverAmong = (rows: ReadonlyArray<FileRow>, accounts: ReadonlyArray<AccountHere>): boolean => {
  const into = onlyAccount(rows, accounts)
  return into !== undefined && !debtKinds.has(into.kind)
}

/**
 * Settles which way the amounts of a file go when that's all that's in doubt. An account's balance rises with money in, unless
 * it's a debt, which a file can write either way. Otherwise the person says. It's never guessed.
 */
const settleSign = (read: ReadAs, text: string, isSaver: boolean, answer: FileToPlace["positiveIs"]): Read<ReadAs> => Result.gen(function*() {
  const { guess } = read
  if (!guess || guess.doubts.size === 0) return read
  if (guess.doubts.size > 1 || !guess.doubts.has("sign") || guess.layout.amount === undefined) return yield* unsure(guess.doubts)
  const byBalance = isSaver && guess.isBalanceOpposite !== undefined ? (guess.isBalanceOpposite ? "moneyOut" as const : "moneyIn" as const) : undefined
  const positiveIs = byBalance ?? answer
  if (positiveIs === undefined) return yield* whichWayIn()
  // A balance that fits both ways runs with the money, once it's said which way that goes.
  const against = guess.isBalanceOpposite ?? (isSaver ? positiveIs === "moneyOut" : undefined)
  const layout = readingPositiveAs(positiveIs, { layout: guess.layout, ...(against === undefined ? {} : { isBalanceOpposite: against }) }), again = yield* readByLayout(layout, text)
  return again ? { ...read, rows: again, guess: { layout, doubts: new Set() } } : yield* unsure(new Set(["columns"]))
})

// ── Accounts for the ones that aren't here ──────────────────────────────────────────────────────────────────────────

interface Placing {
  readonly accounts: ReadonlyArray<AccountHere>
  readonly rows: ReadonlyArray<FileRow>
  readonly made: ReadonlyArray<AccountForFile>
  readonly links: ReadonlyArray<NewLink>
}

/** The one unused account of its kind that no file is known for, such as the Chequing a new household begins with, or a new one. */
const accountFor = (so: Placing, unknown: UnknownAccount, kind: AccountKind, name: string, { newId, today }: Among, csv?: CsvLayout): Placing => {
  const taken = new Set([...so.rows.map((r) => r.account), ...so.made.map((m) => m.id)])
  const unused = so.accounts.filter((a) => a.kind === kind && a.isUnused && !a.importKey && !taken.has(a.id))
  const there = unused.length === 1 ? unused[0] : undefined, id = there?.id ?? newId(), { balance, importKey } = unknown
  const day = Days.earliest(unknown.to, today), key = importKey === undefined ? {} : { importKey }
  const account: AccountHere = {
    ...(there ?? { id, name, kind, isUnused: true, takesUnnamed: false }), ...key, known: balance ?? there?.known ?? { amount: Money.zero, day }, ...(csv ? { layout: csv } : {})
  }
  return {
    accounts: there ? so.accounts.map((a) => (a === there ? account : a)) : [...so.accounts, account],
    // Rows that name their account find it by its key, as they will the next time.
    rows: importKey === undefined ? given(so.rows, id, unknown.accountText) : so.rows,
    made: [...so.made, { id, isNew: !there, name: account.name, kind, balance, day }],
    links: Object.keys(key).length > 0 || csv ? [...so.links, { account: id, ...key, ...(csv ? { csv } : {}) }] : so.links
  }
}

const isNameless = (r: FileRow, called: string): boolean => r.account === undefined && r.accountText === called

/** For a household where no file is known for any account yet: one for each that the file names. Any other ties a new one by hand. */
const firstAccounts = (rows: ReadonlyArray<FileRow>, among: Among): Read<Placing> => Result.gen(function*() {
  const { accounts, today } = among
  const unnamed = rows.filter((r) => isNameless(r, unnamedAccount)), more = unnamed.length > 0 ? yield* accountForUnnamed(unnamed, among) : undefined
  const so: Placing = { accounts, rows: more ? given(rows, more.id, unnamedAccount) : rows, made: [], links: [] }
  return accounts.some((a) => a.importKey) ? so : unknownAccounts(so.rows, accounts, today)
    .filter((u) => u.importKey !== undefined || u.accountText === unnamedAccount)
    .reduce((so, u) => accountFor(so, u, u.kind ?? "chequing", u.name, among), so)
})

const kindNames: { readonly [K in AccountKind]?: string } = { savings: "Savings", creditCard: "Credit card", mortgage: "Mortgage", loan: "Loan", chequing: "Chequing" }

/** Keeps the layout that was worked out, so that the next file is read without guessing. */
const keepLayout = (so: Placing, layout: CsvLayout, fileName: string, among: Among): Placing => {
  const [unknown] = unknownAccounts(so.rows.filter((r) => isNameless(r, "")), so.accounts, among.today)
  // The file doesn't say what kind of account it is. Its name can: "savings.csv".
  const kind = unknown?.kind ?? kindNamed(fileName.replace(/\.[^.]*$/, "").replace(/[_\d]+/g, " "))
  const placed = unknown ? accountFor(so, unknown, kind ?? "chequing", kind ? kindNames[kind] ?? unknown.name : unknown.name, among, layout) : so
  const owners = ownersAmong(placed.accounts)(placed.rows)
  const reached = placed.rows.flatMap((r) => r.account ?? owners.get(r.accountText) ?? []), first = reached[0], all = new Set(reached)
  return first === undefined || placed.accounts.some((a) => all.has(a.id) && a.layout) ? placed
    : { ...placed, links: [...placed.links, { account: first, csv: layout }] }
}

/** Reads a file and says where each of its rows goes, or why nothing of it is taken. */
export const placeFile = (file: FileToPlace, among: Among): Read<PlacedFile> => Result.gen(function*() {
  const unsettled = yield* readForWhom(file.text, among), read = yield* settleSign(unsettled, file.text, isSaverAmong(unsettled.rows, among.accounts), file.positiveIs)
  if (read.rows.length === 0) return yield* empty()
  const first = yield* firstAccounts(read.rows, among)
  const { links, made, rows } = read.guess ? keepLayout(first, read.guess.layout, file.name, among) : first
  return { format: read.format, rows, accounts: made, links }
})

/**
 * The accounts a file's rows all go to, when each goes to one that's here by the number it gives or the layout an account
 * keeps. Undefined for any other, and for one that has to be placed by what it's like or asked about.
 */
export const accountsMatched = (text: string, accounts: ReadonlyArray<AccountHere>): ReadonlySet<AccountId> | undefined => {
  const { rows } = Result.getOrElse(readKnown(text, keptLayouts(accounts), ownersAmong(accounts)), () => ({ rows: [] }))
  if (rows.length === 0 || !isEveryRowWhole(text)) return undefined
  const owners = ownersAmong(accounts)(rows), of = rows.map((r) => r.account ?? (r.accountText === unnamedAccount ? undefined : owners.get(r.accountText)))
  return of.every((id) => id !== undefined) ? new Set(of) : undefined
}

// ── While a household is being set up ───────────────────────────────────────────────────────────────────────────────

export interface FileToSetUp extends FileToPlace {
  /** The person's answer, for a file that could be more of an account: whether it's one of its own. */
  readonly isApart?: boolean | undefined
}
/** An account that a file which names none could be more of, and whether it's taken as one of its own. */
export interface Alike {
  readonly account: AccountId
  readonly isApart: boolean
}
export interface ReadToSetUp {
  readonly format: BankFile["format"]
  readonly rows: ReadonlyArray<FileRow>
  /** Worked out from the file, to keep with an account made from it. */
  readonly layout?: CsvLayout | undefined
}
export interface PlacedToSetUp {
  /** Also there when the file isn't read, as it can still be added to that one. */
  readonly alike: Alike | undefined
  readonly read: Read<ReadToSetUp>
}

const isUnnamed = ({ format, rows }: BankFile): boolean => format === "Bank CSV without headings" && rows.every((r) => r.account === undefined && r.accountText === unnamedAccount)

const readOwn = (text: string, format: BankFile["format"]): Read<ReadAs> => Result.gen(function*() {
  const guess = guessLayout(text), rows = guess && (yield* readByLayout(guess.layout, text))
  return rows?.length ? { format, rows, guess } : yield* unsure(new Set(["columns"]))
})

/**
 * Whose a file is while the accounts are still being made. Nothing here is final, so what can't be told is taken one way, and
 * the person is shown it and can have it the other. `isSaver`: the account of these rows is known not to be a debt.
 */
export const placeToSetUp = ({ isApart: said, positiveIs, text }: FileToSetUp, { accounts, here }: Pick<Among, "accounts" | "here">, isSaver: (rows: ReadonlyArray<FileRow>) => boolean): PlacedToSetUp => {
  const refused = (why: FileRefusal): PlacedToSetUp => ({ alike: undefined, read: Result.fail(why) })
  const settled = (read: ReadAs, alike?: Alike): PlacedToSetUp => ({
    alike, read: read.rows.length === 0 ? empty() : Result.map(settleSign(read, text, isSaver(read.rows), positiveIs), ({ format, guess, rows }) => ({ format, rows, layout: guess?.layout }))
  })
  // Which way its amounts go, once the person has said, holds wherever it's put.
  const asSaid = (a: AccountHere): AccountHere => positiveIs === undefined || a.layout?.amount === undefined ? a : { ...a, layout: readingPositiveAs(positiveIs, { layout: a.layout }) }
  const laidOut = fitting(text, accounts.map(asSaid)), read = readBankFile(text, keptLayouts(accounts), ownersAmong(accounts))
  if (Result.isFailure(laidOut)) return refused(laidOut.failure)
  if (Result.isFailure(read) && (read.failure.reason !== "severalAccounts" || laidOut.success.length === 0)) return refused(read.failure)
  const known = Result.getOrUndefined(read), bare = known && isUnnamed(known) ? known : undefined
  const fits = bare ? accounts.filter((a) => a.takesUnnamed).map((account): Fit => ({ account, rows: given(bare.rows, account.id) })) : laidOut.success
  // A file that names its account isn't compared with one whose layout happens to read it too.
  const isKept = !known || bare !== undefined || (known.guess === undefined && fits.some((f) => f.account.id === known.rows[0]?.account))
  const scored = isKept && known?.rows.length !== 0 ? fits.map((f) => ({ ...f, like: likeness(f.rows, f.account, here, fits.length === 1) })) : []
  const [first] = scored
  if (!first) return known ? settled(known) : refused(new FileRefusal({ reason: "unrecognised", message: "" }))
  const best = scored.reduce((so, f) => (f.like > so.like ? f : so), first), alike: Alike = { account: best.account.id, isApart: said ?? best.like === 0 }
  if (!alike.isApart) return { alike, read: Result.succeed({ format: known?.format ?? "CSV", rows: best.rows }) }
  if (bare) return settled(bare, alike)
  // An account of its own is read by its own layout or not at all.
  return Result.match(readOwn(text, "CSV"), { onFailure: (why): PlacedToSetUp => ({ alike, read: Result.fail(why) }), onSuccess: (own) => settled(own, alike) })
}
