import { businessCalendar } from "../contexts/calendar/index.ts"
import { madeOf } from "../contexts/forecast/index.ts"
import { type Household, paidByJobs } from "../contexts/household/index.ts"
import { byRules, type FileRow, typedInPairs } from "../contexts/importing/index.ts"
import {
  type Account, accountPostings, type AccountPosting, type BankFacts, type Category, type CategoryRole, filedAs, isImported, type Ledger, type Posting, postingFor, type RecordedEntry,
  register, type RegisterRow, registerRows, type RowPart, type Settles, withoutOtherSide
} from "../contexts/ledger/index.ts"
import { paymentOn, splitter } from "../contexts/mortgage/index.ts"
import { amountOn, occurrences, paymentsNear, type Recognisable, recognise, recognisedFrom, recognisedThrough, scheduledAmount } from "../contexts/scheduling/index.ts"
import { type AccountId, type CategoryId, type Cents, type Day, Days, type EntryId, type LineId, Money, type RowId, type ScheduledItemId } from "../shared-kernel/index.ts"
import type { Fresh } from "./dealing.ts"
import { inflationOf, sizeOfPay } from "./household-forecast.ts"

/*
 * The entries a statement's rows come to. A row can be something typed in earlier, or a payment that was marked as paid: the
 * bank's copy then takes its place, and keeps what was said of it.
 */

/** A row that isn't here yet, and where it goes. */
export interface NewRow {
  readonly row: FileRow
  readonly account: Account
  readonly fingerprint: string
}

export interface StatementEntries {
  readonly added: ReadonlyArray<RecordedEntry>
  readonly revised: ReadonlyArray<RecordedEntry>
  readonly removed: ReadonlyArray<EntryId>
  /** Rows that are a scheduled payment. */
  readonly matched: number
  /** Rows that nothing says a category for. */
  readonly needCategory: number
  /** What was typed in or marked as paid, and is the bank's now. */
  readonly replaced: number
}

const categoryIn = (categories: ReadonlyArray<Category>, role: CategoryRole) => categories.find((c) => c.role === role)?.id
const under = (category: CategoryId | undefined) => (category === undefined ? {} : { category })

// ── What it could be the payment of ─────────────────────────────────────────────────────────────────────────────────

/** What's paid from or into an account on a schedule, with the payments due around some days. */
const recognisables = (h: Household, account: AccountId, first: Day, last: Day): ReadonlyArray<Recognisable> => {
  const calendar = businessCalendar(h.daysOff), inflation = inflationOf(h), jobs = paidByJobs(h), billers = new Set(h.billing.map((b) => b.item))
  const pay = sizeOfPay(h, last), { mortgage } = h
  const items = h.scheduling.items.filter(({ flow, isActive }) => isActive && (flow.kind === "transfer" ? flow.from : flow.account) === account).map((item): Recognisable => ({
    key: item.id, matchText: item.matchText,
    // Pay is only taken to be like the last one, and a bill isn't worked out from what came, until those are built.
    isRough: item.isEstimate || item.amountVaries === true || item.amount.kind !== "fixed" || jobs.has(item.id) || billers.has(item.id),
    payments: paymentsNear(item, first, last, calendar, (nominal) => pay(item, nominal)?.amount ?? scheduledAmount(item, nominal, inflation))
  }))
  if (mortgage?.payFromAccountID !== account) return items
  const due = (schedule: typeof mortgage.paymentSchedule, amountOf: (nominal: Day) => Cents) =>
    occurrences(schedule, Days.addDays(first, -recognisedFrom), Days.addDays(last, recognisedThrough), calendar)
      .map((o) => ({ nominal: o.nominal, turn: o.turn, days: [o.actual], amount: Money.negate(amountOf(o.nominal)) }))
  return [
    ...items,
    { key: mortgage.paymentRuleID, matchText: mortgage.paymentMatchText, isRough: false, payments: due(mortgage.paymentSchedule, (d) => paymentOn(mortgage, d)?.amount ?? Money.zero) },
    ...mortgage.extras.map((x): Recognisable => ({ key: x.id, matchText: x.matchText, isRough: true, payments: due(x.schedule, (d) => amountOn(x.amount, d)) }))
  ]
}

