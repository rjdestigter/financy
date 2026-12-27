import { Result } from "effect"
import type { Province } from "../../contexts/calendar/index.ts"
import { change, type Household, type HouseholdCommand, newHousehold } from "../../contexts/household/index.ts"
import { type Alike, couldBeSameNumber, type FileRefusal, type FileRow, ownersAmong, placeToSetUp, unknownAccounts, type UnknownAccount } from "../../contexts/importing/index.ts"
import { type Account, type AccountKind, debtKinds, findAccount, type KnownBalance, register } from "../../contexts/ledger/index.ts"
import { type AccountId, type Cents, type Day, Days, type EntryId, Money } from "../../shared-kernel/index.ts"
import type { Fresh } from "../dealing.ts"
import { accountsHere, isSpendingMoney, rowsHere, withRows } from "../import-file.ts"
import { type CardPayment, habitOf, likelyPayment } from "./card-payment.ts"
import { everydayAccount } from "./first-forecast.ts"

/*
 * Setting a household up, as far as it's got: the statements dropped in, and what the person said about the accounts they
 * make. Nothing else is kept. The household is worked out again from the start after each change, so a file can be taken out
 * or an account renamed at any time, and everything after follows.
 */

export interface DroppedStatement {
  readonly id: string
  readonly name: string
  /** Undefined when it isn't text: a PDF, a picture. */
  readonly text: string | undefined
  /** The person's answers, for a file that asks. */
  readonly isApart?: boolean
  readonly positiveIs?: "moneyIn" | "moneyOut"
}

/** What the person said about an account. */
export interface AccountSaid {
  readonly name?: string
  readonly kind?: AccountKind
  /** What's in it today, or what's owed, never signed. For an account whose files give no balance. */
  readonly balance?: Cents | undefined
  readonly payment?: CardPayment
  readonly paidFrom?: AccountId
}

export interface AccountByHand {
  readonly id: AccountId
  readonly name: string
  readonly kind: AccountKind
  /** What's in it, or what's owed, never signed. */
  readonly amount: Cents
}

export interface SetupDraft {
  readonly province: Province
  readonly drops: ReadonlyArray<DroppedStatement>
  readonly byHand: ReadonlyArray<AccountByHand>
  /** By an account's `key`. */
  readonly said: ReadonlyMap<string, AccountSaid>
  /** The `key` an account goes by still, by the one its files give it now that the file it came from is out. */
  readonly keys: ReadonlyMap<string, string>
}
export const emptyDraft = (province: Province): SetupDraft => ({ province, drops: [], byHand: [], said: new Map(), keys: new Map() })

/** An account the setup made. */
export interface MadeAccount {
  readonly id: AccountId
  /** What it's remembered by: the name its statements give it, whichever file it's read from, else the file that made it. */
  readonly key: string
  readonly name: string
  readonly kind: AccountKind
  /** Undefined until someone or something says. */
  readonly balance: Cents | undefined
  /** The file said what kind it is, or the person did. Else it's a guess. */
  readonly isKindKnown: boolean
  /** One of its files gave a balance, which can't be typed over. */
  readonly hasBalance: boolean
  readonly transactions: number
  readonly from: Day | undefined
  readonly to: Day | undefined
  /** None for one added by hand. */
  readonly files: ReadonlyArray<string>
  /** For a card, as the person said or as is likely. */
  readonly payment?: CardPayment
  readonly paidFrom?: AccountId | undefined
}

/** What became of a dropped file. */
export interface ReadFile {
  readonly id: string
  readonly name: string
  readonly problem: string | undefined
  readonly asksWhichWayIn: boolean
  readonly added: number
  readonly duplicates: number
  readonly accounts: ReadonlyArray<AccountId>
  readonly alike: Alike | undefined
}

/** What a file calls an account, as a key would have it. */
interface Naming { readonly file: string; readonly account: AccountId; readonly key: string }
export interface Built {
  readonly household: Household
  readonly accounts: ReadonlyArray<MadeAccount>
  readonly files: ReadonlyArray<ReadFile>
  /** What each file calls the accounts it has rows for, in the order they were read. */
  readonly namings: ReadonlyArray<Naming>
}

// ── In words ────────────────────────────────────────────────────────────────────────────────────────────────────────

const notText = "Financy reads QFX, OFX and CSV downloads. A PDF needs an AI assistant to read it."
/** Read as text, a PDF or a picture is only noise. */
const isText = (text: string): boolean => !text.startsWith("%PDF") && !text.includes("\0")
const noAccount = "Financy couldn't tell which account this file is for."
const problemFor = ({ message, reason }: FileRefusal): string => {
  switch (reason) {
    case "whichWayIn": return "It doesn't say whether an amount like 200.00 is money coming in or going out."
    case "unrecognised": return "Financy couldn't read this file. Try your bank's QFX or OFX download."
    case "empty": return "There are no transactions in this file."
    case "severalAccounts": return `${message} It wasn't read. You can add it later on Import.`
    default: return message
  }
}

