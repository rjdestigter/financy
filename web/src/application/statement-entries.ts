import { businessCalendar } from "../contexts/calendar/index.ts"
import { madeOf } from "../contexts/forecast/index.ts"
import { type Household, type HouseholdCommand, schedulingFacts } from "../contexts/household/index.ts"
import { byRules, type FileRow, typedInPairs } from "../contexts/importing/index.ts"
import {
  type Account, accountPostings, asTheBankHas, type BankFacts, billedAs, type Category, type CategoryRole, clearsWithin, isFiled, isImported, joined, type Ledger, madeUpOf, onItsWay, otherSideOf, paysInFull,
  postingFor, refiled, type RecordedEntry, register, type RegisterRow, registerRows, type RowPart, type Settles, withAmount, withTheBanksSide, withoutOtherSide
} from "../contexts/ledger/index.ts"
import { paymentOn, splitter } from "../contexts/mortgage/index.ts"
import { answered } from "../contexts/regularity/index.ts"
import { amountOn, isIn, isRoughlyMatched, occurrences, type PaymentOn, paymentsNear, type Recognisable, recognise, recognisedFrom, recognisedThrough, scheduledAmount, withoutWords } from "../contexts/scheduling/index.ts"
import { type AccountId, type CategoryId, type Cents, type Day, Days, type EntryId, type LineId, Money, type RowId, type ScheduledItemId } from "../shared-kernel/index.ts"
import type { Fresh } from "./dealing.ts"
import { asLines, chargedOn, comesFromBills } from "./bills/expected-bills.ts"
import { sizeOf } from "./household-forecast.ts"
import { inflationOf } from "./looking-ahead.ts"
import { betweenPaydays, type Deposit, hasRoughPay, statedOn } from "./pay/deposits.ts"

/*
 * The entries a statement's rows come to. A row can be something typed in earlier, or a payment that was marked as paid: the
 * bank's copy then takes its place, and keeps what was said of it.
 */

/** A row that isn't here yet, and where it goes. */
export interface NewRow {
  readonly row: FileRow
  readonly account: Account
  readonly fingerprint: string
  /** The balance that comes with it has it in it, whenever someone typed it in. */
  readonly isInBalance?: boolean
}

export interface StatementEntries {
  readonly added: ReadonlyArray<RecordedEntry>
  readonly revised: ReadonlyArray<RecordedEntry>
  readonly removed: ReadonlyArray<EntryId>
  /** Rows that are a scheduled payment. */
  readonly matched: number
  /** The rows that nothing says a category for. */
  readonly needCategory: ReadonlySet<RowId>
  /** What was typed in or marked as paid, and is the bank's now. */
  readonly replaced: number
}

const categoryIn = (categories: ReadonlyArray<Category>, role: CategoryRole) => categories.find((c) => c.role === role)?.id
const under = (category: CategoryId | undefined) => (category === undefined ? {} : { category })

// ── What it could be the payment of ─────────────────────────────────────────────────────────────────────────────────

