import { randomUUID } from "node:crypto"
import { chmod, link, mkdir, open, readFile, rename, rm } from "node:fs/promises"
import { join } from "node:path"
import type { RawFolder } from "./folder.ts"

const isCode = (e: unknown, code: string): boolean => e instanceof Error && "code" in e && e.code === code

/** A folder on this computer that only its owner can open. */
export const nodeFolder = (path: string): RawFolder => {
  let last: Promise<unknown> = Promise.resolve()

  /** Writes a file nobody looks at yet, so what's under the real name is always whole. */
  const written = async (text: string): Promise<string> => {
    await mkdir(path, { recursive: true, mode: 0o700 })
    await chmod(path, 0o700)
    const temporary = join(path, `.${randomUUID()}.tmp`)
    const file = await open(temporary, "wx", 0o600)
    try {
      await file.writeFile(text, "utf8")
      await file.sync()
    } finally {
      await file.close()
    }
    return temporary
  }

  return {
    read: async (name) => {
      try {
        const bytes = await readFile(join(path, name))
        return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes)
      } catch (e) {
        if (isCode(e, "ENOENT")) return null
        throw e
      }
    },
    replace: async (name, text) => {
      const temporary = await written(text)
      try {
        await rename(temporary, join(path, name))
      } catch (e) {
        await rm(temporary, { force: true })
        throw e
      }
    },
    create: async (name, text) => {
      const temporary = await written(text)
      try {
        // Unlike a rename, a link fails when the name is taken.
        await link(temporary, join(path, name))
        return true
      } catch (e) {
        if (isCode(e, "EEXIST")) return false
        throw e
      } finally {
        await rm(temporary, { force: true })
      }
    },
    alone: (work) => {
      const run = last.then(work, work)
      last = run.catch(() => undefined)
      return run
    }
  }
}
