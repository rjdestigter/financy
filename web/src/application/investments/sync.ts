import { Result } from "effect"
import { change, type Household, type HouseholdCommand, jobsOf } from "../../contexts/household/index.ts"
import { type FeedItem, type HeldAccount, type InvestmentsCommand, readWords, type SyncRead, taxFiguresOf, useOf } from "../../contexts/investments/index.ts"
import { accountPostings, type Category, type Ledger, type RecordedEntry, refiled, register, type RegisterRow, registerRows, withoutOtherSide } from "../../contexts/ledger/index.ts"
import { jobsIn } from "../../contexts/payroll/index.ts"
import { type AccountId, type CategoryId, type Day, Days, type EntryId, type Moment, Money, nameKey, type RowId } from "../../shared-kernel/index.ts"
import { type Dealing, type Dealt, doing, type Fresh, NotDealt, together } from "../dealing.ts"
import { withRows } from "../import-file.ts"
import { type MovedRow, withMovesJoined } from "../statement-entries.ts"
import type { SignedIn } from "./wealthsimple.ts"

/*
 * What a sync does here: linked accounts are worth what Wealthsimple says, what happened in them comes in as transactions, and
 * the year's contributions and income go to the tax estimate. All of it is one change.
 */

const investments = (command: InvestmentsCommand): HouseholdCommand => ({ domain: "investments", command })

// ── Which account is which ──────────────────────────────────────────────────────────────────────────────────────────

/** The accounts that exactly one here has the name of and no other there, and that no other here keeps yet. */
const namedAlike = ({ investments: { links }, ledger }: Household, listed: ReadonlyArray<HeldAccount>): ReadonlyArray<HouseholdCommand> =>
  listed.reduce<{ readonly taken: ReadonlySet<AccountId>; readonly all: ReadonlyArray<HouseholdCommand> }>(({ all, taken }, { id, name }) => {
    const [one, ...others] = links.some((l) => l.wealthsimple === id) || listed.some((a) => a.id !== id && nameKey(a.name) === nameKey(name)) ? [] : ledger.accounts.filter((a) => !taken.has(a.id) && a.kind !== "asset" && nameKey(a.name) === nameKey(name))
    return one && others.length === 0 ? { taken: new Set([...taken, one.id]), all: [...all, investments({ kind: "linkAccount", wealthsimple: id, account: one.id })] } : { all, taken }
  }, { taken: new Set(links.map((l) => l.account)), all: [] }).all

// ── Its transactions ────────────────────────────────────────────────────────────────────────────────────────────────

const incomeName = "Interest & dividends"
const incomeNames = ["Interest", incomeName, "Investment income"].map(nameKey)
/** The category that interest and dividends go in, with what it takes to have one. */
const incomeCategory = ({ ledger: { categories } }: Household, { id }: Fresh): { readonly category?: CategoryId; readonly commands: ReadonlyArray<HouseholdCommand> } => {
  const groups = categories.filter((c) => c.kind === "top" && c.isIncome), isIncome = (c: Category): boolean => groups.some((g) => g.id === (c.kind === "top" ? c.id : c.parent))
  const doing = categories.find((c) => c.role === "interest" && isIncome(c)), named = categories.find((c) => c.role === undefined && !c.archived && isIncome(c) && incomeNames.includes(nameKey(c.name)))
  if (doing) return { category: doing.id, commands: [] }
  if (named) return { category: named.id, commands: [{ domain: "ledger", command: { kind: "giveRole", category: named.id, role: "interest" } }] }
  const [group] = groups, category = id() as CategoryId
  return group ? { category, commands: [{ domain: "ledger", command: { kind: "addCategory", category: { id: category, name: incomeName, parent: group.id, role: "interest" } } }] } : { commands: [] }
}

const idOf = (item: FeedItem): string => `ws:${item.id}`
const syncedRows = (ledger: Ledger): ReadonlyMap<string, RegisterRow> =>
  new Map(register(ledger).flatMap((r) => (r.posting.bank?.fingerprint?.startsWith("ext|ws:") ? [[r.posting.bank.fingerprint.slice("ext|".length), r] as const] : [])))

/** The accounts here that rows from earlier went to or came from. */
const otherAccounts = ({ investments: { links }, ledger }: Household, feed: ReadonlyArray<FeedItem>): ReadonlyMap<RowId, AccountId> => {
  const here = syncedRows(ledger), linked = new Map(links.map((l) => [l.wealthsimple, l.account]))
  return new Map(feed.flatMap((item) => {
    const row = here.get(idOf(item))?.row, other = linked.get(item.otherAccountID ?? "")
    return row && other && useOf(item) === "move" ? [[row, other] as const] : []
  }))
}