/** What a scheduled item, the mortgage's payment or an extra one is known by on a statement. */
const matchTextOf = (h: Household, item: ScheduledItemId | undefined): ReadonlyArray<string> =>
  item === undefined ? [] : h.scheduling.items.find((i) => i.id === item)?.matchText ??
    (h.mortgage?.paymentRuleID === item ? h.mortgage.paymentMatchText : h.mortgage?.extras.find((x) => x.id === item)?.matchText) ?? []

// ── Entries ─────────────────────────────────────────────────────────────────────────────────────────────────────────

const isFiled = (r: Pick<RegisterRow, "category" | "isMove" | "parts">): boolean => r.isMove || r.category !== undefined || r.parts.every((p) => p.category !== undefined)

/** The other side of a part of a move that was only seen on one side. */
const onItsWay = ({ amount, category, line }: RowPart): Posting => ({ to: "transit", amount: Money.negate(amount), ...under(category), ...(line && { line }) })

/** The entry with what one of its rows was made of. */
const madeUpOf = (entry: RecordedEntry, row: RowId, parts: ReadonlyArray<RowPart>, isMove = entry.isMove): RecordedEntry => {
  const own = accountPostings(entry)
  return own.length > 1
    ? { ...entry, postings: entry.postings.map((p) => (p.to === "account" && p.row === row ? { ...p, parts } : p)) }
    : { ...entry, isMove, postings: [...own, ...parts.map(isMove ? onItsWay : postingFor)] }
}

/** The entry with what the bank says of one of its rows. The other side of a move keeps its own day and words. */
const asTheBankHas = (entry: RecordedEntry, posting: AccountPosting, { day, memo, payee }: { readonly day: Day; readonly payee: string; readonly memo: string }, said: Partial<AccountPosting>): RecordedEntry => {
  const isAlone = accountPostings(entry).length === 1, { day: _, memo: __, payee: ___, ...rest } = posting
  const own = isAlone ? {} : { ...(day === entry.day ? {} : { day }), ...(payee === entry.payee ? {} : { payee }), ...(memo === entry.memo ? {} : { memo }) }
  const mine: AccountPosting = { ...rest, ...own, ...said }
  return { ...entry, ...(isAlone ? { day, memo, payee } : {}), postings: entry.postings.map((p) => (p === posting ? mine : p)) }
}

/**
 * The entry for a payment that was recorded with another amount than went through. What it was made of doesn't fit any more, so
 * the whole of it goes where most of it did. A side the bank has already seen can't change: it's left on its own.
 */
const withAmount = (entry: RecordedEntry, r: RegisterRow, amount: Cents): { readonly entry: RecordedEntry; readonly leaves?: RecordedEntry } => {
  if (r.amount === amount) return { entry }
  const posted = accountPostings(entry), was = posted.find((p) => p.row === r.row)!, other = posted.find((p) => p !== was)
  const { parts: _, ...mine } = was, posting = { ...mine, amount }
  if (!other) return { entry: madeUpOf({ ...entry, postings: [posting] }, r.row, [{ amount, ...under(r.category ?? r.parts[0]?.category) }]) }
  if (isImported(other)) {
    const { filedUnder, ...alone } = posting
    return { entry: { ...entry, postings: [alone, onItsWay({ amount, ...under(filedUnder) })] }, leaves: withoutOtherSide(entry, other) }
  }
  const { parts: __, ...theirs } = other, held = entry.postings.filter((p) => p.to !== "account")
  const arrived = { ...theirs, amount: Money.negate(Money.sum([amount, ...held.map((p) => p.amount)])) }
  return { entry: { ...entry, postings: entry.postings.map((p) => (p === was ? posting : p === other ? arrived : p)) } }
}

/** The two sides of a transfer, each seen by its own bank, as the one move they are. */
const joined = (left: RecordedEntry, arrived: RecordedEntry): RecordedEntry => {
  const [mine] = accountPostings(left), [theirs] = accountPostings(arrived), [r] = registerRows(left)
  const { awaitingReview: _, needsReview: __, filedUnder, ...from } = mine!, { awaitingReview: ___, filedUnder: ____, needsReview: _____, parts: ______, ...to } = theirs!
  const category = filedUnder ?? r!.category, isSplit = r!.parts.length > 1 || r!.parts.some((p) => p.line)
  return {
    ...left, isMove: true,
    postings: [
      { ...from, ...(category === undefined ? {} : { filedUnder: category }), ...(isSplit ? { parts: r!.parts } : {}) },
      { ...to, ...(arrived.day === left.day ? {} : { day: arrived.day }), ...(arrived.payee === left.payee ? {} : { payee: arrived.payee }), ...(arrived.memo === left.memo ? {} : { memo: arrived.memo }) }
    ]
  }
}

