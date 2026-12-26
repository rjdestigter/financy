import type { Household, HouseholdCommand } from "../contexts/household/index.ts"
import type { Day, PartId } from "../shared-kernel/index.ts"
import type { Dealt, Fresh } from "./dealing.ts"
import { importByItself } from "./import-file.ts"

/*
 * Bank files that are saved to Downloads, brought in when they match an account. The folder is only ever read. A file is taken
 * once: it's another file when it's saved again.
 */

/** A file as it is now. */
export interface FileSeen {
  readonly name: string
  /** When it was last written, in milliseconds. */
  readonly modified: number
  readonly size: number
}
export interface DownloadsFolder {
  /** The bank files in it. Undefined when it can't be read, or there's none to look in. */
  readonly list: () => Promise<ReadonlyArray<FileSeen> | undefined>
  /** The text of one of them, as it was seen. Undefined when it can't be opened, or was written to since. */
  readonly read: (seen: FileSeen) => Promise<string | undefined>
}

export const keyOf = ({ modified, name, size }: FileSeen): string => `${name}|${modified}|${size}`
type Keys = ReadonlySet<string>

/** What's known of the folder from one look to the next, by each file's key. */
export interface DownloadsWatch {
  readonly firstSeen: ReadonlyMap<string, number>
  readonly taken: Keys
  /** Ones of an account that brought nothing new. They hold what was imported, so they stay out with it once that's undone. */
  readonly copies: Keys
  /** What each import is kept as and what the file held, to know which files an Undo takes back. */
  readonly imported: ReadonlyMap<string, { readonly record: PartId; readonly held: string }>
  readonly undone: UndoneFiles
}
/** What isn't taken again, also after a restart. */
export interface UndoneFiles {
  /** The files as they were. */
  readonly keys: Keys
  /** What was in them, with when it was undone, in milliseconds. A copy from before then stays out too, and one that's saved after it comes in. */
  readonly held: ReadonlyMap<string, number>
}
const mostHeld = 100
export const newWatch = (undone: UndoneFiles = { keys: new Set(), held: new Map() }): DownloadsWatch => ({ firstSeen: new Map(), taken: new Set(), copies: new Set(), imported: new Map(), undone })

/** What's kept of what was undone, as text. */
export const writeUndone = ({ held, keys }: UndoneFiles): string => JSON.stringify({ keys: [...keys], held: [...held] })
/** It forgives what it can't read: it's only for convenience. */
export const readUndone = (text: string | undefined): UndoneFiles => {
  const list = (x: unknown): ReadonlyArray<unknown> => (Array.isArray(x) ? x : [])
  try {
    const { held, keys } = JSON.parse(text ?? "{}") as { readonly held?: unknown; readonly keys?: unknown }
    return {
      keys: new Set(list(keys).filter((k) => typeof k === "string")),
      held: new Map(list(held).filter((h): h is [string, number] => Array.isArray(h) && typeof h[0] === "string" && typeof h[1] === "number"))
    }
  } catch {
    return { keys: new Set(), held: new Map() }
  }
}

/** Tells one text from another in a few characters. It keeps nothing secret. */
const markOf = (text: string): string => {
  let a = 0xdeadbeef, b = 0x41c6ce57
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i)
    a = Math.imul(a ^ c, 2654435761)
    b = Math.imul(b ^ c, 1597334677)
  }
  return `${text.length}-${(a >>> 0).toString(36)}-${(b >>> 0).toString(36)}`
}

/** How often the folder is looked at, how long a file stays as it is before it's read, and how many are read in one look. */
export const lookEvery = 5_000
export const settledAfter = 4_000
export const mostPerLook = 3

const oldestFirst = (a: FileSeen, b: FileSeen): number => a.modified - b.modified || (a.name < b.name ? -1 : 1)

