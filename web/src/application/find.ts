import type { Household } from "../contexts/household/index.ts"
import { categoryPath, findAccount, type Ledger, lineage, register, type RegisterRow, type RowPart } from "../contexts/ledger/index.ts"
import { type Cents, type Day, Days, type EntryId, Money, remembered, type RowId } from "../shared-kernel/index.ts"

/*
 * Finds recorded transactions, in any account. Every word typed has to be in one somewhere: in its own words, its
 * amount, its account, its month or what it was for.
 */

/** A word that's looked for, and the amount it may also be: exactly, or any from so many whole dollars. */
export interface Sought {
  readonly text: string
  readonly amount?: { readonly exact: Cents } | { readonly dollars: number } | undefined
}

export interface Found {
  readonly row: RowId
  readonly day: Day
  readonly payee: string
  readonly amount: Cents
  /** "Rewards Visa · Food › Groceries · a note" */
  readonly detail: string
  /** What was found of it, such as a receipt's line, when it isn't all of it. */
  readonly line: { readonly name: string; readonly amount: Cents } | undefined
}

/** Marks on letters that are read the same without them. In other scripts, such as Japanese, they make it another letter. */
const accents = /(?<=[\p{Script=Latin}\p{Script=Greek}\p{Script=Cyrillic}]\p{M}*)\p{M}/gu
/** Lower case and without accents, so "Café" and "CAFE" are both "cafe". A sigma that ends a word is written another way, and is the same letter. */
export const fold = (text: string): string => text.normalize("NFD").replace(accents, "").normalize("NFC").toLowerCase().replaceAll("ς", "σ")

/** Whether every word typed is somewhere in the name, whatever its capitals and accents. Nothing typed is in every name. */
export const isNamed = (name: string, typed: string): boolean => fold(typed).split(/\s+/).every((w) => fold(name).includes(w))

const wordsOf = (text: string): ReadonlyArray<string> => text.split(/[^\p{L}\p{N}]+/u).filter((w) => w !== "")
/** Whether a word of the name starts with what's typed: "gas" is in "Gas & parking", and "ate" isn't in "Water". With a sign in it they're its words in a row, as in "gas/park": "h&r" isn't in "Home › Repairs". Takes folded words. */
export const startsIn = (name: string, typed: string): boolean => {
  const sought = wordsOf(typed), words = wordsOf(name)
  return sought.length === 0 ? typed !== "" && name.includes(typed) : words.some((_, i) => sought.every((s, j) => (j === sought.length - 1 ? words[i + j]?.startsWith(s) : words[i + j] === s)))
}

// ── Months ──────────────────────────────────────────────────────────────────────────────────────────────────────────

/** A month, a year, or a month of any year. */
export interface When {
  readonly year?: number | undefined
  readonly month?: number | undefined
}
/** A word that's typed, or the words of a month: a "November" or a "2026" by itself may as well be part of a name. */
export interface Asked extends Sought {
  readonly when?: When
  /** It's a month of one year, and nothing else. */
  readonly isMonth: boolean
}

const wholeNames = Array.from({ length: 12 }, (_, i) => fold(Days.monthName(Days.day(2026, i + 1, 1))))
const monthIn = (word: string): number | undefined => {
  const name = word.replace(/[.,]$/, ""), at = name.length < 3 ? -1 : wholeNames.findIndex((n) => n.startsWith(name) || (n === "september" && name === "sept"))
  return at < 0 ? undefined : at + 1
}
const yearIn = (word: string): number | undefined => (/^(19|20)\d\d$/.test(word) ? Number(word) : undefined)

/** The words typed, with a month and its year as one: "nov 2026", "2026 November" and "2026-11". */
export const readAsked = (words: ReadonlyArray<Sought>): ReadonlyArray<Asked> =>
  // Alone it's an amount, as any number is.
  words.length === 1 && yearIn(words[0]!.text) !== undefined ? words.map((w) => ({ ...w, isMonth: false })) : words.map((w) => ({ ...w, text: fold(w.text) })).reduce<ReadonlyArray<Asked>>((so, w) => {
    const last = so.at(-1), lone = (x: Sought): When => ({ month: monthIn(x.text), year: yearIn(x.text) }), now = lone(w), before: When = last && !last.isMonth ? lone(last) : {}
    const month = now.month ?? before.month, year = now.year ?? before.year
    if (last && month !== undefined && year !== undefined && (now.month === undefined) !== (before.month === undefined)) {
      return [...so.slice(0, -1), { text: `${last.text} ${w.text}`, when: { month, year }, isMonth: true }]
    }
    const [, y, m] = /^((?:19|20)\d\d)-(0?[1-9]|1[0-2])$/.exec(w.text) ?? []
    if (y && m) return [...so, { text: w.text, when: { month: Number(m), year: Number(y) }, isMonth: true }]
    // A short one is likelier the start of a name: "mar" is on the way to "market".
    const when = now.year !== undefined ? { year: now.year } : now.month !== undefined && w.text !== "may" && w.text === wholeNames[now.month - 1] ? { month: now.month } : undefined
    return [...so, { ...w, isMonth: false, ...(when ? { when } : {}) }]
  }, [])

