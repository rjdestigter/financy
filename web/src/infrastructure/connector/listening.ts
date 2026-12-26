import { chmod, lstat, mkdir, rm } from "node:fs/promises"
import { createServer, type Server, type Socket } from "node:net"
import { dirname } from "node:path"
import { firstLine } from "./lines.ts"
import { tooLong } from "./places.ts"

/*
 * The app's end of the connection. Node can't tell who connects, so the way in is the folder: only its owner can open that, and the socket itself is
 * the owner's alone too.
 */

/** The socket an earlier run left behind. Anything else at its path isn't the app's to remove. */
const clear = async (path: string): Promise<void> => {
  const there = await lstat(path).catch(() => undefined)
  if (there?.isSocket()) await rm(path, { force: true })
}

/** Starts listening where nobody else could reach it, not even for a moment. */
const listen = (server: Server, path: string): Promise<void> =>
  new Promise((resolve, reject) => {
    server.once("error", reject).once("listening", () => {
      server.off("error", reject)
      resolve()
    })
    // The socket is made before this returns, so the narrower mask is on for nothing else.
    const before = process.umask(0o077)
    try {
      server.listen({ path, backlog: 8 })
    } finally {
      process.umask(before)
    }
  })

export interface Listening {
  readonly stop: () => void
}

/** Answers each connection's one line with one line. `answer` gives undefined when there's nobody to answer any more. Fails when it can't listen. */
export const listenAt = async (path: string, platform: NodeJS.Platform, answer: (line: string) => Promise<string | undefined>): Promise<Listening> => {
  const why = tooLong(path, platform)
  if (why !== undefined) throw new Error(why)
  const open = new Set<Socket>()
  const serve = async (one: Socket): Promise<void> => {
    open.add(one)
    // One that goes away early is no trouble: there's nobody left to tell.
    one.on("error", () => one.destroy()).on("close", () => open.delete(one))
    const line = await firstLine(one), said = line === undefined ? undefined : await answer(line)
    if (said === undefined) one.destroy()
    else one.end(`${said}\n`)
  }
  // The asking side may close its half as soon as it has asked.
  const server = createServer({ allowHalfOpen: true }, (one) => void serve(one).catch(() => one.destroy()))
  if (platform !== "win32") {
    await mkdir(dirname(path), { recursive: true, mode: 0o700 })
    await chmod(dirname(path), 0o700)
    await clear(path)
  }
  await listen(server, path)
  // A client that couldn't be taken in is that client's trouble, not the app's.
  server.on("error", () => undefined)
  if (platform !== "win32") await chmod(path, 0o600)
  return {
    stop: () => {
      server.close()
      for (const one of open) one.destroy()
    }
  }
}
