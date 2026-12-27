import { createHash } from "node:crypto"
import { posix, win32 } from "node:path"

/* Where the app and its connector find each other. They run apart, so both work it out from the same things. */

/** What they need to know of the computer. */
export interface Computer {
  readonly platform: NodeJS.Platform
  readonly home: string
  readonly env: Readonly<Record<string, string | undefined>>
}

/** Where the desktop app keeps its things: Electron's own choice for an app called Financy. */
const appFolder = ({ env, home, platform }: Computer): string =>
  platform === "darwin" ? posix.join(home, "Library/Application Support/Financy")
    : platform === "win32" ? win32.join(env.APPDATA || win32.join(home, "AppData\\Roaming"), "Financy")
    : posix.join(env.XDG_CONFIG_HOME || posix.join(home, ".config"), "Financy")

/** The household's own folder. A copy for checks has one inside the folder it's given. */
export const householdFolder = (on: Computer, testFolder?: string): string =>
  (on.platform === "win32" ? win32 : posix).join(testFolder ?? appFolder(on), "household")

/** The longest path a Unix socket can be at on a Mac, the shortest of them all. */
export const longestSocketPath = 103

/**
 * Where the app listens: `finances.sock` beside the household's file, in a folder only its owner can open. Windows has pipes instead, which are in no
 * folder, so theirs is named after it.
 */
export const socketPath = (household: string, platform: NodeJS.Platform): string =>
  platform === "win32" ? `\\\\.\\pipe\\financy-${createHash("sha256").update(household.toLowerCase()).digest("hex").slice(0, 32)}` : posix.join(household, "finances.sock")

/** Where the key to the app is kept, when the folder doesn't guard the way in by itself: see `key.ts`. */
export const keyFile = (household: string, platform: NodeJS.Platform): string | undefined => (platform === "win32" ? win32.join(household, "assistants.key") : undefined)

/** Why it can't be at a path, if it can't. */
export const tooLong = (path: string, platform: NodeJS.Platform): string | undefined =>
  platform !== "win32" && Buffer.byteLength(path) > longestSocketPath ? `The socket path is too long: ${path}` : undefined