/** What's paid from or into an account on a schedule, with the payments due around some days. */
const recognisables = (h: Household, account: AccountId, first: Day, last: Day): ReadonlyArray<Recognisable> => {
  const calendar = businessCalendar(h.daysOff), inflation = inflationOf(h)
  // The mortgage's payments go by its own terms, whatever an item that stands for them says.
  const size = sizeOf(h, Days.addDays(last, recognisedThrough)), { mortgage } = h, { paidByMortgage } = schedulingFacts(h)
  const items = h.scheduling.items.filter(({ flow, id, isActive }) => isActive && !paidByMortgage.has(id) && (flow.kind === "transfer" ? flow.from : flow.account) === account).map((item): Recognisable => ({
    key: item.id, matchText: item.matchText,
    // Until a statement says what comes off it, pay is only roughly what the gross makes of it.
    isRough: isRoughlyMatched(item) || hasRoughPay(h, item) || comesFromBills(h, item),
    payments: paymentsNear(item, first, last, calendar, (payment) => size(item, payment)?.amount ?? scheduledAmount(item, payment.nominal, inflation))
  }))
  if (mortgage?.payFromAccountID !== account) return items
  const due = (schedule: typeof mortgage.paymentSchedule, amountOf: (on: { readonly nominal: Day; readonly actual: Day }) => Cents) =>
    occurrences(schedule, Days.addDays(first, -recognisedFrom), Days.addDays(last, recognisedThrough), calendar)
      .map((o) => ({ nominal: o.nominal, turn: o.turn, days: [o.actual], amount: Money.negate(amountOf(o)) }))
  return [
    ...items,
    // The amount in force on the day it's made, as the forecast has it.
    { key: mortgage.paymentRuleID, matchText: mortgage.paymentMatchText, isRough: false, payments: due(mortgage.paymentSchedule, ({ actual }) => paymentOn(mortgage, actual)?.amount ?? Money.zero) },
    ...mortgage.extras.map((x): Recognisable => ({ key: x.id, matchText: x.matchText, isRough: true, payments: due(x.schedule, ({ nominal }) => amountOn(x.amount, nominal)) }))
  ]
}

/** The deposits of a job that are for no payday. */
const forNoPayday = (rows: ReadonlyArray<RegisterRow>): ReadonlyArray<Deposit & { readonly item: ScheduledItemId }> =>
  rows.flatMap(({ account, amount, day, posting: { settles } }) => (settles && settles.nominal === undefined ? [{ account, amount, day, item: settles.item }] : []))

/** The scheduled payment a row that's here is, as far as what's expected now says. Undefined when it's none that's still open. */
export const whatItSettles = (h: Household, r: RegisterRow): Settles | undefined => {
  const others = register(h.ledger).filter((x) => x.row !== r.row && isImported(x.posting)), words = `${r.payee} ${r.memo}`
  const facts = others.flatMap((x) => x.posting.settles ?? [])
  const isPaid = (key: ScheduledItemId, { nominal, turn }: PaymentOn): boolean => turn <= facts.filter((s) => s.item === key && s.nominal === nominal).length
  const between = betweenPaydays(h, { account: r.account, amount: r.amount, day: r.day, words }, forNoPayday(others), isPaid)
  if (between) return between
  return recognise({ day: r.day, amount: r.amount, words }, recognisables(h, r.account, r.day, r.day), isPaid)
}

/** One that pays a bill to the cent was for what that charged, and a deposit that's what a pay statement left is made of its lines. Unless someone said what it was for. */
const itemised = (h: Household, entry: RecordedEntry, row: RowId, settles: Settles, id: Fresh["id"]): RecordedEntry => {
  const own = registerRows(entry).find((r) => r.row === row)!, { item, nominal } = settles, bill = statedOn(h, settles, own) ?? (nominal === undefined ? undefined : chargedOn(h, item, nominal))
  return !bill || own.isMove || !paysInFull(own.amount, bill.amount) || own.parts.some((p) => p.line) || own.posting.hasOwnLines ? entry
    : billedAs(entry, own.posting, { category: h.scheduling.items.find((i) => i.id === item)?.category, lines: asLines(bill.charges, id) })
}

/**
 * What someone typed in, as the scheduled payment it turns out to be, which then isn't expected any more. Only one of its own kind: a transfer
 * goes to the account the schedule says. It's filed like the scheduled one when nobody said where it goes.
 */
