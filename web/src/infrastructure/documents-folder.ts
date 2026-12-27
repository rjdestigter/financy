import { randomUUID } from "node:crypto"
import { chmod, copyFile, mkdir, open, rename, rm, stat } from "node:fs/promises"
import { homedir } from "node:os"
import { basename, dirname, isAbsolute, join, relative, resolve } from "node:path"
import { documentKind, documentKinds } from "../application/documents.ts"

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

export interface DocumentsFolder {
  readonly keep: (from: string, as: string) => Promise<string | undefined>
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
  return {
    keep: async (sent, as) => {
      const from = fromHome(sent), to = placeOf(as), kind = documentKind(from)
      if (!to || documentKind(to) !== kind) return `The bill's document should be a PDF or a picture, not .${kind}.`
      const is = isAbsolute(from) ? await stat(from).catch(() => undefined) : undefined
      if (!is?.isFile()) return `There's no file at ${from}.`
      if (is.size === 0 || is.size >= largest) return "The document is empty or too big (over 50 MB)."
      const scrap = join(dirname(to), `.${randomUUID()}.tmp`)
      try {
        if (kind === "pdf" && await startOf(from) !== "%PDF") return `${basename(from)} isn't a PDF.`
        if (resolve(from) === to) return undefined
        for (const folder of [path, dirname(to)]) {
          await mkdir(folder, { recursive: true, mode: 0o700 })
          await chmod(folder, 0o700)
        }
        // Under a name nobody looks at until it's whole.
        await copyFile(from, scrap)
        await chmod(scrap, 0o600)
        await rename(scrap, to)
        return undefined
      } catch (e) {
        return `${basename(from)} couldn't be copied (${e instanceof Error ? e.message : String(e)}).`
      } finally {
        await rm(scrap, { force: true })
      }
    },
    find: async (name) => {
      const place = placeOf(name)
      return place !== undefined && (await stat(place).catch(() => undefined))?.isFile() ? place : undefined
    }
  }
}