// ── All of a statement ──────────────────────────────────────────────────────────────────────────────────────────────

/** How far apart the two sides of a transfer can clear, in days. */
const clearsWithin = 3

/** The entries for rows that aren't here yet, the oldest first. */
export const statementEntries = (h: Household, rows: ReadonlyArray<NewRow>, { id }: Fresh): StatementEntries => {
  if (rows.length === 0) return { added: [], revised: [], removed: [], matched: 0, needCategory: 0, replaced: 0 }
  const { categories } = h.ledger, { mortgage } = h, days = rows.map((r) => r.row.day), before = new Map(h.ledger.entries.flatMap((e) => (e.kind === "recorded" ? [[e.id, e] as const] : [])))
  /** Every entry this makes, changes or takes out, as it is so far. */
  const now = new Map<EntryId, RecordedEntry | undefined>()
  const entryOf = (entry: EntryId): RecordedEntry | undefined => (now.has(entry) ? now.get(entry) : before.get(entry))
  const typed = register(h.ledger).filter((r) => !isImported(r.posting))
  const pairs = typedInPairs(
    rows.map(({ account, row }) => ({ account: account.id, day: row.day, amount: row.amount, words: row.description })),
    typed.map((r) => ({ account: r.account, day: r.day, amount: r.amount, names: [r.payee, ...matchTextOf(h, r.posting.settles?.item)] })))
  const replaced = new Set([...pairs.values()].map((i) => typed[i]!.row))

  // What a statement showed counts as paid, and what a row of this one is for. What the app or a person recorded doesn't: the bank's copy is the real one.
  const paid = new Map<string, number>(), count = ({ item, nominal }: Settles) => {
    if (nominal !== undefined) paid.set(`${item}|${nominal}`, (paid.get(`${item}|${nominal}`) ?? 0) + 1)
  }
  for (const r of register(h.ledger)) if (r.posting.settles && (isImported(r.posting) || replaced.has(r.row))) count(r.posting.settles)

  const near = new Map([...new Set(rows.map((r) => r.account.id))].map((account) => [account, recognisables(h, account, days.reduce(Days.earliest), days.reduce(Days.latest))]))
  const matchedTo = ({ account, row }: NewRow, words: string): Settles | undefined => {
    const found = recognise({ day: row.day, amount: row.amount, words }, near.get(account.id) ?? [], (key, p) => p.turn <= (paid.get(`${key}|${p.nominal}`) ?? 0))
    if (found) count(found)
    return found
  }
  const made = rows.map((given, i): { readonly entry: EntryId; readonly row: RowId; readonly isMatched: boolean } => {
    const { account, fingerprint, row } = given, { balance, day, description } = row
    const { filedBy, name } = byRules(h.importing.payeeRules, description, account.id)
    const payee = name ?? description, note = name === undefined ? "" : description, isDebtOfHome = account.kind === "mortgage"
    const pair = pairs.get(i), was = pair === undefined ? undefined : typed[pair]
    const settles = was?.posting.settles ?? matchedTo(given, `${payee} ${note}`)
    // One recorded for the same payment, by a person or by the app from what was expected.
    const recorded = settles === undefined || was?.posting.settles ? undefined
      : typed.find((r) => !replaced.has(r.row) && r.account === account.id && r.posting.settles?.item === settles.item && r.posting.settles.nominal === settles.nominal)
    if (recorded) replaced.add(recorded.row)
    const stood = was ?? recorded
    if (was && recorded) {
      // Two stood for it, so the other goes. A side of it the bank has seen stays.
      const other = entryOf(recorded.entry)!, side = accountPostings(other).find((p) => p.row !== recorded.row && isImported(p))
      now.set(recorded.entry, side ? withoutOtherSide(other, side) : undefined)
    }

    const item = settles && h.scheduling.items.find((x) => x.id === settles.item)
    const isExtra = settles !== undefined && mortgage?.extras.some((x) => x.id === settles.item), isRegular = settles !== undefined && settles.item === mortgage?.paymentRuleID
    // The statement's copy of something filed stays filed that way, whatever a rule says.
    const keeps = stood !== undefined && isFiled(stood)
    const isMove = keeps ? stood.isMove : isDebtOfHome || (filedBy?.isTransfer ?? false) || item?.flow.kind === "transfer" || isExtra || isRegular
    const category = filedBy?.categoryID ?? item?.category ?? (isExtra ? categoryIn(categories, "extraMortgage") : isRegular ? categoryIn(categories, "mortgage") : undefined)
    const bank: BankFacts = { fingerprint, description, ...(balance === undefined ? {} : { balance }) }

    const base = ((): { readonly entry: RecordedEntry; readonly row: RowId } => {
      if (stood) {
        const changed = withAmount(entryOf(stood.entry)!, stood, row.amount)
        // The side that stays where it was has the entry's place, and this one gets its own.
        if (changed.leaves) now.set(stood.entry, changed.leaves)
        const entry = changed.leaves ? { ...changed.entry, id: id() as EntryId } : changed.entry
        const posting = accountPostings(entry).find((p) => p.row === stood.row)!
        const told = asTheBankHas(entry, posting, { day, payee, memo: stood.memo || note }, { bank, ...(settles ? { settles } : {}) })
        if (keeps) return { entry: told, row: stood.row }
        const mine = registerRows(told).find((r) => r.row === stood.row)!, { filedUnder, parts } = filedAs(mine.parts, category)
        const filed = madeUpOf(told, stood.row, parts, isMove)
        return { entry: filedUnder === undefined ? filed : { ...filed, postings: filed.postings.map((p) => (p.to === "account" ? { ...p, filedUnder } : p)) }, row: stood.row }
      }
      const part: RowPart = { amount: row.amount, ...under(category) }, own = id() as RowId
      return {
        row: own,
        entry: {
          kind: "recorded", id: id() as EntryId, day, payee, memo: note, isMove,
          postings: [{ to: "account", account: account.id, amount: row.amount, row: own, bank, ...(settles ? { settles } : {}) }, isMove ? onItsWay(part) : postingFor(part)]
        }
      }
    })()
    const needsReview = !isFiled(registerRows(base.entry).find((r) => r.row === base.row)!)
    // What a rule filed waits for a look, unless a person had filed it or it was settled when it was scheduled.
    const awaitingReview = !needsReview && filedBy !== undefined && settles === undefined && !isDebtOfHome && !keeps
    now.set(base.entry.id, {
      ...base.entry,
      postings: base.entry.postings.map((p) => {
        if (p.to !== "account" || p.row !== base.row) return p
        const { awaitingReview: _, needsReview: __, ...posting } = p
        return { ...posting, ...(needsReview ? { needsReview } : {}), ...(awaitingReview ? { awaitingReview } : {}) }
      })
    })
    return { entry: base.entry.id, row: base.row, isMatched: settles !== undefined }
  })

  joinTransfers(h, before, now, new Set(made.map((m) => m.row)), days)
  splitPayments(h, now, id)

  const changed = [...now].filter(([entry]) => before.has(entry))
  const needing = new Set([...now.values()].flatMap((e) => (e ? accountPostings(e).filter((p) => p.needsReview).map((p) => p.row) : [])))
  return {
    added: [...now].flatMap(([entry, e]) => (e && !before.has(entry) ? [e] : [])),
    revised: changed.flatMap(([, e]) => (e ? [e] : [])), removed: changed.flatMap(([entry, e]) => (e ? [] : [entry])),
    matched: made.filter((m) => m.isMatched).length, needCategory: made.filter((m) => needing.has(m.row)).length, replaced: replaced.size
  }
}