/** Rows from earlier that are read differently now: they're taken out, or become moves. One that a person filed stays as it is. */
const putRight = (h: Household, feed: ReadonlyArray<FeedItem>, { id }: Fresh): ReadonlyArray<HouseholdCommand> => {
  const { ledger } = h, here = syncedRows(ledger)
  const before = new Map(ledger.entries.flatMap((e) => (e.kind === "recorded" ? [[e.id, e] as const] : []))), now = new Map<EntryId, RecordedEntry | undefined>()
  const ours = ledger.categories.find((c) => c.role === "interest")?.id
  const isUnfiled = (r: RegisterRow): boolean => {
    // Interest and dividends were filed here by themselves, as long as nobody changed what the bank calls them. Anything else in there a person filed.
    const words = r.posting.bank?.description ?? "", isAsItCame = r.payee === words && r.memo === "" && ["interest", "stockLending", "dividend"].includes(readWords(words)?.kind ?? ""), isOpen = (c: CategoryId | undefined): boolean => c === undefined || (isAsItCame && c === ours)
    return isOpen(r.category) && r.posting.settles === undefined && r.parts.every((p) => isOpen(p.category) && p.line === undefined)
  }
  // Two of them can be the sides of one entry, so each goes by what the one before made of it.
  const moved = feed.flatMap((item): ReadonlyArray<MovedRow> => {
    const was = here.get(idOf(item)), use = useOf(item), entry = was && (now.has(was.entry) ? now.get(was.entry) : before.get(was.entry))
    const r = entry && registerRows(entry).find((x) => x.row === was?.row)
    if (!entry || !r || !isUnfiled(r)) return []
    if (use === "leftOut") {
      const other = accountPostings(entry).find((p) => p.row !== r.row)
      now.set(entry.id, other && withoutOtherSide(entry, other))
      return []
    }
    if (use !== "move" || r.isMove) return []
    const move = refiled(entry, r.row, { category: undefined, isMove: true })
    now.set(entry.id, { ...move, postings: move.postings.map((p) => {
      if (p.to !== "account" || p.row !== r.row) return p
      const { awaitingReview: _, needsReview: __, ...posting } = p
      return posting
    }) })
    return [{ row: r.row, day: r.day }]
  })
  const all = [...withMovesJoined(h, now, moved, otherAccounts(h, feed))], revised = all.flatMap(([, e]) => e ?? []), removed = all.flatMap(([id, e]) => (e ? [] : [id]))
  // One for each account an entry was in, and is in now: two at the most.
  return all.length === 0 ? [] : [{ domain: "ledger", command: { kind: "recordStatement", added: [], revised, removed, adjustments: Array.from({ length: 4 * all.length }, () => id() as EntryId) } }]
}

interface Brought { readonly commands: ReadonlyArray<HouseholdCommand>; readonly added: number; readonly toReview: number }
const bringIn = (h: Household, feed: ReadonlyArray<FeedItem>, today: Day, fresh: Fresh): Brought => {
  const linked = new Map(h.investments.links.map((l) => [l.wealthsimple, l.account])), here = syncedRows(h.ledger), from = h.investments.wealthsimple?.importFrom ?? today
  const wanted = feed.filter((item) => linked.has(item.accountID) && item.day >= from && useOf(item) !== "leftOut" && !here.has(idOf(item)))
  if (wanted.length === 0) return { commands: [], added: 0, toReview: 0 }
  const { category, commands } = wanted.some((item) => useOf(item) === "income") ? incomeCategory(h, fresh) : { commands: [] }
  const ready = Result.getOrElse(change(h, together(commands)), () => h)
  const rows = wanted.map((item, index) => {
    const use = useOf(item), other = item.otherAccountID === undefined ? undefined : linked.get(item.otherAccountID)
    return {
      accountText: "Wealthsimple", account: linked.get(item.accountID)!, day: item.day, description: item.words, amount: item.amount, index, externalId: idOf(item),
      ...(use === "move" && other !== undefined ? { otherAccount: other } : {}),
      ...(use === "move" ? { filedAs: { kind: "move" as const } } : use === "income" && category !== undefined ? { filedAs: { kind: "category" as const, category } } : {})
    }
  })
  const { command, record } = withRows(ready, { format: "Wealthsimple", rows }, { name: "Wealthsimple sync" }, [], today, fresh, otherAccounts(ready, feed))
  return { commands: [...commands, command], added: record.added, toReview: record.needsReview }
}

// ── All of it ───────────────────────────────────────────────────────────────────────────────────────────────────────

const count = (n: number, one: string, more: string): string => `${n} ${n === 1 ? one : more}`

