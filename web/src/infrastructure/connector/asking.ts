import { connect, type Socket } from "node:net"
import { readKey, withKey } from "./key.ts"
import { firstLine } from "./lines.ts"
import { tooLong } from "./places.ts"

const connected = (path: string): Promise<Socket | undefined> =>
  new Promise((resolve) => {
    const app = connect(path)
    app.once("connect", () => resolve(app)).once("error", () => resolve(undefined))
  })

/** The longest the app is waited for, in milliseconds. The largest answers take it a few seconds. */
const longestWait = 120_000

/** Asks the running app one line. Undefined when it isn't running. Fails, with words for the person, when it can't be asked or doesn't answer. */
export const askApp = async (path: string, platform: NodeJS.Platform, line: string, { keyFile, within = longestWait }: { readonly keyFile?: string | undefined; readonly within?: number } = {}): Promise<string | undefined> => {
  const why = tooLong(path, platform)
  if (why !== undefined) throw new Error(why)
  // The app makes it before it can be asked anything.
  const key = keyFile === undefined ? undefined : await readKey(keyFile)
  if (keyFile !== undefined && key === undefined) return undefined
  const app = await connected(path)
  if (!app) return undefined
  let trouble: string | undefined, isLate = false
  // One that hangs would otherwise keep everything asked after this waiting too.
  const late = setTimeout(() => {
    isLate = true
    app.destroy()
  }, within)
  try {
    app.on("error", (e) => {
      trouble = e.message
    })
    const answered = firstLine(app)
    app.write(`${key === undefined ? line : withKey(key, line)}\n`)
    const said = await answered
    if (said !== undefined) return said
    // It may have done what it was asked, so it isn't asked again by itself.
    if (isLate) throw new Error("The Financy app isn't answering. Look in the app whether anything changed before you try again.")
    throw new Error(trouble === undefined ? "The Financy app closed the connection without answering." : `Couldn't write to the Financy app (${trouble}).`)
  } finally {
    clearTimeout(late)
    app.destroy()
  }
}