const isThen = ({ when }: Asked, day: Day): boolean => {
  if (!when) return false
  const { month, year } = Days.civil(day)
  return (when.month === undefined || when.month === month) && (when.year === undefined || when.year === year)
}

// ── Transactions ────────────────────────────────────────────────────────────────────────────────────────────────────

/** What there is to find in each, latest first. Within a day the one recorded last comes first. */
const texts = remembered((ledger: Ledger) => register(ledger).map((row, i) => ({
  row, i, own: fold([row.payee, row.memo, row.posting.bank?.description ?? ""].join("\n")),
  lines: row.parts.flatMap((part) => (part.line ? [{ part, text: fold(part.line.name) }] : []))
})).toSorted((a, b) => b.row.day - a.row.day || b.i - a.i))

const isAmount = ({ amount: sought }: Sought, amount: Cents): boolean =>
  sought !== undefined && ("exact" in sought ? Math.abs(amount) === sought.exact : Math.trunc(Math.abs(amount) / 100) === sought.dollars)

export const mostFound = 200

interface Hit {
  readonly row: RegisterRow
  /** What was found of it. All of it without. */
  readonly parts?: ReadonlyArray<RowPart>
}
/** How many, and what came in and went out with them. */
export interface Tally {
  readonly count: number
  readonly moneyIn: Cents
  readonly moneyOut: Cents
}

const amountOf = ({ parts, row }: Hit): Cents => (parts ? Money.sum(parts.map((p) => p.amount)) : row.amount)
/** The money the way Cash flow adds it up: what has happened, with a move between accounts as neither in nor out. */
const tallyOf = (hits: ReadonlyArray<Hit>, sent: ReadonlySet<EntryId>, isNarrowed: boolean, today: Day): Tally => {
  // A loan's payment has a category, so looked for by name it's spending. It's counted where it was paid, and not where it arrived.
  const isCounted = ({ row }: Hit): boolean => row.day <= today && (!row.isMove || (isNarrowed && row.parts.some((p) => p.category !== undefined) && (row.amount < 0 || !sent.has(row.entry))))
  const real = hits.filter(isCounted).map(amountOf)
  return { count: hits.length, moneyIn: Money.sum(real.filter((a) => a > 0)), moneyOut: Money.negate(Money.sum(real.filter((a) => a < 0))) }
}

interface Findings {
  readonly tally: Tally
  readonly found: ReadonlyArray<Found>
}

export const find = (h: Household, words: ReadonlyArray<Sought>, today: Day): Findings => {
  const read = readAsked(words), { found, tally } = findings(h, read, today)
  // "May 2026" may be someone called May as well, and 2,026 an amount.
  return tally.count > 0 || !read.some((w) => w.isMonth) ? { found, tally } : findings(h, words.map((w) => ({ ...w, text: fold(w.text), isMonth: false })), today)
}

