import { type AccountId, type Cents, type Day, Days, Money, type RowId } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import { type Account, clearsWithin, isCash, isFiled, type RegisterRow } from "../ledger/index.ts"
import { type Flow, isIn, timesAYear } from "../scheduling/index.ts"
import { fitted } from "./fitting.ts"
import { matchTextFor, nameOf, steadyWords } from "./payee-words.ts"
import { type RegularItem, yearly } from "./regular-item.ts"

/*
 * What repeats. A payee is regular when its dates keep to a schedule that can be scheduled, and it still went on when the account's rows
 * end. Shopping that happens often but on no particular day isn't.
 */

export interface Searched {
  readonly accounts: ReadonlyArray<Account>
  /** Everything that's recorded. */
  readonly rows: ReadonlyArray<RegisterRow>
  /** Rows a scheduled item stands for, tied to it or not. */
  readonly spokenFor: ReadonlySet<RowId>
  /** Where the mortgage is paid from, and what that's known by: it has its own place. */
  readonly mortgage: { readonly account: AccountId; readonly matchText: ReadonlyArray<string> } | undefined
  readonly calendar: BusinessCalendar
}

type Rows = ReadonlyArray<RegisterRow>
const byText = (a: string, b: string): number => (a < b ? -1 : a > b ? 1 : 0)
const byDay = (a: RegisterRow, b: RegisterRow): number => a.day - b.day || byText(a.row, b.row)

/**
 * For each row that's one side of a move between accounts, its other side: of the same entry, or the same amount the other way within a few days. One
 * that was given a category isn't: rent and a pension can be as much as each other.
 */
export const otherSides = (rows: Rows): ReadonlyMap<RowId, RegisterRow> => {
  const sides = new Map<RowId, RegisterRow>(), pair = (a: RegisterRow, b: RegisterRow) => void sides.set(a.row, b).set(b.row, a)
  for (const [a, b] of Map.groupBy(rows, (r) => r.entry).values()) if (a && b) pair(a, b)
  const couldBe = rows.filter((r) => !sides.has(r.row) && (r.isMove || !isFiled(r))), arriving = Map.groupBy(couldBe.filter((r) => r.amount > 0), (r) => r.amount as number)
  for (const left of couldBe.filter((r) => r.amount < 0).toSorted(byDay)) {
    const away = (r: RegisterRow) => Math.abs(r.day - left.day)
    const [side] = (arriving.get(-left.amount) ?? []).filter((r) => r.account !== left.account && !sides.has(r.row) && away(r) <= clearsWithin).toSorted((a, b) => away(a) - away(b) || byDay(a, b))
    if (side) pair(left, side)
  }
  return sides
}

/** What most of them are, with how many. As common as another: the one that sorts last. */
const commonest = <T extends string>(values: ReadonlyArray<T | undefined>): { readonly value: T; readonly count: number } | undefined => {
  const [most] = [...Map.groupBy(values.filter((v) => v !== undefined), (v) => v)].toSorted(([a, x], [b, y]) => y.length - x.length || byText(b, a))
  return most && { value: most[0], count: most[1].length }
}

/**
 * What it comes to each time. Settled is an amount that holds from one time to the next: the same every time, or a price that changed and
 * stayed changed. The first of all may stand alone, for part of a month. Anything else varies.
 */
const amountOf = (rows: Rows): { readonly amount: Cents; readonly varies: boolean } => {
  const holds = rows.reduce<ReadonlyArray<number>>((runs, r, i) => (i > 0 && r.amount === rows[i - 1]!.amount ? runs.with(-1, runs.at(-1)! + 1) : [...runs, 1]), [])
  const varies = !holds.slice(1).every((n) => n >= 2), recent = rows.slice(-6).map((r) => Math.abs(r.amount))
  return { varies, amount: Money.cents(varies ? recent.toSorted((a, b) => a - b)[Math.trunc(recent.length / 2)]! : recent.at(-1)!) }
}

const saysPayment = /payment|paiement|pymt/i
/** Money in on a card that its statement calls a payment. A refund isn't one. */
export const isCardPayment = ({ amount, memo, payee }: Pick<RegisterRow, "amount" | "memo" | "payee">): boolean => amount > 0 && saysPayment.test(`${payee} ${memo}`)