// ── Working it out ──────────────────────────────────────────────────────────────────────────────────────────────────

export interface BuildWith {
  readonly today: Day
  readonly fresh: () => Fresh
  /** The id of the account with a key: the same one each time. */
  readonly idOf: (key: string) => AccountId
}

interface Started extends Pick<MadeAccount, "id" | "isKindKnown" | "key"> {
  /** What the file that made it calls it. Undefined for one added by hand. */
  readonly text: string | undefined
}

interface So {
  readonly h: Household
  readonly made: ReadonlyArray<Started>
  readonly files: ReadonlyArray<ReadFile>
  /** Kinds that a later file gave, by the key of an account whose own file didn't say. */
  readonly kinds: ReadonlyMap<string, AccountKind>
  readonly namings: ReadonlyArray<Naming>
}

/** Every one of these is worked out here, so one that's refused is a mistake in the app. */
const doing = (h: Household, ...commands: ReadonlyArray<HouseholdCommand>): Household => Result.getOrThrow(change(h, { domain: "together", commands }))

const keyGiven = ({ accountText, importKey }: UnknownAccount, drop: DroppedStatement): string => (importKey === undefined ? `${drop.id}|${accountText}` : `named|${accountText.trim().toLowerCase()}`)
const keyOf = (unknown: UnknownAccount, drop: DroppedStatement, { keys }: Pick<SetupDraft, "keys">): string => {
  const key = keyGiven(unknown, drop)
  return keys.get(key) ?? key
}
/** What is owed is typed as it is on the statement. Below zero, the card owes the person. */
const signed = (kind: AccountKind, amount: Cents): Cents => (debtKinds.has(kind) ? Money.negate(amount) : amount)

/** The accounts so far that end like one of these names without being its card. A whole number says more than what it ends in, so they go by that from now on. */
const toldApart = (so: So, rows: ReadonlyArray<FileRow>): So => {
  const owners = ownersAmong(accountsHere(so.h))(rows), others = so.made.filter(({ id, text }) => text !== undefined && [...owners].some(([name, owner]) => owner === id && !couldBeSameNumber(text, name)))
  return { ...so, h: doing(so.h, ...others.map(({ id, text }): HouseholdCommand => ({
    domain: "importing", command: { kind: "link", link: { ...so.h.importing.links.find((l) => l.account === id), account: id, importKey: text!.trim() } }
  }))) }
}
/** Goes by the whole of its number when one made before ends alike. */
const byItsNumber = ({ made }: So) => (unknown: UnknownAccount): UnknownAccount => {
  const { accountText, importKey } = unknown
  return importKey !== undefined && made.some(({ text }) => text?.includes(importKey) && !couldBeSameNumber(text, accountText)) ? { ...unknown, importKey: accountText.trim() } : unknown
}

/** The kinds this file names, of accounts made before from one that didn't. */
const kindsIn = ({ h, made }: So, rows: ReadonlyArray<FileRow>, today: Day): ReadonlyArray<readonly [string, AccountKind]> => {
  const owners = ownersAmong(accountsHere(h))(rows)
  return unknownAccounts(rows.map(({ account: _, ...r }) => r), [], today).flatMap(({ accountText, kind }) => {
    const one = made.find((m) => m.id === owners.get(accountText))
    return one && !one.isKindKnown && kind !== undefined ? [[one.key, kind] as const] : []
  })
}

const namingsIn = (rows: ReadonlyArray<FileRow>, owners: ReadonlyMap<string, AccountId>, drop: DroppedStatement, today: Day): ReadonlyArray<Naming> =>
  unknownAccounts(rows.map(({ account: _, ...r }) => r), [], today).flatMap((u) => {
    const account = rows.find((r) => r.accountText === u.accountText)?.account ?? owners.get(u.accountText)
    return account === undefined ? [] : [{ file: drop.id, account, key: keyGiven(u, drop) }]
  })

/** These rows' account is known not to be a debt: one made here from a guess at its kind doesn't say, nor does a file of two. */
const isSaver = ({ h, made }: So, drop: DroppedStatement, draft: SetupDraft, today: Day) => (rows: ReadonlyArray<FileRow>): boolean => {
  const accounts = accountsHere(h), owners = ownersAmong(accounts)(rows), ids = new Set(rows.map((r) => r.account ?? owners.get(r.accountText))), [id] = ids
  if (ids.size !== 1) return false
  if (id !== undefined) return !debtKinds.has(findAccount(h.ledger, id)!.kind) && made.find((m) => m.id === id)?.isKindKnown !== false
  const unknown = unknownAccounts(rows, accounts, today), kind = unknown.length === 1 ? draft.said.get(keyOf(unknown[0]!, drop, draft))?.kind ?? unknown[0]!.kind : undefined
  return kind !== undefined && !debtKinds.has(kind)
}

