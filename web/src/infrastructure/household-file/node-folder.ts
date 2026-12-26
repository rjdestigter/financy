import { randomUUID } from "node:crypto"
import { chmod, link, mkdir, open, readdir, readFile, rename, rm } from "node:fs/promises"
import { join } from "node:path"
import type { RawFolder } from "./folder.ts"

const isCode = (e: unknown, code: string): boolean => e instanceof Error && "code" in e && e.code === code

/** Gives a file a second name, and says whether there was one. */
const linked = (from: string, to: string): Promise<boolean> =>
  link(from, to).then(() => true, (e: unknown) => {
    if (isCode(e, "ENOENT")) return false
    throw e
  })

const writeNew = async (name: string, text: string): Promise<void> => {
  const file = await open(name, "wx", 0o600)
  try {
    await file.writeFile(text, "utf8")
    await file.sync()
  } finally {
    await file.close()
  }
}

/** A folder on this computer that only its owner can open. */
export const nodeFolder = (path: string): RawFolder => {
  let last: Promise<unknown> = Promise.resolve()

  const prepared = async (): Promise<void> => {
    await mkdir(path, { recursive: true, mode: 0o700 })
    await chmod(path, 0o700)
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
    list: async () => {
      try {
        return (await readdir(path)).filter((n) => !n.startsWith("."))
      } catch (e) {
        if (isCode(e, "ENOENT")) return []
        throw e
      }
    },
    replace: async (files) => {
      const swaps = files.map(({ name, text }) => ({
        text, to: join(path, name), fresh: join(path, `.${randomUUID()}.tmp`), old: join(path, `.${randomUUID()}.tmp`)
      }))
      try {
        // Everything that's likely to fail, such as a full disk, fails here, before any file is touched.
        await prepared()
        for (const { fresh, text } of swaps) await writeNew(fresh, text)
        const had = await Promise.all(swaps.map(({ old, to }) => linked(to, old)))
        try {
          for (const { fresh, to } of swaps) await rename(fresh, to)
        } catch (e) {
          for (const [n, { old, to }] of swaps.entries()) await (had[n] ? rename(old, to) : rm(to, { force: true }))
          throw e
        }
      } finally {
        await Promise.all(swaps.flatMap(({ fresh, old }) => [fresh, old]).map((f) => rm(f, { force: true })))
      }
    },
    create: async (name, text) => {
      // Written under a name nobody looks at, so what's under the real one is always whole.
      const temporary = join(path, `.${randomUUID()}.tmp`)
      try {
        await prepared()
        await writeNew(temporary, text)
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