interface Group {
  readonly account: AccountId
  readonly isIncome: boolean
  /** Tells it apart from every other that's found. */
  readonly key: string
}

const finder = ({ accounts, calendar, rows }: Searched, sides: ReadonlyMap<RowId, RegisterRow>) => {
  const kinds = new Map(accounts.map((a) => [a.id, a])), ends = new Map<AccountId, Day>()
  for (const r of rows) ends.set(r.account, Days.latest(ends.get(r.account) ?? r.day, r.day))
  const isLookedThrough = (id: AccountId): boolean => {
    const a = kinds.get(id)
    return a !== undefined && (isCash(a) || a.kind === "creditCard")
  }

  const flowOf = (some: Rows, { account, isIncome }: Group): Flow | undefined => {
    const most = commonest(some.map((r) => sides.get(r.row)?.account)), to = most && most.count * 5 >= some.length * 3 ? most.value : undefined
    if (to !== undefined) {
      // The side it arrives on is the same transfer seen again. How a card is paid, the card itself says.
      return isIncome || kinds.get(to)?.kind === "creditCard" ? undefined : { kind: "transfer", from: account, to }
    }
    // Marked as moves, with no other account to show for it: nothing to schedule them to.
    return !isLookedThrough(account) || some.filter((r) => r.isMove).length * 2 > some.length ? undefined : { kind: isIncome ? "income" : "expense", account }
  }

  /** One payee's rows as an item, if they keep to a schedule. */
  const itemIn = (some: Rows, group: Group): RegularItem | undefined => {
    const last = some.at(-1), end = ends.get(group.account)
    if (!last || end === undefined) return undefined
    const { amount, varies } = amountOf(some), flow = flowOf(some, group)
    // Twice isn't much to go on: both have to be the same amount.
    if (!flow || (some.length < 3 && varies)) return undefined
    const schedule = fitted(some.map((r) => r.day), group.isIncome, calendar)
    if (!schedule || end - last.day > Math.trunc(Math.trunc(365 / (timesAYear(schedule) ?? 1)) * 3 / 2) + 5) return undefined
    const filed = commonest(some.map((r) => r.category)), text = matchTextFor(some.map((r) => r.payee), flow.kind === "transfer")
    return {
      key: group.key, name: nameOf(last.payee), flow, amount, varies, schedule, matchText: text === undefined ? [] : [text],
      category: flow.kind !== "transfer" && filed && filed.count * 2 > some.length ? filed.value : undefined, rows: some.map((r) => r.row)
    }
  }

  /**
   * One payee can be several things at once, each with its own amount and day. Amounts seen three times or more whose dates run alongside
   * each other are tried on their own. Ones that follow each other are a price that changed, so those are tried whole.
   */
  const byAmount = (some: Rows, group: Group): ReadonlyArray<RegularItem> => {
    const steady = [...Map.groupBy(some, (r) => r.amount as number)].filter(([, same]) => same.length >= 3).toSorted(([a], [b]) => a - b).map(([, same]) => same)
    const isAlongside = steady.some((a, i) => steady.slice(i + 1).some((b) => a[0]!.day <= b.at(-1)!.day && b[0]!.day <= a.at(-1)!.day))
    const whole = isAlongside ? undefined : itemIn(some, group)
    if (whole) return [whole]
    const apart = steady.filter((same) => same.length < some.length).flatMap((same) => itemIn(same, { ...group, key: `${group.key}|${same[0]!.amount}` }) ?? [])
    const used = new Set(apart.flatMap((x) => x.rows)), rest = some.filter((r) => !used.has(r.row))
    const left = rest.length >= 2 && (rest.length < some.length || isAlongside) ? itemIn(rest, rest.length === some.length ? group : { ...group, key: `${group.key}|rest` }) : undefined
    return left ? [...apart, left] : apart
  }

  /** Two of the same, such as a subscription each for two people, are charged the same on one day: the second of each such pair goes in its own set. */
  const items = (some: Rows, group: Group): ReadonlyArray<RegularItem> => {
    const seen = new Map<string, number>(), sets: Array<Array<RegisterRow>> = []
    for (const r of some) {
      const same = `${r.day}|${r.amount}`, n = seen.get(same) ?? 0
      seen.set(same, n + 1)
      ;(sets[n] ??= []).push(r)
    }
    return sets.flatMap((set, n) => (set.length >= 2 ? byAmount(set, n === 0 ? group : { ...group, key: `${group.key}|${n + 1}` }) : []))
  }
  return { isLookedThrough, items }
}

