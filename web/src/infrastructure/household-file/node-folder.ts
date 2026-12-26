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

interface Swap {
  readonly to: string
  /** The file that was there, under a second name. Missing when there was none. */
  readonly old: string | undefined
}

/** Puts back what was replaced, each on its own, and gives the ones it couldn't. */
const putBack = async (replaced: ReadonlyArray<Swap>, move: typeof rename): Promise<ReadonlyArray<Swap>> => {
  const tried = await Promise.all(replaced.map((swap) =>
    (swap.old === undefined ? rm(swap.to, { force: true }) : move(swap.old, swap.to)).then(() => [], () => [swap])))
  return tried.flat()
}

/** A folder on this computer that only its owner can open. `move` is there for tests: a rename that fails. */
export const nodeFolder = (path: string, move: typeof rename = rename): RawFolder => {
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
        text, to: join(path, name), fresh: join(path, `.${randomUUID()}.tmp`), second: join(path, `.${randomUUID()}.tmp`)
      }))
      // The only copy left of what was there isn't thrown away.
      let kept: ReadonlyArray<string> = []
      try {
        // Everything that's likely to fail, such as a full disk, fails here, before any file is touched.
        await prepared()
        for (const { fresh, text } of swaps) await writeNew(fresh, text)
        const had = await Promise.all(swaps.map(async ({ second, to }): Promise<Swap> =>
          ({ to, old: await linked(to, second) ? second : undefined })))
        const replaced: Array<Swap> = []
        try {
          for (const [n, { fresh, to }] of swaps.entries()) {
            await move(fresh, to)
            replaced.push(had[n]!)
          }
        } catch (e) {
          kept = (await putBack(replaced, move)).flatMap(({ old }) => (old === undefined ? [] : [old]))
          if (kept.length > 0) {
            throw new Error(`${e instanceof Error ? e.message : String(e)}. What was there before is kept in ${kept.join(" and ")}`, { cause: e })
          }
          throw e
        }
      } finally {
        const scraps = swaps.flatMap(({ fresh, second }) => [fresh, second]).filter((f) => !kept.includes(f))
        await Promise.all(scraps.map((f) => rm(f, { force: true })))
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
