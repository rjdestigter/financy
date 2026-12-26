import { lstat, readdir, readFile } from "node:fs/promises"
import { extname, join } from "node:path"
import type { DownloadsFolder, FileSeen } from "../application/downloads.ts"
import { textOf } from "./bank-file-text.ts"

/** Years of a bank's statements stay well under this. */
const largest = 10 * 1024 * 1024
const kinds = new Set([".ofx", ".qfx", ".csv"])
/** One of the bank files right in the folder: no way into another, nothing hidden, and no download that's still going. */
const isBankFile = (name: string): boolean => !name.startsWith(".") && !/[/\\]/.test(name) && kinds.has(extname(name).toLowerCase())

/** The bank files at the top of a folder. It's only ever read. With no path there's nowhere to look. */
export const downloadsFolder = (path: string | undefined): DownloadsFolder => {
  const seen = async (name: string): Promise<FileSeen | undefined> => {
    if (path === undefined || !isBankFile(name)) return undefined
    // A link leads somewhere else, so it isn't followed.
    const s = await lstat(join(path, name)).catch(() => undefined)
    return s?.isFile() && s.size <= largest ? { name, modified: s.mtimeMs, size: s.size } : undefined
  }
  return {
    list: async () => {
      const names = path === undefined ? undefined : await readdir(path).catch(() => undefined)
      return names && (await Promise.all(names.map(seen))).filter((f) => f !== undefined)
    },
    read: async (name) => {
      if (path === undefined || !(await seen(name))) return undefined
      const bytes = await readFile(join(path, name)).catch(() => undefined)
      return bytes && bytes.length <= largest ? textOf(bytes) : undefined
    }
  }
}
