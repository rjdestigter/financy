import { randomUUID } from "node:crypto"
import { chmod, copyFile, mkdir, open, readFile, realpath, rename, rm, stat } from "node:fs/promises"
import { homedir } from "node:os"
import { basename, dirname, isAbsolute, join, relative, resolve } from "node:path"
import { type Copied, documentKind, documentKinds } from "../application/documents.ts"

/** A scan of many pages stays well under this. */
const largest = 50_000_000

/** What `~` stands for, as in a terminal. */
const fromHome = (path: string): string => (/^~(?=$|[/\\])/.test(path) ? join(homedir(), path.slice(1)) : path)

const startOf = async (path: string): Promise<string> => {
  const file = await open(path, "r")
  try {
    const { buffer, bytesRead } = await file.read(Buffer.alloc(4), 0, 4, 0)
    return buffer.toString("latin1", 0, bytesRead)
  } finally {
    await file.close()
  }
}

const isSame = async (one: string, other: string): Promise<boolean> =>
  (await stat(one)).size === (await stat(other)).size && (await readFile(one)).equals(await readFile(other))

/** The first of "power/2026-11-20.pdf", "power/2026-11-20-2.pdf" and so on that's free, or that is this document already. */
const placeFor = async (document: string, wanted: string, nth = 1): Promise<{ readonly at: string; readonly isThere: boolean }> => {
  const at = nth === 1 ? wanted : wanted.replace(/(?=\.[^.]*$)/, `-${nth}`), there = await stat(at).catch(() => undefined)
  if (!there) return { at, isThere: false }
  return there.isFile() && await isSame(document, at) ? { at, isThere: true } : placeFor(document, wanted, nth + 1)
}

export interface DocumentsFolder {
  readonly keep: (from: string, as: string) => Promise<Copied>
  /** Where a copy is, when it's there. */
  readonly find: (name: string) => Promise<string | undefined>
}

/** The folder with copies of bills and pay statements, which only its owner can open. */
export const documentsFolder = (path: string): DocumentsFolder => {
  /** Nothing outside the folder has a place in it, nor does anything that isn't a document. */
  const placeOf = (name: string): string | undefined => {
    const place = resolve(path, name), within = relative(path, place)
    return within === "" || within.startsWith("..") || isAbsolute(within) || !documentKinds.some((k) => k === documentKind(place)) ? undefined : place
  }
  /** Whether it's in the folder for real: one of the folders in there can be a link to somewhere else. */
  const isInside = async (place: string): Promise<boolean> => {
    const within = relative(await realpath(path), await realpath(place))
    return !within.startsWith("..") && !isAbsolute(within)
  }
  const keep: DocumentsFolder["keep"] = async (sent, as) => {
    const from = fromHome(sent), wanted = placeOf(as), kind = documentKind(from)
    if (!wanted || documentKind(wanted) !== kind) return { problem: `The bill's document should be a PDF or a picture, not .${kind}.` }
    const is = isAbsolute(from) ? await stat(from).catch(() => undefined) : undefined
    if (!is?.isFile()) return { problem: `There's no file at ${from}.` }
    if (is.size === 0 || is.size >= largest) return { problem: "The document is empty or too big (over 50 MB)." }
    const scrap = join(dirname(wanted), `.${randomUUID()}.tmp`)
    try {
      if (kind === "pdf" && await startOf(from) !== "%PDF") return { problem: `${basename(from)} isn't a PDF.` }
      for (const folder of [path, dirname(wanted)]) {
        await mkdir(folder, { recursive: true, mode: 0o700 })
        if (!await isInside(folder)) return { problem: `The folder for its copy, ${basename(folder)}, is a link to somewhere else.` }
        await chmod(folder, 0o700)
      }
      const { at, isThere } = await placeFor(from, wanted), kept = { as: relative(path, at).replaceAll("\\", "/") }
      if (isThere) return kept
      // Under a name nobody looks at until it's whole.
      await copyFile(from, scrap)
      await chmod(scrap, 0o600)
      await rename(scrap, at)
      return kept
    } catch (e) {
      return { problem: `${basename(from)} couldn't be copied (${e instanceof Error ? e.message : String(e)}).` }
    } finally {
      await rm(scrap, { force: true })
    }
  }
  let before: Promise<unknown> = Promise.resolve()
  return {
    // One at a time, so that two never find the same name free.
    keep: (sent, as) => {
      const mine = before.then(() => keep(sent, as))
      before = mine.catch(() => undefined)
      return mine
    },
    find: async (name) => {
      const place = placeOf(name)
      return place !== undefined && (await stat(place).catch(() => undefined))?.isFile() && await isInside(place) ? place : undefined
    }
  }
}
