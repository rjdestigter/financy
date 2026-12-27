import { Result } from "effect"
import { type AccountId, type Cents, Days, Money } from "../../shared-kernel/index.ts"
import { amountIn, cell, dayIn, figure, isWrittenAsDay, plainAmount, type Row, sheetIn } from "./cells.ts"
import { type CsvGuess, guessLayout } from "./csv-guess.ts"
import { type CsvLayout, numbered, readByLayout, runOf, type Unnumbered } from "./csv-layout.ts"
import { cutOff, empty, type FileRow, illegible, misdated, oneSpaced, type Read, runningOn, severalAccounts, unrecognised } from "./file-row.ts"
import { isOfx, ofxFormat, readOfx } from "./ofx.ts"

/* A bank's file, whichever kind it is: the first reader that knows it takes it. */

export interface BankFile {
  /** As it's called to the person. */
  readonly format: "Bank CSV" | "Bank CSV without headings" | "CSV" | "OFX" | "QFX"
  readonly rows: ReadonlyArray<FileRow>
  /** How a CSV is laid out, when that was worked out from the file itself. */
  readonly guess?: CsvGuess
}

/** What a file with no names calls its account when it has none. Two accounts' files both get it, so it's no import key. */
export const unnamedAccount = "Bank download"

// ── The ready-made ones ─────────────────────────────────────────────────────────────────────────────────────────────

const needed = ["fullaccount", "date", "description", "debitamount", "creditamount"] as const

/** "FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance" */
const readFullAccount = (all: ReadonlyArray<Row>): Read<ReadonlyArray<FileRow>> => Result.gen(function*() {
  const names = all[0]!.map((c) => c.toLowerCase()), [account, date, description, debit, credit] = needed.map((n) => names.indexOf(n)) as [number, number, number, number, number]
  const last = Math.max(account, date, description, debit, credit), balance = names.indexOf("balance"), rows: Array<Unnumbered> = []
  if ([account, date, description, debit, credit].includes(-1)) return yield* unrecognised()
  for (const [index, row] of all.slice(1).entries()) {
    const written = cell(row, date).split(" ")[0]!, day = dayIn(written), out = plainAmount(cell(row, debit)), into = plainAmount(cell(row, credit))
    if (row.length <= last) {
      // One that was cut off is still a transaction. Anything else that's short is a remark.
      if (isWrittenAsDay(cell(row, date))) return yield* cutOff(`Row ${index + 2}`)
      continue
    }
    // Its names once more, as in two files put together, or a remark.
    if (row.every((c, i) => c.toLowerCase() === names[i]) || (day === undefined && cell(row, debit) === "" && cell(row, credit) === "")) continue
    if (day === undefined) return yield* misdated(`Row ${index + 2}`, written)
    // Left out, it would be money gone without a word.
    const garbled = [debit, credit, ...(balance < 0 ? [] : [balance])].map((c) => cell(row, c)).find((w) => w !== "" && plainAmount(w) === undefined)
    if (garbled !== undefined) return yield* illegible(`Row ${index + 2}`, garbled)
    const after = balance < 0 ? undefined : plainAmount(cell(row, balance))
    rows.push({
      accountText: cell(row, account), day, description: oneSpaced(cell(row, description)), amount: Money.subtract(into ?? Money.zero, out ?? Money.zero),
      ...(after === undefined ? {} : { balance: after })
    })
  }
  return numbered(rows)
})

/** No row of a file with account names stops short of its amounts. Such a row is passed over, which is only right with someone looking. */
export const isEveryRowWhole = (text: string): boolean => {
  const [heads = [], ...rows] = sheetIn(text, ",").rows, names = heads.map((c) => c.toLowerCase()), last = Math.max(...needed.map((n) => names.indexOf(n)))
  return !names.includes("fullaccount") || rows.every((r) => r.length > last || r.every((c) => c.trim() === ""))
}

/** Nothing for an empty cell. Undefined for anything but an amount that isn't below zero. */
const oneWay = (written: string): Cents | undefined => {
  const cents = written === "" ? Money.zero : plainAmount(written)
  return cents !== undefined && cents >= 0 ? cents : undefined
}
/**
 * 2026-12-04,COFFEE SHOP,12.00,,4000********1234 is money out, then money in, then the account if any. Every row has to be
 * like that: a file laid out another way is left to the guess, which reads it right.
 */