export const asScheduled = (h: Household, entry: RecordedEntry, { id }: Fresh): RecordedEntry => {
  const rows = registerRows(entry), r = rows[0]!, to = rows[1]?.account
  const flows = new Map(h.scheduling.items.map((i) => [i.id, i.flow])), isAlike = ({ key }: Recognisable): boolean => {
    const flow = flows.get(key)
    return flow !== undefined && (flow.kind === "transfer" ? entry.isMove && flow.to === to : !entry.isMove)
  }
  const all = register(h.ledger), words = `${r.payee} ${r.memo}`, done = all.flatMap((x) => x.posting.settles ?? []), isPaid = (key: ScheduledItemId, { nominal, turn }: PaymentOn): boolean => turn <= done.filter((s) => s.item === key && s.nominal === nominal).length
  const settles = betweenPaydays(h, { account: r.account, amount: r.amount, day: r.day, words }, forNoPayday(all), isPaid) ?? recognise({ day: r.day, amount: r.amount, words }, recognisables(h, r.account, r.day, r.day).filter(isAlike), isPaid)
  if (!settles) return entry
  const category = h.scheduling.items.find((i) => i.id === settles.item)?.category
  const isAsTyped = category === undefined || r.category !== undefined || r.parts.some((p) => p.category !== undefined), filed = isAsTyped || entry.isMove ? entry : refiled(entry, r.row, { category, isMove: false })
  // A move, such as a loan's payment, is filed on the side that left, as when it's marked as paid.
  const own = { settles, ...(!isAsTyped && entry.isMove ? { filedUnder: category } : {}) }
  return itemised(h, { ...filed, postings: filed.postings.map((p) => (p.to === "account" && p.row === r.row ? { ...p, ...own } : p)) }, r.row, settles, id)
}

/** What a scheduled item, the mortgage's payment or an extra one is known by on a statement. */
const matchTextOf = (h: Household, item: ScheduledItemId | undefined): ReadonlyArray<string> =>
  item === undefined ? [] : (h.mortgage?.paymentRuleID === item ? h.mortgage.paymentMatchText : h.mortgage?.extras.find((x) => x.id === item)?.matchText)
    ?? h.scheduling.items.find((i) => i.id === item)?.matchText ?? []

// ── All of a statement ──────────────────────────────────────────────────────────────────────────────────────────────