const findings = (h: Household, asked: ReadonlyArray<Asked>, today: Day): Findings => {
  const { categories } = h.ledger, path = categoryPath(categories), up = lineage(categories)
  if (asked.length === 0) return { tally: tallyOf([], new Set(), false, today), found: [] }
  // A letter or a sign by itself names nothing, but the sign in "gas & parking" is part of it.
  const canName = ({ text }: Asked) => text.length > 1 || (asked.length > 1 && wordsOf(text).length === 0)
  // Worked out once for each word, and not for every transaction.
  const all = asked.map((w) => ({
    ...w, accounts: new Set(h.ledger.accounts.filter((a) => canName(w) && startsIn(fold(a.name), w.text)).map((a) => a.id)),
    under: new Set(categories.filter((c) => canName(w) && startsIn(fold(path(c.id)), w.text)).map((c) => c.id))
  }))
  const hitsOf = (wanted: typeof all) => ({ lines, own, row }: ReturnType<typeof texts>[number]): ReadonlyArray<Hit> => {
    // A category that only some of it is filed under finds those parts, also when its name is in the payee or the note.
    const isSome = (w: typeof all[number]) => { const some = row.parts.filter((p) => p.category !== undefined && w.under.has(p.category)).length; return some > 0 && some < row.parts.length }
    // The words that the payment as a whole hasn't are in some of its parts.
    const inParts = wanted.filter((w) => !(isThen(w, row.day) || w.accounts.has(row.account) || (!w.isMonth && (isAmount(w, row.amount) || (own.includes(w.text) && !isSome(w))))))
    if (inParts.length === 0) return [{ row }]
    if (inParts.some((w) => w.isMonth)) return []
    const isLine = (w: Sought, p: RowPart): boolean => lines.some((l) => l.part === p && (l.text.includes(w.text) || isAmount(w, p.amount)))
    const each = inParts.map((w) => row.parts.filter((p) => isLine(w, p) || (p.category !== undefined && w.under.has(p.category))))
    if (each.some((some) => some.length === 0)) return []
    const both = row.parts.filter((p) => each.every((some) => some.includes(p))), parts = both.length > 0 ? both : each[0]!.slice(0, 1)
    return [parts.length === row.parts.length && !parts.some((p) => inParts.some((w) => isLine(w, p))) ? { row } : { row, parts }]
  }
  const hits = texts(h.ledger).flatMap(hitsOf(all))
  // A move may leave in one month and arrive in the next: it's counted where it left, whenever that was.
  const sent = new Set(texts(h.ledger).filter(({ row }) => row.isMove && row.amount < 0).flatMap(hitsOf(all.filter((w) => !w.when))).map(({ row }) => row.entry))
  const under = ({ category, isMove, parts }: RegisterRow, some?: ReadonlyArray<RowPart>): string => {
    const only = some ? some[0]?.category : category ?? (parts.length === 1 ? parts[0]?.category : undefined)
    if (isMove && only === undefined) return "Transfer"
    if (some || parts.length < 2) return only === undefined ? "No category" : path(only) || "No category"
    return [...new Set(parts.map((p) => (p.category === undefined ? undefined : up(p.category)[0]?.name) ?? "No category"))].join(", ")
  }
  return {
    // An account and a month are where to look. Anything else narrows it down, as Cash flow's filters do.
    tally: tallyOf(hits, sent, all.some((w) => !w.when && (w.accounts.size === 0 || w.under.size > 0)), today),
    found: hits.slice(0, mostFound).map(({ parts, row }) => ({
      row: row.row, day: row.day, payee: row.payee, amount: row.amount,
      detail: [findAccount(h.ledger, row.account)?.name ?? "An account that's gone", under(row, parts), row.memo].filter((w) => w).join(" · "),
      line: parts && { name: parts.length === 1 && parts[0]!.line ? parts[0]!.line.name : `${parts.length} of ${row.parts.length} parts`, amount: amountOf({ row, parts }) }
    }))
  }
}

/** "$1,203.44 out", "$20.00 in and $5.00 out", or nothing where money only moved. */
export const moneyWords = ({ moneyIn, moneyOut }: Omit<Tally, "count">): string =>
  [moneyIn > 0 && `${Money.formatMoney(moneyIn)} in`, moneyOut > 0 && `${Money.formatMoney(moneyOut)} out`].filter((w) => w).join(" and ")
const counted = (count: number): string => `${count.toLocaleString("en")} transaction${count === 1 ? "" : "s"}`
/** "12 transactions, $214.10 out, newest first" */
export const foundWords = (tally: Tally): string => {
  const { count } = tally, money = moneyWords(tally)
  return count > mostFound
    ? `The newest ${mostFound} of ${counted(count)}${money && `. All of them: ${money}`}. Type more to narrow it down.`
    : `${counted(count)}${money && `, ${money}`}, newest first`
}
export const nothingTyped =
  `Type a payee, a category, an account, a month like Nov 2026 or a screen. An amount like 42.17 works too, and 42 finds any from ${Money.formatMoney(Money.cents(4200))} to ${Money.formatMoney(Money.cents(4299))}.`