/**
 * The rows without another side that pay a card all the same: the payee is one that pays it, and the card's own rows start later or end
 * sooner than this. How a card is paid, the card itself says, so these aren't an expense of their own.
 */
const paysCardUnseen = (rows: Rows, sides: ReadonlyMap<RowId, RegisterRow>, isCard: (id: AccountId) => boolean) => {
  const spans = new Map([...Map.groupBy(rows.filter((r) => isCard(r.account)), (r) => r.account)].map(([card, its]) => [card, { from: its.map((r) => r.day).reduce(Days.earliest), to: its.map((r) => r.day).reduce(Days.latest) }]))
  return (some: Rows): ReadonlySet<RowId> => {
    const paid = new Set(some.flatMap((r) => {
      const side = r.amount < 0 ? sides.get(r.row) : undefined
      return side && isCard(side.account) && (side.entry === r.entry || isCardPayment(side)) ? [spans.get(side.account)!] : []
    }))
    return new Set(some.filter((r) => r.amount < 0 && !sides.has(r.row) && [...paid].some(({ from, to }) => r.day < from || r.day + clearsWithin > to)).map((r) => r.row))
  }
}

/** What repeats and isn't scheduled. Income first, then by what it comes to in a year, the most first. */
export const findRegular = (searched: Searched): ReadonlyArray<RegularItem> => {
  const { accounts, mortgage, rows, spokenFor } = searched, sides = otherSides(rows), { isLookedThrough, items } = finder(searched, sides)
  const isCard = (id: AccountId): boolean => accounts.some((a) => a.id === id && a.kind === "creditCard")
  const isOpen = (r: RegisterRow): boolean => !r.posting.settles && !spokenFor.has(r.row)
  const groups = Map.groupBy(rows.filter((r) => {
    if (!isOpen(r) || r.amount === 0) return false
    // How a card is paid, the card itself says, also when the account it was paid from isn't here.
    if (isCard(r.account) && isCardPayment(r)) return false
    // From another account, such as an investment, only money that moved out into one of these. Its side stands for the move, unless what arrives is scheduled already.
    const side = sides.get(r.row)
    if (r.amount < 0 && side && !isOpen(side)) return false
    return isLookedThrough(r.account) || (r.amount < 0 && side !== undefined && isLookedThrough(side.account))
  }), (r) => `${r.account}|${r.amount > 0 ? "in" : "out"}|${steadyWords(r.payee).join(" ")}`)

  const unseen = paysCardUnseen(rows, sides, isCard)
  const found = [...groups].flatMap(([key, unsorted]): ReadonlyArray<RegularItem> => {
    const paysCard = unseen(unsorted), some = unsorted.filter((r) => !paysCard.has(r.row)).toSorted(byDay), last = some.at(-1)
    if (!last) return []
    const words = steadyWords(last.payee), { account } = last, isIncome = last.amount > 0, group: Group = { account, isIncome, key }
    if (some.length < 2 || words.length === 0) return []
    if (!isIncome && mortgage?.account === account && isIn(last.payee, mortgage.matchText)) return []
    // The forecast works out the interest of an account with a rate.
    if (isIncome && words.join(" ").includes("interest") && accounts.find((a) => a.id === account)?.rates?.expected !== undefined) return []
    // The same words can be money moved to two of the accounts, told apart only by a number: each is tried on its own.
    const to = [...Map.groupBy(some, (r) => sides.get(r.row)?.account)].filter(([side, part]) => side !== undefined && part.length >= 2).toSorted(([a = ""], [b = ""]) => byText(a, b))
    if (to.length < 2) return items(some, group)
    const rest = some.filter((r) => !to.some(([side]) => side === sides.get(r.row)?.account))
    return [...to.flatMap(([side, part]) => items(part, { ...group, key: `${key}|to ${side}` })), ...(rest.length >= 2 ? items(rest, group) : [])]
  })
  return found.toSorted((a, b) => Number(b.flow.kind === "income") - Number(a.flow.kind === "income") || yearly(b) - yearly(a) || byText(a.key, b.key))
}