/** The files that can be read now, which are taken with that. Any that are gone, or were saved again, are forgotten as they were. */
export const readyIn = (watch: DownloadsWatch, files: ReadonlyArray<FileSeen>, now: number): { readonly watch: DownloadsWatch; readonly ready: ReadonlyArray<FileSeen> } => {
  const here = new Set(files.map(keyOf)), still = (keys: Keys): Keys => new Set([...keys].filter((k) => here.has(k)))
  const firstSeen = new Map([...here].map((k) => [k, watch.firstSeen.get(k) ?? now])), taken = still(watch.taken), undone = still(watch.undone.keys)
  const ready = files.toSorted(oldestFirst).filter((f) => {
    const key = keyOf(f)
    return !taken.has(key) && !undone.has(key) && now - firstSeen.get(key)! >= settledAfter
  }).slice(0, mostPerLook)
  return { ready, watch: { firstSeen, undone: { ...watch.undone, keys: undone }, copies: still(watch.copies), taken: new Set([...taken, ...ready.map(keyOf)]), imported: new Map([...watch.imported].filter(([k]) => here.has(k))) } }
}

/** One that couldn't be opened may only be in use, so it's tried again in a while. It doesn't hold up the others until then. */
const triedAgainAfter = 60_000
export const notOpened = (watch: DownloadsWatch, files: ReadonlyArray<FileSeen>, now: number): DownloadsWatch => {
  const keys = files.map(keyOf), taken = new Set(watch.taken)
  for (const key of keys) taken.delete(key)
  return { ...watch, taken, firstSeen: new Map([...watch.firstSeen, ...keys.map((key) => [key, now + triedAgainAfter] as const)]) }
}

/** Brings in the ones that match, as one change, and keeps what became of each. Nothing to say means nothing was done. */
export const importReady = (h: Household, watch: DownloadsWatch, files: ReadonlyArray<{ readonly file: FileSeen; readonly text: string }>, today: Day, fresh: () => Fresh): { readonly watch: DownloadsWatch; readonly dealt: Dealt | undefined } => {
  interface So {
    readonly h: Household
    readonly watch: DownloadsWatch
    readonly commands: ReadonlyArray<HouseholdCommand>
    readonly says: ReadonlyArray<string>
  }
  const so = files.reduce<So>((so, { file, text }) => {
    const key = keyOf(file), held = markOf(text), { undone } = so.watch
    if (file.modified <= (undone.held.get(held) ?? -Infinity)) return { ...so, watch: { ...so.watch, undone: { ...undone, keys: new Set([...undone.keys, key]) } } }
    const it = importByItself(so.h, { name: file.name, text }, today, fresh())
    if (it.kind === "notOurs") return so
    if (it.kind === "alreadyHere") return { ...so, watch: { ...so.watch, copies: new Set([...so.watch.copies, key]) } }
    return { h: it.household, commands: [...so.commands, it.command], says: [...so.says, it.says], watch: { ...so.watch, imported: new Map([...so.watch.imported, [key, { record: it.record.id, held }]]) } }
  }, { h, watch, commands: [], says: [] })
  return { watch: so.watch, dealt: so.commands.length === 0 ? undefined : { command: { domain: "together", commands: so.commands }, says: `From Downloads: ${so.says.join("\n")}` } }
}

/** After an Undo: the files whose import it took back stay out, with the copies of what they held. */
export const afterUndo = (watch: DownloadsWatch, from: Household, to: Household, now: number): DownloadsWatch => {
  const kept = new Set(to.importing.history.map((r) => r.id)), gone = new Set(from.importing.history.map((r) => r.id).filter((id) => !kept.has(id)))
  const back = [...watch.imported].filter(([, { record }]) => gone.has(record))
  if (back.length === 0) return watch
  const { held, keys } = watch.undone
  return { ...watch, undone: {
    keys: new Set([...keys, ...back.map(([key]) => key), ...watch.copies]), held: new Map([...new Map([...held, ...back.map(([, { held }]) => [held, now] as const)])].toSorted(([, a], [, b]) => a - b).slice(-mostHeld))
  } }
}

export const setImportFromDownloads = (isOn: boolean): Dealt => ({
  command: { domain: "preferences", command: { kind: "setImportFromDownloads", isOn } },
  says: isOn ? "Bank files in Downloads are imported when they match an account." : "Bank files in Downloads are left alone."
})
