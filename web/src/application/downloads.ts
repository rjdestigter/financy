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
  readonly imported: ReadonlyMap<string, { readonly record: PartId; readonly text: string }>
  /** What files held whose import was undone. Another that holds just that stays out too. */
  readonly undoneTexts: ReadonlySet<string>
  /** Never taken again as they are, also after a restart. */
  readonly undone: Keys
}
export const newWatch = (undone: Iterable<string> = []): DownloadsWatch => ({ firstSeen: new Map(), taken: new Set(), copies: new Set(), imported: new Map(), undone: new Set(undone), undoneTexts: new Set() })

/** How often the folder is looked at, how long a file stays as it is before it's read, and how many are read in one look. */
export const lookEvery = 5_000
export const settledAfter = 4_000
export const mostPerLook = 3

const oldestFirst = (a: FileSeen, b: FileSeen): number => a.modified - b.modified || (a.name < b.name ? -1 : 1)

/** The files that can be read now, which are taken with that. Any that are gone, or were saved again, are forgotten as they were. */
export const readyIn = (watch: DownloadsWatch, files: ReadonlyArray<FileSeen>, now: number): { readonly watch: DownloadsWatch; readonly ready: ReadonlyArray<FileSeen> } => {
  const here = new Set(files.map(keyOf)), still = (keys: Keys): Keys => new Set([...keys].filter((k) => here.has(k)))
  const firstSeen = new Map([...here].map((k) => [k, watch.firstSeen.get(k) ?? now])), taken = still(watch.taken), undone = still(watch.undone)
  const ready = files.toSorted(oldestFirst).filter((f) => {
    const key = keyOf(f)
    return !taken.has(key) && !undone.has(key) && now - firstSeen.get(key)! >= settledAfter
  }).slice(0, mostPerLook)
  return { ready, watch: { ...watch, firstSeen, undone, copies: still(watch.copies), taken: new Set([...taken, ...ready.map(keyOf)]), imported: new Map([...watch.imported].filter(([k]) => here.has(k))) } }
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
    const key = keyOf(file)
    if (so.watch.undoneTexts.has(text)) return { ...so, watch: { ...so.watch, undone: new Set([...so.watch.undone, key]) } }
    const it = importByItself(so.h, { name: file.name, text }, today, fresh())
    if (it.kind === "notOurs") return so
    if (it.kind === "alreadyHere") return { ...so, watch: { ...so.watch, copies: new Set([...so.watch.copies, key]) } }
    return { h: it.household, commands: [...so.commands, it.command], says: [...so.says, it.says], watch: { ...so.watch, imported: new Map([...so.watch.imported, [key, { record: it.record.id, text }]]) } }
  }, { h, watch, commands: [], says: [] })
  return { watch: so.watch, dealt: so.commands.length === 0 ? undefined : { command: { domain: "together", commands: so.commands }, says: `From Downloads: ${so.says.join("\n")}` } }
}

/** After an Undo: the files whose import it took back stay out, with the copies of what they held. */
export const afterUndo = (watch: DownloadsWatch, from: Household, to: Household): DownloadsWatch => {
  const kept = new Set(to.importing.history.map((r) => r.id)), gone = new Set(from.importing.history.map((r) => r.id).filter((id) => !kept.has(id)))
  const back = [...watch.imported].filter(([, { record }]) => gone.has(record))
  if (back.length === 0) return watch
  return { ...watch, undone: new Set([...watch.undone, ...back.map(([key]) => key), ...watch.copies]), undoneTexts: new Set([...watch.undoneTexts, ...back.map(([, { text }]) => text)]) }
}

export const setImportFromDownloads = (isOn: boolean): Dealt => ({
  command: { domain: "preferences", command: { kind: "setImportFromDownloads", isOn } },
  says: isOn ? "Bank files in Downloads are imported when they match an account." : "Bank files in Downloads are left alone."
})