type Working = Map<EntryId, RecordedEntry | undefined>

/**
 * A scheduled transfer's two sides, whichever the bank showed first, become one move: the row that stands for it, and the same
 * amount into the account it goes to within a few days. Only what's between accounts already, or not filed yet: one that was
 * given a category keeps it.
 */
const joinTransfers = (h: Household, before: ReadonlyMap<EntryId, RecordedEntry>, now: Working, fresh: ReadonlySet<RowId>, days: ReadonlyArray<Day>): void => {
  const goesTo = new Map(h.scheduling.items.flatMap(({ flow, id }) => (flow.kind === "transfer" && flow.to !== undefined ? [[id, flow.to] as const] : [])))
  if (goesTo.size === 0) return
  const from = Days.addDays(days.reduce(Days.earliest), -2 * clearsWithin), through = Days.addDays(days.reduce(Days.latest), 2 * clearsWithin)
  const alone = [...new Set([...before.keys(), ...now.keys()])].flatMap((id) => {
    const e = now.has(id) ? now.get(id) : before.get(id), own = e ? registerRows(e) : []
    return e && own.length === 1 && own[0]!.day >= from && own[0]!.day <= through ? [{ entry: e, r: own[0]! }] : []
  })
  const used = new Set<EntryId>()
  for (const { entry, r } of alone.filter(({ r }) => r.isMove && r.amount < 0 && goesTo.has(r.posting.settles?.item as ScheduledItemId)).toSorted((a, b) => a.r.day - b.r.day)) {
    const to = goesTo.get(r.posting.settles!.item), away = (x: RegisterRow) => Math.abs(x.day - r.day)
    const [side] = alone.filter((x) => x.r.account === to && x.r.amount === -r.amount && away(x.r) <= clearsWithin && !used.has(x.entry.id) && (x.r.isMove || !isFiled(x.r)) && !x.r.posting.settles)
      .toSorted((a, b) => Number(b.r.isMove) - Number(a.r.isMove) || away(a.r) - away(b.r))
    if (!side || !(fresh.has(r.row) || fresh.has(side.r.row))) continue
    used.add(side.entry.id)
    now.set(entry.id, joined(entry, side.entry))
    if (before.has(side.entry.id)) now.set(side.entry.id, undefined)
    else now.delete(side.entry.id)
  }
}

