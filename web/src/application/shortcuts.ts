import type { Household } from "../contexts/household/index.ts"
import { categoryPath } from "../contexts/ledger/index.ts"
import { type Day, Days } from "../shared-kernel/index.ts"
import { screens } from "./arrangement.ts"
import { noFilter, pastTotals } from "./cash-flow.ts"
import { fold, moneyWords, readAsked, type Sought, startsIn } from "./find.ts"
import type { Place } from "./places.ts"
import { summaryOf } from "./scheduled.ts"
import { pathTo, type SettingsPlace, settingsPlaces } from "./settings-groups.ts"

/* What's typed into Find can be somewhere to go as well: a category, an account, a month, a screen or a scheduled item. */

export interface Shortcut {
  readonly key: string
  readonly name: string
  /** "Category · $2,304.10 out" */
  readonly detail: string
  readonly to: Place | { readonly setting: SettingsPlace }
  /** It shares its name with what was paid, which is likelier looked for: "netflix" is the payments first. */
  readonly isSecond: boolean
}

const joined = (...words: ReadonlyArray<string>): string => words.filter((w) => w).join(" · ")
const most = { inAll: 6, ofAKind: 3 }

/** Every word starts one of the name's. What begins with them comes first. */
const named = <A>(all: ReadonlyArray<A>, words: ReadonlyArray<string>, nameOf: (a: A) => string): ReadonlyArray<A> => {
  const typed = words.join(" "), begins = (a: A) => Number(!fold(nameOf(a)).startsWith(typed))
  return words.length === 0 || typed.length < 2 ? [] : all.filter((a) => words.every((w) => startsIn(fold(nameOf(a)), w))).toSorted((a, b) => begins(a) - begins(b)).slice(0, most.ofAKind)
}

export const shortcuts = (h: Household, sought: ReadonlyArray<Sought>, today: Day): ReadonlyArray<Shortcut> => {
  const asked = readAsked(sought), months = asked.filter((w) => w.isMonth), words = asked.filter((w) => !w.isMonth).flatMap((w) => w.text.split("-")).filter((w) => w !== "")
  // Two months at once are nowhere.
  if (asked.length === 0 || months.length > 1) return []
  const when = months[0]?.when, first = when?.year !== undefined && when.month !== undefined ? Days.day(when.year, when.month, 1) : undefined
  const then = first === undefined ? {} : { looking: { day: first, span: "month" as const } }, inMonth = first === undefined ? "" : ` in ${Days.monthYear(first)}`
  const { categories } = h.ledger, path = categoryPath(categories), isOver = first !== undefined && first > today
  const during = first === undefined ? undefined : { first, last: Days.addDays(Days.addMonths(first, 1), -1) }

  const inCategories = isOver ? [] : named(categories.filter((c) => words.some((w) => startsIn(fold(c.name), w))), words, (c) => path(c.id))
    .toSorted((a, b) => Number(a.archived ?? false) - Number(b.archived ?? false))
    .map((c): Shortcut => ({
      key: `category ${c.id}`, name: `${path(c.id)}${inMonth}`, isSecond: false, detail: joined("Category", moneyWords(pastTotals(h, { ...noFilter, category: c.id }, during, today))),
      to: { page: "cashFlow", account: "all", category: c.id, ...then }
    }))
  const inAccounts = isOver ? [] : named(h.ledger.accounts, words, (a) => a.name)
    .map((a): Shortcut => ({ key: `account ${a.id}`, name: `${a.name}${inMonth}`, isSecond: false, detail: "Account, on Cash flow", to: { page: "cashFlow", account: a.id, category: "any", ...then } }))
  const inTheMonth: ReadonlyArray<Shortcut> = first === undefined || words.length > 0 ? [] : [
    ...(isOver ? [] : [{ key: "month", name: Days.monthYear(first), isSecond: false, detail: joined("On Cash flow", moneyWords(pastTotals(h, noFilter, during, today))), to: { page: "cashFlow" as const, account: "all" as const, ...then } }]),
    { key: "calendar", name: `${Days.monthYear(first)} on the calendar`, isSecond: false, detail: "Day by day, with what's coming", to: { page: "calendar", ...then } }
  ]
  if (first !== undefined) return [...inTheMonth, ...inCategories, ...inAccounts].slice(0, most.inAll)
  return [
    ...named(screens, words, (s) => s.name).map((s): Shortcut => ({ key: `screen ${s.id}`, name: s.name, detail: "Screen", isSecond: false, to: { page: s.id } })),
    ...inCategories, ...inAccounts,
    ...named(settingsPlaces, words, (p) => pathTo(p.id)).filter((p) => words.some((w) => startsIn(fold(p.name), w)) || words.length === 1 && "settings".startsWith(words[0]!))
      .map((p): Shortcut => ({ key: `setting ${p.id}`, name: p.name, detail: pathTo(p.id), isSecond: false, to: { setting: p.id } })),
    ...named(h.scheduling.items, words, (i) => i.name)
      .map((i): Shortcut => ({ key: `scheduled ${i.id}`, name: i.name, detail: `Scheduled · ${summaryOf(h, i, today)}`, isSecond: true, to: { page: "scheduled", scheduled: [i.id] } }))
  ].slice(0, most.inAll)
}

/** Which is lit before anyone picks: the first, but a transaction before a scheduled item of the same name. */
export const litFirst = (some: ReadonlyArray<Shortcut>, found: number): number => {
  const at = some.findIndex((s) => !s.isSecond)
  return at >= 0 ? at : found > 0 ? some.length : 0
}
