import { chmod, mkdir, open, readFile, rename, rm } from "node:fs/promises"
import { dirname } from "node:path"
import { isCode, writeNew } from "../household-file/node-folder.ts"
import type { KeptLines } from "./lines.ts"

const joined = (lines: ReadonlyArray<string>): string => lines.map((line) => `${line}\n`).join("")

/** Lines in a file on this computer that only its owner can open. */
export const nodeLines = (path: string): KeptLines => {
  let last: Promise<unknown> = Promise.resolve()
  const inTurn = <A>(work: () => Promise<A>): Promise<A> => {
    const run = last.then(work, work)
    last = run.catch(() => undefined)
    return run
  }
  const prepared = async (): Promise<void> => {
    await mkdir(dirname(path), { recursive: true, mode: 0o700 })
    await chmod(dirname(path), 0o700)
  }
  const all = async (): Promise<ReadonlyArray<string>> => {
    try {
      return (await readFile(path, "utf8")).split("\n").filter((line) => line !== "")
    } catch (e) {
      if (isCode(e, "ENOENT")) return []
      throw e
    }
  }
  return {
    read: () => inTurn(all),
    add: (lines) => inTurn(async () => {
      if (lines.length === 0) return
      await prepared()
      const file = await open(path, "a+", 0o600)
      try {
        // A line that was cut short, when the computer went off, ends here instead of taking the next one with it.
        const { size } = await file.stat(), end = size === 0 ? undefined : (await file.read(Buffer.alloc(1), 0, 1, size - 1)).buffer
        await file.appendFile(`${end === undefined || end[0] === 0x0a ? "" : "\n"}${joined(lines)}`)
      } finally {
        await file.close()
      }
    }),
    remove: (lines) => inTurn(async () => {
      const gone = new Set(lines), left = (await all()).filter((line) => !gone.has(line)), fresh = `${path}.tmp`
      await rm(fresh, { force: true })
      await writeNew(fresh, joined(left))
      await rename(fresh, path)
    }),
    clear: () => inTurn(() => rm(path, { force: true }))
  }
}