/** The entries for rows that aren't here yet, the oldest first. `saidHere` has the accounts that rows which are here were said to be moves with. */
export const statementEntries = (h: Household, rows: ReadonlyArray<NewRow>, { id }: Fresh, saidHere: ReadonlyMap<RowId, AccountId> = new Map()): StatementEntries => {
  if (rows.length === 0) return { added: [], revised: [], removed: [], matched: 0, needCategory: new Set(), replaced: 0 }
  const { categories } = h.ledger, { mortgage } = h, days = rows.map((r) => r.row.day), before = new Map(h.ledger.entries.flatMap((e) => (e.kind === "recorded" ? [[e.id, e] as const] : [])))
  /** Every entry this makes, changes or takes out, as it is so far. */
  const now = new Map<EntryId, RecordedEntry | undefined>()
  const entryOf = (entry: EntryId): RecordedEntry | undefined => (now.has(entry) ? now.get(entry) : before.get(entry))
  const typed = register(h.ledger).filter((r) => !isImported(r.posting))
  const pairs = typedInPairs(
    rows.map(({ account, row }) => ({ account: account.id, day: row.day, amount: row.amount, words: row.description })),
    typed.map((r) => ({ account: r.account, day: r.day, amount: r.amount, names: [r.payee, ...matchTextOf(h, r.posting.settles?.item)] })))
  const paired: ReadonlySet<RowId> = new Set([...pairs.values()].map((i) => typed[i]!.row)), replaced = new Set(paired)

  // What a statement showed counts as paid, and what a row of this one is for. What the app or a person recorded doesn't: the bank's copy is the real one.
  const paid = new Map<string, number>(), count = ({ item, nominal }: Settles) => {
    if (nominal !== undefined) paid.set(`${item}|${nominal}`, (paid.get(`${item}|${nominal}`) ?? 0) + 1)
  }
  const shown = register(h.ledger).filter((r) => isImported(r.posting) || replaced.has(r.row)), between = [...forNoPayday(shown)]
  for (const r of shown) if (r.posting.settles) count(r.posting.settles)

  const near = new Map([...new Set(rows.map((r) => r.account.id))].map((account) => [account, recognisables(h, account, days.reduce(Days.earliest), days.reduce(Days.latest))]))
  const isPaid = (key: ScheduledItemId, { nominal, turn }: PaymentOn): boolean => turn <= (paid.get(`${key}|${nominal}`) ?? 0)
  const matchedTo = ({ account, row }: NewRow, words: string): Settles | undefined => {
    const deposit = { account: account.id, amount: row.amount, day: row.day }, bonus = betweenPaydays(h, { ...deposit, words }, between, isPaid)
    if (bonus) between.push({ ...deposit, item: bonus.item })
    const found = bonus ?? recognise({ day: row.day, amount: row.amount, words }, near.get(account.id) ?? [], isPaid)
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
    const recorded = settles?.nominal === undefined || was?.posting.settles ? undefined
      : typed.find((r) => !replaced.has(r.row) && r.account === account.id && r.posting.settles?.item === settles.item && r.posting.settles.nominal === settles.nominal)
    if (recorded) replaced.add(recorded.row)
    const stood = was ?? recorded
    if (was && recorded) {
      // Two stood for it, so the other goes. A side of it that a bank has seen, or that another row here is for, stays.
      const other = entryOf(recorded.entry)!, side = accountPostings(other).find((p) => p.row !== recorded.row && (isImported(p) || paired.has(p.row)))
      now.set(recorded.entry, side ? withoutOtherSide(other, side) : undefined)
    }

    const item = settles && h.scheduling.items.find((x) => x.id === settles.item)
    const isExtra = settles !== undefined && mortgage?.extras.some((x) => x.id === settles.item), isRegular = settles !== undefined && settles.item === mortgage?.paymentRuleID
    // The statement's copy of something filed stays filed that way, whatever a rule says.
    const keeps = stood !== undefined && isFiled(stood)
    const isPlannedMove = item?.flow.kind === "transfer" || isExtra || isRegular, planned = item?.category ?? (isExtra ? categoryIn(categories, "extraMortgage") : isRegular ? categoryIn(categories, "mortgage") : undefined)
    // What it is by itself counts when neither a rule nor the schedule says.
    const byItself = filedBy || isPlannedMove || planned !== undefined ? undefined : row.filedAs
    const isMove = keeps ? stood.isMove : isDebtOfHome || (filedBy?.isTransfer ?? false) || isPlannedMove || byItself?.kind === "move"
    const category = filedBy?.categoryID ?? planned ?? (byItself?.kind === "category" ? byItself.category : undefined)
    const bank: BankFacts = { fingerprint, description, ...(balance === undefined ? {} : { balance }) }

    const stands = ((): { readonly entry: RecordedEntry; readonly row: RowId } => {
      if (stood) {
        const changed = withAmount(entryOf(stood.entry)!, stood, row.amount)
        // The side that stays where it was has the entry's place, and this one gets its own.
        if (changed.leaves) now.set(stood.entry, changed.leaves)
        const entry = changed.leaves ? { ...changed.entry, id: id() as EntryId } : changed.entry
        const posting = accountPostings(entry).find((p) => p.row === stood.row)!
        const told = asTheBankHas(entry, posting, { day, payee, memo: stood.memo || note }, { bank, ...(settles ? { settles } : {}) })
        if (keeps) return { entry: told, row: stood.row }
        return { entry: refiled(told, stood.row, { category, isMove }), row: stood.row }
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
    const base = settles === undefined ? stands : { ...stands, entry: itemised(h, stands.entry, stands.row, settles, id) }
    const needsReview = !isFiled(registerRows(base.entry).find((r) => r.row === base.row)!)
    // What a rule filed waits for a look, unless a person had filed it or it was settled when it was scheduled.
    const awaitingReview = !needsReview && filedBy !== undefined && settles === undefined && !isDebtOfHome && !keeps
    now.set(base.entry.id, {
      ...base.entry,
      postings: base.entry.postings.map((p) => {
        if (p.to !== "account" || p.row !== base.row) return p
        const { awaitingReview: _, needsReview: __, recordedAt, ...posting } = p
        return { ...posting, ...(recordedAt === undefined || given.isInBalance ? {} : { recordedAt }), ...(needsReview ? { needsReview } : {}), ...(awaitingReview ? { awaitingReview } : {}) }
      })
    })
    return { entry: base.entry.id, row: base.row, isMatched: settles !== undefined }
  })

  const said = new Map([...saidHere, ...made.flatMap((m, i) => { const other = rows[i]!.row.otherAccount; return other === undefined ? [] : [[m.row, other] as const] })])
  joinTransfers(h, before, now, new Set(made.map((m) => m.row)), said, days)
  splitPayments(h, now, id)

  const changed = [...now].filter(([entry]) => before.has(entry))
  const needing = new Set([...now.values()].flatMap((e) => (e ? accountPostings(e).filter((p) => p.needsReview).map((p) => p.row) : [])))
  return {
    added: [...now].flatMap(([entry, e]) => (e && !before.has(entry) ? [e] : [])),
    revised: changed.flatMap(([, e]) => (e ? [e] : [])), removed: changed.flatMap(([entry, e]) => (e ? [] : [entry])),
    matched: made.filter((m) => m.isMatched).length, needCategory: new Set(made.flatMap((m) => (needing.has(m.row) ? [m.row] : []))), replaced: replaced.size
  }
}

/** The mortgage's payments that are here, split by what the mortgage says now. Undefined when that changes none. */
export const splitAgain = (h: Household, { id }: Fresh): HouseholdCommand | undefined => {
  const now: Working = new Map()
  splitPayments(h, now, id)
  return revising(now, id)
}

/** Every entry that's changed, as it is now, or undefined for one that goes. */
type Working = Map<EntryId, RecordedEntry | undefined>

/** What's here already, as it's now said to be. */
const revising = (now: Working, id: Fresh["id"]): HouseholdCommand | undefined => {
  const revised = [...now.values()].flatMap((e) => e ?? []), removed = [...now].flatMap(([entry, e]) => (e ? [] : [entry]))
  // One for each account an entry was in, and is in now: two at the most.
  const adjustments = Array.from({ length: 4 * now.size }, () => id() as EntryId)
  return now.size === 0 ? undefined : { domain: "ledger", command: { kind: "recordStatement", added: [], revised, removed, adjustments } }
}

export interface TiedPayments { readonly command: HouseholdCommand; readonly count: number }
/**
 * Says of what's here already that it's the mortgage's regular payments: for exactly what's paid, near a day it was due, and by its words
 * when those are known. Each becomes a move to the mortgage, split into what it's made of. Lines that someone wrote stay.
 */
export const tiedToMortgage = (h: Household, { id }: Fresh): TiedPayments | undefined => {
  const { ledger: { categories, entries }, mortgage } = h
  if (!mortgage) return undefined
  const { accountID, matchText, payer, rule } = { ...mortgage, matchText: mortgage.paymentMatchText.filter((t) => t !== ""), payer: mortgage.payFromAccountID, rule: mortgage.paymentRuleID }
  const before = new Map(entries.flatMap((e) => (e.kind === "recorded" ? [[e.id, e] as const] : [])))
  const staysHome = (r: RegisterRow): boolean => accountPostings(before.get(r.entry)!).every((p) => p.account === payer || p.account === accountID)
  const open = register(h.ledger).filter((r) =>
    r.account === payer && r.amount < 0 && !r.posting.settles && -r.amount === paymentOn(mortgage, r.day)?.amount && staysHome(r) && (matchText.length === 0 || isIn(`${r.payee} ${r.memo}`, matchText))
  ).toSorted((a, b) => a.day - b.day)
  const days = open.map((r) => r.day), first = days[0], last = days.at(-1), within = matchText.length === 0 ? withoutWords : recognisedThrough
  if (first === undefined || last === undefined) return undefined
  const due = answered(days, occurrences(mortgage.paymentSchedule, Days.addDays(first, -within), Days.addDays(last, within), businessCalendar(h.daysOff)), within)
  const now: Working = new Map(), tied = open.filter((_, i) => due[i])
  open.forEach((r, i) => {
    const nominal = due[i]?.nominal, was = before.get(r.entry)!
    if (nominal === undefined) return
    const isTheirs = r.parts.some((p) => p.line && !p.line.workedOut)
    const filed = accountPostings(was).length > 1 ? was : isTheirs ? madeUpOf(was, r.row, r.parts, true) : refiled(was, r.row, { category: categoryIn(categories, "mortgage"), isMove: true })
    now.set(r.entry, { ...filed, postings: filed.postings.map((p) => {
      if (p.to !== "account" || p.row !== r.row) return p
      const { awaitingReview: _, needsReview: __, ...posting } = p
      return { ...posting, settles: { item: rule, nominal } }
    }) })
  })
  joinTransfers(h, before, now, new Set(tied.map((r) => r.row)), new Map(), days)
  splitPayments(h, now, id)
  const command = revising(now, id)
  return command && { command, count: tied.length }
}

/** A row that's here, and is a move now. */
export interface MovedRow {
  readonly row: RowId
  readonly day: Day
}
/** What's changed so far, with the rows that became moves joined to their other sides. `said` is as for a statement's. */
export const withMovesJoined = (h: Household, changed: ReadonlyMap<EntryId, RecordedEntry | undefined>, moved: ReadonlyArray<MovedRow>, said: ReadonlyMap<RowId, AccountId>): ReadonlyMap<EntryId, RecordedEntry | undefined> => {
  if (moved.length === 0) return changed
  const before = new Map(h.ledger.entries.flatMap((e) => (e.kind === "recorded" ? [[e.id, e] as const] : []))), now: Working = new Map(changed)
  joinTransfers(h, before, now, new Set(moved.map((m) => m.row)), said, moved.map((m) => m.day))
  return now
}

/**
 * A transfer's two sides, whichever a bank showed first, become one move. For a scheduled one that's the row that stands for
 * it, and the same amount into the account it goes to within a few days; for another, two of which one was said to be with the
 * other's account (`said`, by row), or else two that fit only each other. Only what's
 * between accounts already, or not filed yet: one that was given a category keeps it.
 */
const joinTransfers = (h: Household, before: ReadonlyMap<EntryId, RecordedEntry>, now: Working, fresh: ReadonlySet<RowId>, said: ReadonlyMap<RowId, AccountId>, days: ReadonlyArray<Day>): void => {
  const { mortgage } = h
  // The mortgage's payments go to its own account, by terms that aren't on the schedule.
  const goesTo = new Map<ScheduledItemId, AccountId>([
    ...h.scheduling.items.flatMap(({ flow, id }) => (flow.kind === "transfer" && flow.to !== undefined ? [[id, flow.to] as const] : [])),
    ...(mortgage ? [mortgage.paymentRuleID, ...mortgage.extras.map((x) => x.id)].map((id) => [id, mortgage.accountID] as const) : [])
  ])
  const from = Days.addDays(days.reduce(Days.earliest), -2 * clearsWithin), through = Days.addDays(days.reduce(Days.latest), 2 * clearsWithin)
  const alone = [...new Set([...before.keys(), ...now.keys()])].flatMap((id) => {
    const e = now.has(id) ? now.get(id) : before.get(id), own = e ? registerRows(e) : []
    return e && own.length === 1 && own[0]!.day >= from && own[0]!.day <= through ? [{ entry: e, r: own[0]! }] : []
  })
  const used = new Set<EntryId>(), take = (side: EntryId) => {
    used.add(side)
    if (before.has(side)) now.set(side, undefined)
    else now.delete(side)
  }
  // One that a person recorded, both sides at once, after a bank had shown one of them: that one takes the recorded one's place.
  for (const e of [...now.values()]) {
    const own = e ? registerRows(e) : [], seen = own.find((r) => fresh.has(r.row)), other = own.find((r) => r !== seen)
    if (!e || !seen || !other || isImported(other.posting)) continue
    const side = otherSideOf(seen, alone.filter((x) => x.r.account === other.account && isImported(x.r.posting) && !used.has(x.entry.id)), other.amount)
    if (!side) continue
    now.set(e.id, withTheBanksSide(e, other.posting, side))
    take(side.entry.id)
  }
  for (const { entry, r } of alone.filter(({ r }) => r.isMove && r.amount < 0 && goesTo.has(r.posting.settles?.item as ScheduledItemId)).toSorted((a, b) => a.r.day - b.r.day)) {
    const to = goesTo.get(r.posting.settles!.item), side = otherSideOf(r, alone.filter((x) => x.r.account === to && !used.has(x.entry.id)))
    if (!side || !(fresh.has(r.row) || fresh.has(side.r.row))) continue
    now.set(entry.id, joined(entry, side.entry))
    take(side.entry.id)
  }
  // Two that are moves by themselves and no schedule's: the ones said to be with each other's account first, then those where there's nothing else that either could be the other side of.
  const loose = alone.filter(({ entry, r }) => !used.has(entry.id) && r.isMove && isImported(r.posting) && !r.posting.settles)
  const isSaid = (one: RegisterRow, other: RegisterRow): boolean => said.get(one.row) === other.account
  const isSaidOtherwise = (one: RegisterRow, other: RegisterRow): boolean => said.has(one.row) && !isSaid(one, other)
  const couldBe = (one: RegisterRow) => loose.filter(({ entry, r }) => !used.has(entry.id) && r.account !== one.account && r.amount === -one.amount && Math.abs(r.day - one.day) <= clearsWithin
    && !isSaidOtherwise(one, r) && !isSaidOtherwise(r, one))
  for (const { entry, r } of loose.filter((x) => x.r.amount < 0 && x.r.category === undefined)) {
    const [side] = couldBe(r).filter((x) => x.r.category === undefined && (isSaid(r, x.r) || isSaid(x.r, r))).toSorted((a, b) => Math.abs(a.r.day - r.day) - Math.abs(b.r.day - r.day))
    if (!side) continue
    now.set(entry.id, joined(entry, side.entry))
    take(side.entry.id)
    used.add(entry.id)
  }
  for (const { entry, r } of loose.filter((x) => x.r.amount < 0 && !used.has(x.entry.id))) {
    const [side, ...others] = couldBe(r)
    if (!side || others.length > 0 || couldBe(side.r).length > 1 || side.r.category !== undefined || !(fresh.has(r.row) || fresh.has(side.r.row))) continue
    now.set(entry.id, joined(entry, side.entry))
    take(side.entry.id)
  }
}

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
    if (!lines.every((p) => p.line!.workedOut && (p.category === undefined || roles.has(p.category)))) continue
    const made = split({ nominal, turn, amount: Money.negate(r.amount), day: r.day })
    if (!made) continue
    const parts = madeOf({ split: made }, ledger.categories).map(({ amount, category, line }): RowPart => (
      { amount, ...under(category), line: { ...line, id: lines.find((p) => p.line!.name === line.name)?.line!.id ?? id() as LineId } }))
    if (JSON.stringify(parts.map((p) => [p.amount, p.category])) === JSON.stringify(r.parts.map((p) => [p.amount, p.category]))) continue
    now.set(r.entry, madeUpOf(byId.get(r.entry)!, r.row, parts))
  }
}