const ours: ReadonlySet<string> = new Set(["Interest", "Principal", "Property tax"])

/**
 * What each regular mortgage payment was made of, as far as what's recorded now says: a mortgage's own statement has the bank's
 * exact interest, also for payments that were here. Lines that someone wrote stay.
 */
const splitPayments = ({ daysOff, ledger, mortgage }: Household, now: Working, id: Fresh["id"]): void => {
  if (!mortgage) return
  const entries = [...ledger.entries.flatMap((e): Ledger["entries"] => (e.kind !== "recorded" || !now.has(e.id) ? [e] : [])), ...[...now.values()].filter((e) => e !== undefined)]
  const rows = register({ ...ledger, entries }), paid = rows.filter((r) => r.posting.settles?.item === mortgage.paymentRuleID && r.posting.settles.nominal !== undefined && r.amount < 0 && r.account === mortgage.payFromAccountID)
  if (paid.length === 0) return
  const split = splitter(mortgage, rows, businessCalendar(daysOff), paid.map((r) => r.day).reduce(Days.latest))
  const roles = new Set((["mortgageInterest", "mortgagePrincipal", "propertyTax"] as const).flatMap((role) => categoryIn(ledger.categories, role) ?? []))
  const turns = new Map<Day, number>(), byId = new Map(entries.flatMap((e) => (e.kind === "recorded" ? [[e.id, e] as const] : [])))
  for (const r of paid) {
    const nominal = r.posting.settles!.nominal!, turn = (turns.get(nominal) ?? 0) + 1
    turns.set(nominal, turn)
    const lines = r.parts.filter((p) => p.line)
    if (!lines.every((p) => (p.category === undefined ? ours.has(p.line!.name) : roles.has(p.category) || ours.has(p.line!.name)))) continue
    const made = split({ nominal, turn, amount: Money.negate(r.amount), day: r.day })
    if (!made) continue
    const parts = madeOf({ split: made }, ledger.categories).map(({ amount, category, name }): RowPart => (
      { amount, ...under(category), line: { id: lines.find((p) => p.line!.name === name)?.line!.id ?? id() as LineId, name } }))
    if (JSON.stringify(parts.map((p) => [p.amount, p.category])) === JSON.stringify(r.parts.map((p) => [p.amount, p.category]))) continue
    now.set(r.entry, madeUpOf(byId.get(r.entry)!, r.row, parts))
  }
}