/** What a sync changes, and says. */
export const takeSync = (h: Household, read: SyncRead, today: Day, fresh: Fresh, dayOf: (at: Moment) => Day): Dealing => Result.gen(function*() {
  const lastSync = h.investments.wealthsimple?.lastSync, isFirst = lastSync === undefined, done: Array<HouseholdCommand> = []
  let now = h
  const go = (commands: ReadonlyArray<HouseholdCommand>) => Result.gen(function*() {
    if (commands.length === 0) return
    now = yield* Result.mapError(change(now, together(commands)), ({ message }) => new NotDealt({ message }))
    done.push(...commands)
  })
  yield* go([investments({ kind: "takeSync", read, employers: jobsOf(h).map((j) => j.employer), now: fresh.now, today, lastSyncedOn: lastSync === undefined ? undefined : dayOf(lastSync) })])
  if (isFirst) yield* go(namedAlike(now, now.investments.wealthsimple?.accounts ?? []))
  yield* go(putRight(now, read.feed, fresh))
  const { added, commands, toReview } = bringIn(now, read.feed, today, fresh)
  yield* go(commands)

  // What an account is worth is what it's worth here: a card that's owing is below zero, and one in credit is above.
  // One that's closed and empty is told the once: when it goes from the list, or at the first sync.
  const kept = new Set([...(h.investments.wealthsimple?.accounts ?? []), ...(now.investments.wealthsimple?.accounts ?? [])].map((a) => a.id))
  const worth = read.accounts.filter((a) => isFirst || kept.has(a.id)).flatMap(({ currency, id, value }) => {
    const account = now.investments.links.find((l) => l.wealthsimple === id)?.account
    return value !== undefined && currency === "CAD" && account !== undefined && now.ledger.accounts.some((a) => a.id === account) ? [{ account, amount: value }] : []
  })
  yield* go(worth.map(({ account, amount }): HouseholdCommand => (
    { domain: "ledger", command: { kind: "setKnownBalance", account, known: { amount, day: today, setAt: fresh.now }, adjustment: fresh.id() as EntryId, today } })))

  // What was typed on Pay stood for this income until it was known.
  const { year } = Days.civil(today), figures = taxFiguresOf(now.investments.wealthsimple, year), income = figures ? Money.add(figures.interest, figures.dividends) : Money.zero
  const typed = jobsIn(now.payroll)[0]?.otherIncome ?? Money.zero, clears = now.investments.wealthsimple?.clearedOtherIncome !== true && typed > 0 && income > 0
  if (clears) yield* go([{ domain: "payroll", command: { kind: "setYearEnd", details: { otherIncome: Money.zero } } }])
  const says = `${[
    `Updated ${count(worth.length, "balance", "balances")}`, `added ${count(added, "transaction", "transactions")}${toReview > 0 ? ` (${toReview} to review)` : ""}`,
    ...(figures ? [`${year}: ${Money.formatMoney(figures.rrspContributions)} to RRSPs, ${Money.formatMoney(income)} investment income`] : []),
    ...(clears ? [`cleared the ${Money.formatMoney(typed)} of other income set by hand`] : [])
  ].join("; ")}.`
  yield* go([investments({ kind: "noteSync", says, clearedOtherIncome: clears })])
  return { command: together(done), says: `Wealthsimple: ${says}` } satisfies Dealt
})

// ── By hand ─────────────────────────────────────────────────────────────────────────────────────────────────────────

/** Whether the computer's sign-in is this household's. */
export const isOurs = (h: Household, signedIn: SignedIn | undefined): boolean => signedIn !== undefined && h.investments.wealthsimple?.signIn === signedIn.signIn
export const connect = ({ email, signIn }: SignedIn): HouseholdCommand => investments({ kind: "connect", signIn, email })
export const disconnect: HouseholdCommand = investments({ kind: "disconnect" })

const nameOfHeld = (h: Household, id: string): string => h.investments.wealthsimple?.accounts.find((a) => a.id === id)?.name ?? "The account"
export const linkAccount = (h: Household, wealthsimple: string, account: AccountId | undefined): Dealing => {
  const to = h.ledger.accounts.find((a) => a.id === account)?.name
  return doing(h, investments({ kind: "linkAccount", wealthsimple, account }), to === undefined ? `${nameOfHeld(h, wealthsimple)} isn't linked any more.` : `${nameOfHeld(h, wealthsimple)} keeps ${to} up to date from the next sync.`)
}
export const setThroughPayroll = (h: Household, wealthsimple: string, isOn: boolean): Dealing =>
  doing(h, investments({ kind: "setThroughPayroll", wealthsimple, isOn }), isOn ? `${nameOfHeld(h, wealthsimple)}'s deposits come off your pay. The tax estimate goes by that from the next sync.` : `${nameOfHeld(h, wealthsimple)}'s deposits don't come off your pay. The tax estimate goes by that from the next sync.`)
export const bringInFrom = (h: Household, day: Day): Dealing => doing(h, investments({ kind: "bringInFrom", day }), `Brings in activity from ${Days.mediumDate(day)}, at the next sync.`)
/** The accounts here that one at Wealthsimple can keep up to date. */
export const linkable = (h: Household) => h.ledger.accounts.filter((a) => a.kind !== "asset")
