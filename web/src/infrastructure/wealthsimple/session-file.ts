import { mkdir, readFile, rm, writeFile } from "node:fs/promises"
import { dirname } from "node:path"
import { isSession, type Session } from "./client.ts"

/** The computer's own keychain. Undefined where it has none that keeps a secret. */
export interface Locked {
  readonly lock: (text: string) => Promise<Buffer>
  readonly unlock: (locked: Buffer) => Promise<string>
}

/** A sign-in, in a file that only this computer's keychain opens. Without a keychain nothing is written, and it's gone when the app closes. */
export const sessionFile = (path: string, locked: Locked | undefined, log: (line: string) => void) => ({
  read: async (): Promise<Session | undefined> => {
    if (!locked) return undefined
    try {
      const session: unknown = JSON.parse(await locked.unlock(await readFile(path)))
      return isSession(session) ? session : undefined
    } catch {
      return undefined
    }
  },
  keep: async (session: Session | undefined): Promise<void> => {
    try {
      if (!session) await rm(path, { force: true })
      else if (locked) {
        await mkdir(dirname(path), { recursive: true })
        await writeFile(path, await locked.lock(JSON.stringify(session)), { mode: 0o600 })
      }
    } catch (e) {
      log(`the sign-in couldn't be ${session ? "kept" : "removed"}: ${e instanceof Error ? e.name : "?"}`)
      if (!session) throw new Error("Financy couldn't remove the sign-in from this computer. Try again.")
    }
  }
})