const readWithoutNames = (all: ReadonlyArray<Row>): ReadonlyArray<FileRow> | undefined => {
  const rows = all.map((r, index): FileRow | undefined => {
    const day = Days.fromIso(cell(r, 0)), out = oneWay(cell(r, 2)), into = oneWay(cell(r, 3)), account = cell(r, 4)
    const isLike = (r.length === 4 || r.length === 5) && figure(cell(r, 1)) === undefined && (figure(account)?.decimals ?? 0) === 0
    return !isLike || day === undefined || dayIn(cell(r, 0)) !== day || out === undefined || into === undefined || (out !== 0 && into !== 0) ? undefined
      : { accountText: account || unnamedAccount, day, description: oneSpaced(cell(r, 1)), amount: Money.subtract(into, out), index }
  })
  const read = rows.filter((r) => r !== undefined)
  if (read.length < rows.length) return undefined
  // Whole numbers that run with the amounts are a balance, not an account.
  const fifths = all.map((r) => amountIn(cell(r, 4)))
  return fifths.every((c) => c !== undefined) && runOf(read.map((r) => r.amount), fifths) ? undefined : read
}

// ── The kept layouts ────────────────────────────────────────────────────────────────────────────────────────────────

/** An account's layout, kept from an earlier file. */
export interface KeptLayout {
  readonly account: AccountId
  readonly name: string
  readonly layout: CsvLayout
}

/**
 * The rows, by a layout an account keeps. One that reads the account from the file comes first, as what the file says of whose
 * rows they are counts for more. Not for another account's rows alone, whose file may count its amounts the other way.
 */
const readByKept = (text: string, kept: ReadonlyArray<KeptLayout>, ownersOf: OwnersOf): Read<ReadonlyArray<FileRow> | undefined> => Result.gen(function*() {
  const fits: Array<KeptLayout & { readonly rows: ReadonlyArray<FileRow> }> = []
  for (const k of kept) {
    const rows = yield* readByLayout(k.layout, text)
    if (rows) fits.push({ ...k, rows })
  }
  const named = fits.find(({ account, layout, rows }) => {
    if (layout.account === undefined) return false
    const reached = [...ownersOf(rows).values()]
    // For accounts that are all new it says where things are, but not which way one column of amounts or a balance goes: a card's can be the other way.
    return reached.length === 0 ? layout.amount === undefined && layout.balance === undefined : reached.includes(account)
  })
  if (named) return named.rows
  const [one, ...more] = fits.filter((f) => f.layout.account === undefined)
  if (one && more.length > 0) return yield* severalAccounts([one, ...more].map((f) => f.name))
  return one?.rows.map((r) => ({ ...r, account: one.account }))
})

/** The accounts here that a file's names for them are, for those that can be told. */
export type OwnersOf = (rows: ReadonlyArray<FileRow>) => ReadonlyMap<string, AccountId>

/** Reads a file by what's known already. Its rows are all of it: one that can't be read in full is refused. */
export const readKnown = (text: string, kept: ReadonlyArray<KeptLayout>, ownersOf: OwnersOf): Read<BankFile> => Result.gen(function*() {
  if (isOfx(text)) return { format: ofxFormat(text), rows: yield* readOfx(text) }
  const { rows: all, runsOn } = sheetIn(text, ","), whole = <T>(rows: T): Read<T> => (runsOn === undefined ? Result.succeed(rows) : runningOn(`row ${runsOn}`)), names = (all[0] ?? []).map((c) => c.toLowerCase())
  if (all.length === 0) return yield* empty()
  if (names.includes("fullaccount") && names.includes("debitamount")) {
    yield* whole(all)
    return { format: "Bank CSV" as const, rows: yield* readFullAccount(all) }
  }
  const byKept = yield* readByKept(text, kept, ownersOf)
  if (byKept) return { format: "CSV" as const, rows: byKept }
  const rows = readWithoutNames(all)
  return rows ? { format: "Bank CSV without headings" as const, rows: yield* whole(rows) } : yield* unrecognised()
})

/** The same, and when it's a CSV nothing knows, by working out how it's laid out. Its doubts are for the person to settle. */
export const readBankFile = (text: string, kept: ReadonlyArray<KeptLayout>, ownersOf: OwnersOf): Read<BankFile> => {
  const known = readKnown(text, kept, ownersOf)
  if (Result.isSuccess(known) || known.failure.reason !== "unrecognised") return known
  const guess = guessLayout(text)
  return guess === undefined ? known
    : Result.flatMap(readByLayout(guess.layout, text), (rows) => (rows ? Result.succeed<BankFile>({ format: "CSV", rows, guess }) : known))
}