const withFile = (before: So, drop: DroppedStatement, draft: SetupDraft, { fresh, idOf, today }: BuildWith): So => {
  const file: ReadFile = { id: drop.id, name: drop.name, problem: undefined, asksWhichWayIn: false, added: 0, duplicates: 0, accounts: [], alike: undefined }
  const kept = (more: Partial<ReadFile>): So => ({ ...before, files: [...before.files, { ...file, ...more }] })
  if (drop.text === undefined || !isText(drop.text)) return kept({ problem: notText })
  const { alike, read } = placeToSetUp({ ...drop, text: drop.text }, { accounts: accountsHere(before.h), here: rowsHere(before.h) }, isSaver(before, drop, draft, today))
  if (Result.isFailure(read)) return kept({ alike, problem: problemFor(read.failure), asksWhichWayIn: read.failure.reason === "whichWayIn" })

  const { format, layout, rows } = read.success, so = toldApart(before, rows)
  const started = unknownAccounts(rows, accountsHere(so.h), today).map(byItsNumber(so)).map((unknown) => {
    // One that goes by another's key is a different one again when that other is back.
    const still = keyOf(unknown, drop, draft), key = so.made.some((m) => m.key === still) ? keyGiven(unknown, drop) : still, said = draft.said.get(key), known = said?.kind ?? unknown.kind ?? so.kinds.get(key), kind = known ?? "chequing", { balance, importKey } = unknown
    const account: Account = {
      id: idOf(key), name: said?.name?.trim() || unknown.name, kind, includeInCash: isSpendingMoney(kind),
      ...(balance ? { known: { amount: balance.amount, day: balance.day } } : { known: { amount: Money.zero, day: Days.earliest(unknown.to, today) }, waitingForBalance: true })
    }
    const link = { account: account.id, ...(importKey === undefined ? {} : { importKey }), ...(layout ? { csv: layout } : {}) }
    return { account, text: unknown.accountText, link, key, isKindKnown: known !== undefined }
  })
  const h = doing(so.h, ...started.flatMap(({ account, link }): ReadonlyArray<HouseholdCommand> => [
    { domain: "ledger", command: { kind: "openAccount", account, entry: fresh().id() as EntryId } }, { domain: "importing", command: { kind: "link", link } }
  ]))
  // Said beside the rows rather than on them, so each is known again when a later file has it.
  const whose = new Map(started.map((s) => [s.text, s.account.id])), owners = new Map([...ownersAmong(accountsHere(h))(rows), ...whose])
  const { command, record } = withRows(h, { format, rows }, { name: drop.name, whose }, [], today, fresh())
  const reached = new Set(rows.map((r) => r.account ?? owners.get(r.accountText)))
  return {
    h: doing(h, command), kinds: new Map([...so.kinds, ...kindsIn(so, rows, today)]), namings: [...so.namings, ...namingsIn(rows, owners, drop, today)], made: [...so.made, ...started.map(({ account, isKindKnown, key, text }) => ({ id: account.id, isKindKnown, key, text }))],
    files: [...so.files, { ...file, alike, added: record.added, duplicates: record.duplicates, accounts: h.ledger.accounts.map((a) => a.id).filter((id) => reached.has(id)), problem: reached.size === 1 && reached.has(undefined) ? noAccount : undefined }]
  }
}

