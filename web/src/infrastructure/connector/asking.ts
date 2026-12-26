import { connect, type Socket } from "node:net"
import { firstLine } from "./lines.ts"
import { tooLong } from "./places.ts"

const connected = (path: string): Promise<Socket | undefined> =>
  new Promise((resolve) => {
    const app = connect(path)
    app.once("connect", () => resolve(app)).once("error", () => resolve(undefined))
  })

/** Asks the running app one line. Undefined when it isn't running. Fails, with words for the person, when it can't be asked or doesn't answer. */
export const askApp = async (path: string, platform: NodeJS.Platform, line: string): Promise<string | undefined> => {
  const why = tooLong(path, platform)
  if (why !== undefined) throw new Error(why)
  const app = await connected(path)
  if (!app) return undefined
  try {
    let trouble: string | undefined
    app.on("error", (e) => {
      trouble = e.message
    })
    const answered = firstLine(app)
    app.write(`${line}\n`)
    const said = await answered
    if (said !== undefined) return said
    throw new Error(trouble === undefined ? "The Financy app closed the connection without answering." : `Couldn't write to the Financy app (${trouble}).`)
  } finally {
    app.destroy()
  }
}
