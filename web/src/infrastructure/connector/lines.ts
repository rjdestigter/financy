import type { Socket } from "node:net"

/** The longest line either side reads, in bytes. */
export const longestLine = 20_000_000

/** The first line that comes in, or undefined when the other side ends, or goes on for too long, without one. */
export const firstLine = (from: Socket, longest = longestLine): Promise<string | undefined> =>
  new Promise((resolve) => {
    const read: Array<Buffer> = []
    let length = 0
    const done = (line: string | undefined): void => {
      from.off("data", more).off("end", none).off("close", none).off("error", none)
      resolve(line)
    }
    const none = (): void => done(undefined)
    const more = (chunk: Buffer): void => {
      const end = chunk.indexOf(0x0a)
      read.push(end < 0 ? chunk : chunk.subarray(0, end))
      length += read.at(-1)!.length
      if (length > longest) none()
      else if (end >= 0) done(Buffer.concat(read).toString("utf8"))
    }
    from.on("data", more).on("end", none).on("close", none).on("error", none)
  })
