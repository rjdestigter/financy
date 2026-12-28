import { type ActivityEntry, didWhat, type Doer, type Fact, type RecordChange, theOnlyOne, toldIn } from "../../contexts/activity/index.ts"
import { nameOf } from "../../contexts/assistance/index.ts"
import type { Day, Moment } from "../../shared-kernel/index.ts"
import { dayName } from "../relative-day.ts"
import { inShort } from "./recording.ts"

/* The activity as the page shows it: by day, newest first, with what an assistant did in one go on one line. */

export const whoChoices = [{ id: "everything", name: "Everything" }, { id: "you", name: "You" }, { id: "assistant", name: "Assistant" }, { id: "brought", name: "Sync and imports" }] as const
export type WhoChoice = (typeof whoChoices)[number]["id"]

const isOf = (who: WhoChoice, { kind }: Doer): boolean => who === "everything" || kind === who || (who === "brought" && (kind === "sync" || kind === "import"))

export const doerName = (by: Doer): string =>
  by.kind === "assistant" ? nameOf(by.name) : { you: "You", sync: "Wealthsimple", import: "Import", app: "Financy", elsewhere: "Elsewhere" }[by.kind]

const didWords = { added: "Added", changed: "Changed", removed: "Removed" } as const

/** One record a line is about, for when it's opened. */
export interface ShownChange {
  readonly key: string
  /** "Changed transaction" */
  readonly did: string
  readonly name: string
  readonly isChanged: boolean
  /** All of it on one line, for one among many. */
  readonly short: string | undefined
  readonly facts: ReadonlyArray<Fact>
}

/** What's under a line before it's opened: one change's facts, or how many there were. */
export type Glimpse = { readonly kind: "facts"; readonly facts: ReadonlyArray<Fact> } | { readonly kind: "text"; readonly text: string }

export interface ShownLine {
  readonly id: string
  readonly at: Moment
  readonly who: string
  readonly says: string
  readonly glimpse: Glimpse | undefined
  /** Each thing that was done. More than one when an assistant did them one after another. */
  readonly parts: ReadonlyArray<{ readonly id: string; readonly says: string | undefined; readonly changes: ReadonlyArray<ShownChange> }>
}
export interface ShownDay {
  readonly day: Day
  readonly name: string
  readonly lines: ReadonlyArray<ShownLine>
}

const factsGlimpsed = 3
/** The other side of a fact that was only added or removed. */
const textOf = ({ after, before }: Fact): string => after ?? before ?? ""
const itself: ReadonlySet<string> = new Set(["Payee", "Day", "Amount", "Account", "Category"])
/** A transaction reads as its bank would have it: "Hardware Barn, Dec 22, 2026, -$64.10, Rewards Visa, Home". */
const asLine = ({ facts, name, what }: RecordChange): string =>
  what === "transaction" ? facts.filter((f) => itself.has(f.label)).map(textOf).filter((t) => t !== "").join(", ")
    : facts.filter((f) => textOf(f) !== name).slice(0, factsGlimpsed).map((f) => `${f.label}: ${textOf(f)}`).join(" · ")

/** An import brings hundreds, and a table for each says less than a line. */
const shownChange = (c: RecordChange, _: number, all: ReadonlyArray<RecordChange>): ShownChange => {
  const did = didWhat(c)
  return {
    key: `${c.what}/${c.id}`, did: c.id === theOnlyOne ? didWords[did] : `${didWords[did]} ${c.what}`, name: c.name, isChanged: did === "changed", facts: c.facts,
    short: did !== "changed" && all.length > 1 ? asLine({ ...c, facts: c.facts.filter((f) => f.label !== "Payee" && f.label !== "Name") }) : undefined
  }
}

/** What comes along with an import. Its line names the file already. */
const paperwork: ReadonlySet<string> = new Set(["file", "bank link"])
const glimpseOf = (changes: ReadonlyArray<RecordChange>, says: string): Glimpse | undefined => {
  const [first, ...others] = changes
  if (!first) return undefined
  if (others.length === 0) return didWhat(first) === "changed" ? { kind: "facts", facts: first.facts.slice(0, factsGlimpsed) } : { kind: "text", text: asLine(first) }
  const main = changes.filter((c) => !paperwork.has(c.what)), text = inShort(main.length > 0 ? main : changes)
  return text === says ? undefined : { kind: "text", text }
}

/** In seconds: what an assistant does closer together than this is one line. */
const oneGoWithin = 5 * 60
const isSameGo = (a: ActivityEntry, b: ActivityEntry): boolean =>
  a.by.kind === "assistant" && b.by.kind === "assistant" && a.by.name === b.by.name && Math.abs(a.at - b.at) <= oneGoWithin

/** Newest first, with an assistant's changes in one go together. */
const goes = (entries: ReadonlyArray<ActivityEntry>, dayOf: (at: Moment) => Day): ReadonlyArray<ReadonlyArray<ActivityEntry>> =>
  entries.reduceRight<Array<Array<ActivityEntry>>>((all, e) => {
    const last = all.at(-1), before = last?.at(-1)
    if (last && before && isSameGo(before, e) && dayOf(before.at) === dayOf(e.at)) last.push(e)
    else all.push([e])
    return all
  }, [])

/** What a line about an assistant says without its name, which is beside it. */
const withoutName = (e: ActivityEntry): string => {
  const name = `${doerName(e.by)} `
  if (e.by.kind !== "assistant" || !e.says.startsWith(name)) return e.says
  const rest = e.says.slice(name.length)
  return `${rest.slice(0, 1).toUpperCase()}${rest.slice(1)}`
}

const lineOf = (go: ReadonlyArray<ActivityEntry>): ShownLine => {
  const newest = go[0]!, all = go.flatMap(toldIn), says = go.length === 1 ? withoutName(newest) : `Made ${go.length} changes`
  return {
    // By its first: more may be added to it while it's open.
    id: go.at(-1)!.id, at: newest.at, who: doerName(newest.by), says, glimpse: glimpseOf(all, says),
    parts: go.map((e) => ({ id: e.id, says: go.length === 1 ? undefined : withoutName(e), changes: toldIn(e).map(shownChange) }))
  }
}

const plain = (text: string): string => text.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase()
/** Every word of what's looked for is somewhere in it: a payee, an item, an account, an amount. */
const isFound = (words: ReadonlyArray<string>) => (e: ActivityEntry): boolean => {
  if (words.length === 0) return true
  const said = plain([e.says, doerName(e.by), ...toldIn(e).flatMap((c) => [c.what, c.name, ...c.facts.flatMap((f) => [f.before ?? "", f.after ?? ""])])].join(" "))
  return words.every((w) => said.includes(w))
}

export interface Looking {
  readonly who: WhoChoice
  readonly search: string
  /** How many lines at most. */
  readonly most: number
}

export const lookedBack = (entries: ReadonlyArray<ActivityEntry>, { most, search, who }: Looking, today: Day, dayOf: (at: Moment) => Day): { readonly days: ReadonlyArray<ShownDay>; readonly hasMore: boolean } => {
  const words = plain(search).split(/\s+/).filter((w) => w !== "")
  const found = goes(entries.filter((e) => isOf(who, e.by)).filter(isFound(words)), dayOf)
  return {
    hasMore: found.length > most,
    days: [...Map.groupBy(found.slice(0, most), (go) => dayOf(go[0]!.at))].map(([day, all]) => ({ day, name: dayName(day, today), lines: all.map(lineOf) }))
  }
}
