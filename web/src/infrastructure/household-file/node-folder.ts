import { randomUUID } from "node:crypto"
import { chmod, link, mkdir, open, readdir, readFile, rename, rm, stat } from "node:fs/promises"
import { dirname, join } from "node:path"
import type { RawFolder } from "./folder.ts"

export const isCode = (e: unknown, code: string): boolean => e instanceof Error && "code" in e && e.code === code

/** Gives a file a second name, or the same text under it where a disk has no second names: a synced folder often doesn't. Fails when the name is taken. */
export const alsoCalled = async (from: string, to: string, hardLink: typeof link = link): Promise<void> => {
  try {
    await hardLink(from, to)
  } catch (e) {
    if (isCode(e, "ENOENT") || isCode(e, "EEXIST")) throw e
    // Whole beside it first. Then the name is taken, and only then does it get what it holds, so nobody ever reads half of it.
    const whole = join(dirname(to), `.${randomUUID()}.tmp`)
    try {
      await writeNew(whole, await readFile(from))
      await writeNew(to, "")
      await rename(whole, to)
    } finally {
      await rm(whole, { force: true })
    }
  }
}
/** The same, and says whether there was one. */
const linked = (from: string, to: string, hardLink: typeof link): Promise<boolean> =>
  alsoCalled(from, to, hardLink).then(() => true, (e: unknown) => {
    if (isCode(e, "ENOENT")) return false
    throw e
  })

/** Makes a file, and has it on the disk before going on. Fails when there's one, which stays. */
export const writeNew = async (name: string, holds: string | Uint8Array): Promise<void> => {
  const file = await open(name, "wx", 0o600)
  try {
    await file.writeFile(holds)
    await file.sync()
  } catch (e) {
    // Half a file is no file.
    await rm(name, { force: true })
    throw e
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

export class FolderMissing extends Error {
  constructor(readonly path: string) {
    super(`Financy can't find the folder ${path}.`)
  }
}
export const isFolder = (path: string): Promise<boolean> => stat(path).then((s) => s.isDirectory(), () => false)

interface Of {
  /** The person picked it: it's never made, nor closed to others, and when it's gone that's said. */
  readonly isPicked?: boolean
  /** For tests: a rename that fails, and a disk without second names. */
  readonly move?: typeof rename
  readonly hardLink?: typeof link
}

/** A folder on this computer. Financy's own is one that only its owner can open. */
export const nodeFolder = (path: string, { hardLink = link, isPicked = false, move = rename }: Of = {}): RawFolder => {
  let last: Promise<unknown> = Promise.resolve()

  const mustBeThere = async (): Promise<void> => {
    if (isPicked && !(await isFolder(path))) throw new FolderMissing(path)
  }
  const prepared = async (): Promise<void> => {
    if (isPicked) return mustBeThere()
    await mkdir(path, { recursive: true, mode: 0o700 })
    await chmod(path, 0o700)
  }

  return {
    read: async (name) => {
      try {
        const bytes = await readFile(join(path, name))
        return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes)
      } catch (e) {
        if (!isCode(e, "ENOENT")) throw e
        await mustBeThere()
        return null
      }
    },
    list: async () => {
      try {
        return (await readdir(path)).filter((n) => !n.startsWith("."))
      } catch (e) {
        if (!isCode(e, "ENOENT")) throw e
        await mustBeThere()
        return []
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
          ({ to, old: await linked(to, second, hardLink) ? second : undefined })))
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
        // Unlike a rename, this fails when the name is taken.
        await alsoCalled(temporary, join(path, name), hardLink)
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
