import { constants } from "node:fs"
import { lstat, open, readdir } from "node:fs/promises"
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
      // It can have become a link, or grown, since it was looked at. Windows has no such flag.
      const file = await open(join(path, name), constants.O_RDONLY | (constants.O_NOFOLLOW ?? 0)).catch(() => undefined)
      if (!file) return undefined
      try {
        const s = await file.stat()
        if (!s.isFile() || s.size > largest) return undefined
        const { buffer, bytesRead } = await file.read(Buffer.alloc(s.size), 0, s.size, 0)
        return textOf(buffer.subarray(0, bytesRead))
      } catch {
        return undefined
      } finally {
        await file.close()
      }
    }
  }
}