/** The household these statements and answers make. */
export const build = (draft: SetupDraft, doneWith: BuildWith): Built => {
  const { fresh, today } = doneWith, start: So = { h: newHousehold(draft.province, () => fresh().id()), made: [], files: [], kinds: new Map(), namings: [] }
  const readWith = (kinds: So["kinds"]): So => draft.drops.reduce((so, drop) => withFile(so, drop, draft, doneWith), { ...start, kinds })
  // Which way a file's amounts go hangs on the kind, so with one that a later file gave they're read again from the first.
  const once = readWith(new Map()), read = once.kinds.size > 0 ? readWith(once.kinds) : once, waited = new Set(read.h.ledger.accounts.filter((a) => a.waitingForBalance).map((a) => a.id))
  // What's typed stands in only where no file has a balance: it's what's there today.
  const typed = read.made.flatMap(({ id, key }): ReadonlyArray<HouseholdCommand> => {
    const balance = draft.said.get(key)?.balance, account = findAccount(read.h.ledger, id)!, known: KnownBalance | undefined = balance === undefined || !waited.has(id) ? undefined : { amount: signed(account.kind, balance), day: today }
    return known ? [{ domain: "ledger", command: { kind: "setKnownBalance", account: id, known, adjustment: fresh().id() as EntryId, today } }] : []
  })
  const byHand = draft.byHand.map(({ amount, id, kind, name }): HouseholdCommand => ({
    domain: "ledger", command: { kind: "openAccount", entry: fresh().id() as EntryId, account: { id, name, kind, known: { amount: signed(kind, amount), day: today }, includeInCash: isSpendingMoney(kind) } }
  }))
  const h = doing(read.h, ...typed, ...byHand), rows = Map.groupBy(register(h.ledger), (r) => r.account)
  const made = [...read.made, ...draft.byHand.map(({ id }): Started => ({ id, key: `hand|${id}`, isKindKnown: true, text: undefined }))].map(({ text: _, ...m }): MadeAccount => {
    const account = findAccount(h.ledger, m.id)!, days = (rows.get(m.id) ?? []).map((r) => r.day), files = read.files.filter((f) => f.accounts.includes(m.id)).map((f) => f.name)
    return {
      ...m, name: account.name, kind: account.kind, balance: account.waitingForBalance ? undefined : account.known.amount, hasBalance: !waited.has(m.id), files, transactions: days.length,
      from: days.length === 0 ? undefined : days.reduce(Days.earliest), to: days.length === 0 ? undefined : days.reduce(Days.latest),
      ...(account.kind === "creditCard" ? paymentOf(h, m, draft.said.get(m.key)) : {})
    }
  })
  return { files: read.files, namings: read.namings, accounts: made, household: doing(h, ...made.flatMap(({ id, paidFrom, payment }): ReadonlyArray<HouseholdCommand> => (
    payment ? [{ domain: "ledger", command: { kind: "setCardPayment", card: id, habit: habitOf(payment), from: paidFrom } }] : []))) }
}

/** A card is paid in full from the everyday account, unless the person says otherwise. */
export const paymentOf = (h: Household, { id }: Pick<MadeAccount, "id">, said: AccountSaid | undefined): Pick<MadeAccount, "paidFrom" | "payment"> => {
  const chosen = said?.paidFrom === undefined ? undefined : findAccount(h.ledger, said.paidFrom)
  return { payment: said?.payment ?? likelyPayment(h, id), paidFrom: (chosen && isSpendingMoney(chosen.kind) ? chosen : everydayAccount(h))?.id }
}

// ── Saying more ─────────────────────────────────────────────────────────────────────────────────────────────────────

/** With these files too. One that's there already, to the letter, is left out. */
export const dropped = (draft: SetupDraft, files: ReadonlyArray<DroppedStatement>): SetupDraft => ({
  ...draft, drops: files.reduce((so, f) => (so.some((d) => d.name === f.name && d.text === f.text) ? so : [...so, f]), draft.drops)
})
/** An account that another file has too goes on as it was, by the name that one gives it: what was said of it is of the account, not of the file. */
export const withoutFile = (draft: SetupDraft, { accounts, namings }: Pick<Built, "accounts" | "namings">, id: string): SetupDraft => ({
  ...draft, drops: draft.drops.filter((d) => d.id !== id),
  keys: new Map([...draft.keys, ...accounts.flatMap((a): ReadonlyArray<readonly [string, string]> => {
    const next = namings.find((n) => n.account === a.id && n.file !== id)
    return next === undefined || accounts.some((o) => o.key === next.key) ? [] : [[next.key, a.key]]
  })])
})
export const answering = (draft: SetupDraft, id: string, answer: Pick<DroppedStatement, "isApart" | "positiveIs">): SetupDraft =>
  ({ ...draft, drops: draft.drops.map((d) => (d.id === id ? { ...d, ...answer } : d)) })
export const saying = (draft: SetupDraft, key: string, more: AccountSaid): SetupDraft => ({ ...draft, said: new Map([...draft.said, [key, { ...draft.said.get(key), ...more }]]) })

/** Without an account, and so without the files it was read from, or what was said of it. */
export const withoutAccount = (draft: SetupDraft, { files }: Pick<Built, "files">, { id, key }: Pick<MadeAccount, "id" | "key">): SetupDraft => {
  const its = new Set(files.filter((f) => f.accounts.includes(id)).map((f) => f.id))
  return { ...draft, drops: draft.drops.filter((d) => !its.has(d.id)), byHand: draft.byHand.filter((a) => a.id !== id), said: new Map([...draft.said].filter(([k]) => k !== key)) }
}
